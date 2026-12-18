"""Provedor simulado: responde como a API da OpenAI, sem chave e sem custo.

Só usa a biblioteca padrão. O comportamento vem de variáveis de ambiente:

  SIMULADO_NOME          nome que aparece na resposta
  SIMULADO_PORTA         porta em que escuta (padrão 8000)
  SIMULADO_LATENCIA_MS   espera antes de responder
  SIMULADO_TAXA_500      fração de 0 a 1 de respostas com erro 500
  SIMULADO_TAXA_429      fração de 0 a 1 de respostas com erro 429
  SIMULADO_INDISPONIVEL  1 para responder 503 a todas as requisições
  SIMULADO_REGISTRAR_TEXTO  1 para escrever no log o texto recebido
  SIMULADO_TIMEOUT_TAXA  fração de 0 a 1 de requisições que demoram além do timeout
  SIMULADO_TIMEOUT_MS    quanto essas requisições esperam antes de responder
  SIMULADO_USAGE_SEMPRE  1 para mandar o uso de tokens em todo streaming

Toda resposta traz o cabeçalho x-simulado-nome, para ver quem atendeu.

Ferramentas (tool calling) seguem um roteiro fixo: se o pedido traz `tools` e a
última mensagem é do usuário, ele pede a primeira ferramenta da lista; se a
última mensagem é o resultado de uma ferramenta, ele responde citando o
resultado.

Não mede qualidade de resposta: nenhum modelo decide nada aqui.
"""

import json
import os
import random
import re
import sys
import time
import uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PAUSA_ENTRE_PEDACOS = 0.02  # segundos, só no streaming
ERROS = {
    429: ("rate_limit_error", "limite de uso excedido (simulado)"),
    500: ("server_error", "erro interno (simulado)"),
    503: ("server_error", "provedor indisponível (simulado)"),
}


def numero(nome, padrao, maximo=None):
    texto = os.environ.get(nome, "").strip() or padrao
    try:
        valor = float(texto)
    except ValueError:
        sys.exit(f"{nome} precisa ser um número, veio: {texto!r}")
    if valor < 0 or (maximo is not None and valor > maximo):
        sys.exit(f"{nome} fora do intervalo: {texto}")
    return valor


PORTA = int(numero("SIMULADO_PORTA", "8000", maximo=65535))
NOME = os.environ.get("SIMULADO_NOME", "simulado")
LATENCIA = numero("SIMULADO_LATENCIA_MS", "200") / 1000
TAXA_500 = numero("SIMULADO_TAXA_500", "0", maximo=1)
TAXA_429 = numero("SIMULADO_TAXA_429", "0", maximo=1)
INDISPONIVEL = os.environ.get("SIMULADO_INDISPONIVEL", "0").strip() == "1"
REGISTRAR_TEXTO = os.environ.get("SIMULADO_REGISTRAR_TEXTO", "0").strip() == "1"
TAXA_TIMEOUT = numero("SIMULADO_TIMEOUT_TAXA", "0", maximo=1)
TIMEOUT = numero("SIMULADO_TIMEOUT_MS", "60000") / 1000
USAGE_SEMPRE = os.environ.get("SIMULADO_USAGE_SEMPRE", "0").strip() == "1"
RESPOSTA = f"Resposta fixa do provedor {NOME}. Nenhum modelo real foi chamado."
# Valor de um campo obrigatório que não é texto, numa chamada de ferramenta.
VAZIOS = {"integer": 0, "number": 0, "boolean": False, "array": [], "object": {}}


def sortear_erro():
    if INDISPONIVEL:
        return 503
    sorteio = random.random()
    if sorteio < TAXA_429:
        return 429
    if sorteio < TAXA_429 + TAXA_500:
        return 500
    return None


def texto_de(mensagem):
    conteudo = mensagem.get("content") or ""
    if isinstance(conteudo, list):
        conteudo = " ".join(p.get("text", "") for p in conteudo)
    return str(conteudo)


def contar_tokens(mensagens):
    """Contagem aproximada e previsível: uma palavra vale um token."""
    return sum(len(texto_de(m).split()) for m in mensagens)


def valor_para(campo, texto):
    if campo.get("enum"):
        return campo["enum"][0]
    return VAZIOS.get(str(campo.get("type")), texto)


def chamada_de_ferramenta(pedido):
    """Pede a primeira ferramenta, se há ferramentas e o usuário falou por último.

    Os campos obrigatórios do schema saem do texto do usuário.
    """
    ferramentas = pedido.get("tools")
    ultima = pedido["messages"][-1]
    if not ferramentas or ultima.get("role") != "user":
        return None
    if pedido.get("tool_choice") == "none":
        return None
    funcao = ferramentas[0]["function"]
    esquema = funcao.get("parameters") or {}
    campos = esquema.get("properties") or {}
    argumentos = {
        nome: valor_para(campos.get(nome) or {}, texto_de(ultima))
        for nome in esquema.get("required") or []
    }
    return {
        "id": f"call_{uuid.uuid4().hex[:24]}",
        "type": "function",
        "function": {
            "name": funcao["name"],
            "arguments": json.dumps(argumentos, ensure_ascii=False),
        },
    }


def texto_da_resposta(pedido):
    ultima = pedido["messages"][-1]
    if pedido.get("tools") and ultima.get("role") == "tool":
        return (
            f"Resposta do provedor {NOME} a partir da ferramenta: "
            f"{texto_de(ultima)}"
        )
    return RESPOSTA


class Provedor(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def handle_one_request(self):
        try:
            super().handle_one_request()
        except (BrokenPipeError, ConnectionResetError):
            self.close_connection = True
            print(f"{NOME}: o cliente desistiu antes da resposta", flush=True)

    def enviar_json(self, status, corpo):
        dados = json.dumps(corpo, ensure_ascii=False).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(dados)))
        self.send_header("x-simulado-nome", NOME)
        self.end_headers()
        self.wfile.write(dados)

    def enviar_erro(self, status, tipo, mensagem):
        erro = {"message": mensagem, "type": tipo, "code": status}
        self.enviar_json(status, {"error": erro})

    def do_GET(self):
        if self.path == "/health":
            self.enviar_json(200, {"status": "ok", "nome": NOME})
        elif self.path == "/v1/models":
            modelo = {"id": NOME, "object": "model", "owned_by": "simulado"}
            self.enviar_json(200, {"object": "list", "data": [modelo]})
        else:
            self.enviar_erro(404, "not_found_error", "rota não existe")

    def do_POST(self):
        tamanho = int(self.headers.get("Content-Length") or 0)
        corpo = self.rfile.read(tamanho)
        if self.path != "/v1/chat/completions":
            self.enviar_erro(404, "not_found_error", "rota não existe")
            return
        try:
            pedido = json.loads(corpo)
            entrada = contar_tokens(pedido["messages"])
            chamada = chamada_de_ferramenta(pedido)
            texto = "" if chamada else texto_da_resposta(pedido)
        except (ValueError, KeyError, TypeError, AttributeError, IndexError):
            self.enviar_erro(400, "invalid_request_error", "pedido inválido")
            return

        if REGISTRAR_TEXTO:
            for mensagem in pedido["messages"]:
                # repr mantém cada mensagem numa linha só do log.
                print(f"{NOME} recebeu: {texto_de(mensagem)!r}", flush=True)

        time.sleep(LATENCIA)
        if random.random() < TAXA_TIMEOUT:
            # Passa do timeout do cliente; o LiteLLM desiste antes disso.
            time.sleep(TIMEOUT)
        erro = sortear_erro()
        if erro:
            self.enviar_erro(erro, *ERROS[erro])
            return

        gerado = chamada["function"]["arguments"] if chamada else texto
        saida = len(gerado.split())
        uso = {
            "prompt_tokens": entrada,
            "completion_tokens": saida,
            "total_tokens": entrada + saida,
        }
        base = {
            "id": f"chatcmpl-{uuid.uuid4().hex}",
            "created": int(time.time()),
            "model": pedido.get("model", NOME),
        }
        if pedido.get("stream"):
            opcoes = pedido.get("stream_options") or {}
            mandar_uso = USAGE_SEMPRE or opcoes.get("include_usage")
            self.transmitir(base, uso if mandar_uso else None, texto, chamada)
            return
        mensagem = {"role": "assistant", "content": None if chamada else texto}
        if chamada:
            mensagem["tool_calls"] = [chamada]
        fim = "tool_calls" if chamada else "stop"
        escolha = {"index": 0, "message": mensagem, "finish_reason": fim}
        self.enviar_json(
            200,
            {**base, "object": "chat.completion", "choices": [escolha],
             "usage": uso},
        )

    def transmitir(self, base, uso, texto, chamada):
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.send_header("Cache-Control", "no-cache")
        self.send_header("x-simulado-nome", NOME)
        self.send_header("Connection", "close")
        self.end_headers()
        base = {**base, "object": "chat.completion.chunk"}

        def pedaco(delta, fim=None):
            escolha = {"index": 0, "delta": delta, "finish_reason": fim}
            self.evento({**base, "choices": [escolha]})

        def partes(inteiro):
            # Uma palavra por pedaço, sem perder os espaços e as quebras de linha.
            for parte in re.findall(r"\s*\S+", inteiro):
                time.sleep(PAUSA_ENTRE_PEDACOS)
                yield parte

        pedaco({"role": "assistant", "content": ""})
        if chamada:
            # Como na OpenAI: primeiro o nome, depois os argumentos aos pedaços.
            funcao = chamada["function"]
            inicio = {**chamada, "index": 0,
                      "function": {"name": funcao["name"], "arguments": ""}}
            pedaco({"tool_calls": [inicio]})
            for parte in partes(funcao["arguments"]):
                pedaco({"tool_calls": [{"index": 0, "function": {"arguments": parte}}]})
        else:
            for parte in partes(texto):
                pedaco({"content": parte})
        pedaco({}, "tool_calls" if chamada else "stop")
        if uso:
            self.evento({**base, "choices": [], "usage": uso})
        self.wfile.write(b"data: [DONE]\n\n")

    def evento(self, corpo):
        texto = json.dumps(corpo, ensure_ascii=False)
        self.wfile.write(f"data: {texto}\n\n".encode())
        self.wfile.flush()

    def log_message(self, formato, *args):
        # Uma linha por requisição; o healthcheck não aparece.
        if "/health" not in self.path:
            print(f"{NOME} {formato % args}", flush=True)


if __name__ == "__main__":
    print(
        f"{NOME}: latência={LATENCIA * 1000:.0f}ms erro500={TAXA_500} "
        f"erro429={TAXA_429} indisponível={int(INDISPONIVEL)} "
        f"timeout={TAXA_TIMEOUT}x{TIMEOUT * 1000:.0f}ms "
        f"usage_sempre={int(USAGE_SEMPRE)}",
        flush=True,
    )
    ThreadingHTTPServer(("0.0.0.0", PORTA), Provedor).serve_forever()
