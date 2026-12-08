"""Cria (ou reaproveita) a chave virtual de leitura da observabilidade.

Roda dentro do compose, antes do Prometheus e do Grafana. A chave só pode ler
/metrics e /model/info e é gravada num volume que só eles montam. Nada de chave
na saída: nem a master key, nem a nova.
"""

import json
import os
import sys
import urllib.error
import urllib.request

URL = os.environ.get("LITELLM_URL", "http://litellm:4000").rstrip("/")
MASTER = os.environ["LITELLM_MASTER_KEY"]
ARQUIVO = os.environ.get("ARQUIVO_CHAVE", "/chave/litellm")
APELIDO = "observabilidade-leitura"
ROTAS = ["/metrics", "/model/info"]
SEM_PROXY = urllib.request.build_opener(urllib.request.ProxyHandler({}))


def pedir(caminho, chave, corpo=None):
    pedido = urllib.request.Request(URL + caminho)
    pedido.add_header("Authorization", f"Bearer {chave}")
    if corpo is not None:
        pedido.data = json.dumps(corpo).encode()
        pedido.add_header("Content-Type", "application/json")
    try:
        with SEM_PROXY.open(pedido, timeout=30) as resposta:
            return resposta.status, resposta.read()
    except urllib.error.HTTPError as erro:
        return erro.code, b""


def chave_salva():
    try:
        with open(ARQUIVO, encoding="ascii") as arquivo:
            return arquivo.read().strip()
    except OSError:
        return ""


def vale(chave):
    return bool(chave) and all(
        pedir(caminho, chave)[0] == 200 for caminho in ("/metrics/", "/model/info")
    )


def gravar(chave):
    temporario = f"{ARQUIVO}.novo"
    with open(temporario, "w", encoding="ascii") as arquivo:
        arquivo.write(chave)
    # Prometheus e Grafana rodam com outros usuários e precisam ler.
    os.chmod(temporario, 0o444)
    os.replace(temporario, ARQUIVO)


def gerar():
    return pedir(
        "/key/generate",
        MASTER,
        {"key_alias": APELIDO, "allowed_routes": ROTAS, "models": []},
    )


def main():
    if vale(chave_salva()):
        print("chave de leitura reaproveitada")
        return
    status, corpo = gerar()
    if status != 200:
        # Sobrou no banco uma chave com o mesmo apelido e sem o arquivo: apaga.
        pedir("/key/delete", MASTER, {"key_aliases": [APELIDO]})
        status, corpo = gerar()
    if status != 200:
        sys.exit(f"o gateway recusou a criação da chave (status {status})")
    chave = json.loads(corpo)["key"]
    gravar(chave)
    if not vale(chave):
        sys.exit("a chave nova não lê /metrics/ e /model/info; veja o log do gateway")
    print(f"chave de leitura criada, restrita a {' e '.join(ROTAS)}")


if __name__ == "__main__":
    main()
