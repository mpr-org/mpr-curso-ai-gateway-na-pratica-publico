"""Ajudante do testar-guardrail.sh: monta corpos JSON e lê campos. Só biblioteca padrão.

    python3 -I montar_corpo.py chat MODELO TEXTO [stream]
    python3 -I montar_corpo.py ferramenta MODELO TEXTO
    python3 -I montar_corpo.py resultado MODELO TEXTO
    python3 -I montar_corpo.py imagem MODELO TEXTO
    python3 -I montar_corpo.py ttft URL CHAVE CORPO_JSON
    python3 -I montar_corpo.py mesclar BASE_JSON EXTRA_JSON
    python3 -I montar_corpo.py campo ARQUIVO CHAVE
    python3 -I montar_corpo.py estatistica NUMERO...

TEXTO aceita escapes JSON (\\u200b etc.), para caracteres invisíveis e de outros alfabetos
sem depender do bash. Roda em qualquer SO da matriz (Python 3.9 ou mais novo).
"""

import http.client
import json
import statistics
import sys
import time
import urllib.parse


def texto_de(argumento):
    return json.loads('"' + argumento + '"')


def chat(modelo, texto, stream=False):
    corpo = {"model": modelo, "messages": [{"role": "user", "content": texto_de(texto)}]}
    if stream:
        corpo["stream"] = True
    return corpo


def ferramenta(modelo, texto):
    """O termo só aparece no argumento de uma ferramenta e no resultado dela."""
    valor = texto_de(texto)
    return {
        "model": modelo,
        "messages": [
            {"role": "user", "content": "Consulte o sistema."},
            {
                "role": "assistant",
                "content": None,
                "tool_calls": [
                    {
                        "id": "call_1",
                        "type": "function",
                        "function": {"name": "buscar", "arguments": json.dumps({"termo": valor})},
                    }
                ],
            },
            {"role": "tool", "tool_call_id": "call_1", "content": "resultado sem o termo"},
        ],
    }


def resultado(modelo, texto):
    """O termo só aparece no resultado devolvido por uma ferramenta (role: tool)."""
    corpo = ferramenta(modelo, "prazo")
    corpo["messages"][2]["content"] = texto_de(texto)
    return corpo


# PNG de 1x1 pixel (fictício): só para o corpo ter uma parte de imagem.
PNG_1X1 = (
    "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/"
    "iZk9HQAAAABJRU5ErkJggg=="
)


def imagem(modelo, texto):
    """Uma parte de texto e uma de imagem na mesma mensagem."""
    partes = [{"type": "text", "text": texto_de(texto)}, {"type": "image_url", "image_url": {"url": PNG_1X1}}]
    return {"model": modelo, "messages": [{"role": "user", "content": partes}]}


def tem_conteudo(json_bytes):
    """True se o pedaço do stream traz texto (ignora o pedaço inicial, só com o papel)."""
    try:
        escolhas = json.loads(json_bytes).get("choices") or [{}]
        return bool((escolhas[0].get("delta") or {}).get("content"))
    except ValueError:
        return False


def ttft(url, chave, corpo):
    """Tempo até o primeiro pedaço de conteúdo de um stream SSE e até o fim, em segundos."""
    partes = urllib.parse.urlsplit(url)
    conexao = http.client.HTTPConnection(partes.hostname, partes.port, timeout=60)
    cabecalhos = {"Authorization": f"Bearer {chave}", "Content-Type": "application/json"}
    inicio = time.perf_counter()
    conexao.request("POST", partes.path, body=corpo.encode(), headers=cabecalhos)
    resposta = conexao.getresponse()
    primeiro = None
    while True:
        linha = resposta.readline()
        if not linha:
            break
        if primeiro is None and linha.startswith(b"data: {") and tem_conteudo(linha[6:]):
            primeiro = time.perf_counter() - inicio
    total = time.perf_counter() - inicio
    conexao.close()
    return resposta.status, primeiro, total


def main(argv):
    if len(argv) < 2:
        sys.exit(__doc__)
    comando, args = argv[1], argv[2:]
    if comando == "chat":
        print(json.dumps(chat(args[0], args[1], args[2:] == ["stream"])))
    elif comando == "ferramenta":
        print(json.dumps(ferramenta(args[0], args[1])))
    elif comando == "resultado":
        print(json.dumps(resultado(args[0], args[1])))
    elif comando == "imagem":
        print(json.dumps(imagem(args[0], args[1])))
    elif comando == "ttft":
        status, primeiro, total = ttft(args[0], args[1], args[2])
        print(f"{status} {primeiro if primeiro is not None else -1:.4f} {total:.4f}")
    elif comando == "mesclar":
        base = json.loads(args[0])
        base.update(json.loads(args[1]))
        print(json.dumps(base))
    elif comando == "campo":
        try:
            with open(args[0], encoding="utf-8") as arquivo:
                dados = json.load(arquivo)
            print(dados.get(args[1], "") if isinstance(dados, dict) else "")
        except (OSError, ValueError):
            print("")
    elif comando == "estatistica":
        numeros = [float(n) for n in args]
        mediana = statistics.median(numeros)
        ordenados = sorted(numeros)
        p95 = ordenados[min(len(ordenados) - 1, int(len(ordenados) * 0.95))]
        print(f"n={len(numeros)} mediana={mediana * 1000:.1f}ms media={statistics.mean(numeros) * 1000:.1f}ms p95={p95 * 1000:.1f}ms")
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main(sys.argv)
