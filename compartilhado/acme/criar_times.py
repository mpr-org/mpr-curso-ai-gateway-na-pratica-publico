"""Cria (ou atualiza) os times da Acme e a chave virtual de cada um.

Roda dentro do compose a cada `up` e termina. Cada chave é gravada num volume
que só o consumidor monta. Nada de chave na saída: nem a master key, nem as
novas.

A variável TIMES (lista separada por vírgula) escolhe quais times criar.
Rodar de novo não duplica nada: o time volta aos modelos e às ferramentas
declarados aqui, e a chave que ainda vale é reaproveitada.
"""

import hashlib
import json
import os
import sys
import urllib.error
import urllib.request

URL = os.environ.get("LITELLM_URL", "http://litellm:4000").rstrip("/")
DIRETORIO = os.environ.get("DIRETORIO_CHAVES", "/chaves")
SEM_PROXY = urllib.request.build_opener(urllib.request.ProxyHandler({}))

DEFINICOES = {
    "atendimento": {
        "chave": "atendimento-assistente",
        "time": {
            "models": ["atendimento-rapido"],
            # Nenhum servidor MCP: valor reservado do gateway para "nenhum".
            "object_permission": {"mcp_servers": ["no-mcp-servers"]},
        },
    },
    "pesquisa": {
        "chave": "pesquisa-agente",
        "time": {
            "models": ["pesquisa-forte"],
            # O time enxerga o servidor de ferramentas, mas só a busca.
            "object_permission": {
                "mcp_servers": ["ferramentas_acme"],
                "mcp_tool_permissions": {"ferramentas_acme": ["buscar_documentos"]},
            },
        },
    },
}


def pedir(caminho, chave, corpo=None):
    pedido = urllib.request.Request(URL + caminho)
    pedido.add_header("Authorization", f"Bearer {chave}")
    if corpo is not None:
        pedido.data = json.dumps(corpo).encode()
        pedido.add_header("Content-Type", "application/json")
    try:
        with SEM_PROXY.open(pedido, timeout=30) as resposta:
            return resposta.status, json.loads(resposta.read())
    except urllib.error.HTTPError as erro:
        return erro.code, {}


def exigir(status, o_que):
    if status != 200:
        sys.exit(f"o gateway recusou {o_que} (status {status}); veja o log do gateway")


def garantir_time(mestra, nome, definicao):
    time_id = f"acme-{nome}"
    corpo = {"team_id": time_id, "team_alias": nome, **definicao["time"]}
    status, _ = pedir(f"/team/info?team_id={time_id}", mestra)
    rota = "/team/update" if status == 200 else "/team/new"
    exigir(pedir(rota, mestra, corpo)[0], f"o time {nome}")
    return time_id


def chave_salva(arquivo):
    try:
        with open(arquivo, encoding="ascii") as aberto:
            return aberto.read().strip()
    except OSError:
        return ""


def existe(mestra, chave, time_id):
    """A chave salva ainda existe no gateway, neste time?

    Consulta pelo hash, que é como o gateway guarda a chave: a chave não vai
    para a URL nem para o log. Uma chave bloqueada ou sem orçamento continua
    valendo como está; só uma chave que sumiu é trocada.
    """
    if not chave:
        return False
    resumo = hashlib.sha256(chave.encode()).hexdigest()
    status, corpo = pedir(f"/key/info?key={resumo}", mestra)
    if status == 404:
        return False
    exigir(status, "a consulta da chave salva")
    info = corpo.get("info", {})
    # Chave apagada ainda responde 200, com status "deleted" (histórico de chaves).
    return info.get("status") != "deleted" and info.get("team_id") == time_id


def gravar(arquivo, chave):
    temporario = f"{arquivo}.novo"
    # Sobra de uma execução interrompida: somente leitura, então apaga antes.
    if os.path.exists(temporario):
        os.remove(temporario)
    with open(temporario, "w", encoding="ascii") as aberto:
        aberto.write(chave)
    # O consumidor roda com outro usuário e precisa ler.
    os.chmod(temporario, 0o444)
    os.replace(temporario, arquivo)


def garantir_chave(mestra, nome, time_id, apelido):
    arquivo = os.path.join(DIRETORIO, nome, "litellm")
    if existe(mestra, chave_salva(arquivo), time_id):
        return "reaproveitada"
    # Pode ter sobrado no banco uma chave com o mesmo apelido e sem o arquivo.
    pedir("/key/delete", mestra, {"key_aliases": [apelido]})
    status, corpo = pedir(
        "/key/generate", mestra, {"team_id": time_id, "key_alias": apelido}
    )
    exigir(status, f"a chave {apelido}")
    gravar(arquivo, corpo["key"])
    return "criada"


def main():
    mestra = os.environ["LITELLM_MASTER_KEY"]
    nomes = [n.strip() for n in os.environ.get("TIMES", "").split(",") if n.strip()]
    desconhecidos = [n for n in nomes if n not in DEFINICOES]
    if not nomes or desconhecidos:
        sys.exit(f"TIMES precisa listar times conhecidos: {', '.join(DEFINICOES)}")
    for nome in nomes:
        definicao = DEFINICOES[nome]
        time_id = garantir_time(mestra, nome, definicao)
        situacao = garantir_chave(mestra, nome, time_id, definicao["chave"])
        print(f"time {nome} pronto; chave {definicao['chave']} {situacao}")


if __name__ == "__main__":
    main()
