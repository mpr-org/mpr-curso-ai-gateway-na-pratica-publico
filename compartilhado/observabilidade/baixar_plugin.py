"""Instala o plugin Infinity do Grafana, conferido por um SHA-256 fixo.

A instalação pelo próprio Grafana compara o pacote com o hash que o catálogo
informa na hora do download. Aqui o hash fica no repositório: se o pacote da
versão mudar na origem, o serviço falha.

Sem internet e sem uma instalação anterior, o laboratório sobe do mesmo jeito,
só sem a tabela de preços do painel de custo.

Ao trocar a versão, troque também os hashes, publicados em
https://grafana.com/api/plugins/yesoreyeram-infinity-datasource/versions/<versão>
"""

import hashlib
import io
import os
import platform
import shutil
import stat
import sys
import urllib.request
import zipfile

PLUGIN = "yesoreyeram-infinity-datasource"
VERSAO = "4.1.8"
SHA256 = {
    "amd64": "e637e1d8e4a5245e4d0ae6a9f5ff26e3aeedb9a0fad994ea43fe24bfb3f3ffcb",
    "arm64": "0b366b0051264a2558da5173123acb53775884ea8a81c45e2db92eb149fc3655",
}
ARQUITETURAS = {"x86_64": "amd64", "amd64": "amd64", "aarch64": "arm64", "arm64": "arm64"}
SAIDA = os.environ.get("PASTA_PLUGINS", "/saida")


def endereco(arquitetura):
    return (
        f"https://grafana.com/api/plugins/{PLUGIN}/versions/{VERSAO}"
        f"/download?os=linux&arch={arquitetura}"
    )


def extrair(pacote, destino):
    """Extrai o zip em destino, só dentro da pasta do plugin e mantendo o executável."""
    with zipfile.ZipFile(io.BytesIO(pacote)) as arquivo:
        for item in arquivo.infolist():
            partes = item.filename.split("/")
            if partes[0] != PLUGIN or ".." in partes or item.filename.startswith("/"):
                raise ValueError(f"caminho inesperado no pacote: {item.filename!r}")
            modo = item.external_attr >> 16
            if stat.S_ISLNK(modo):
                raise ValueError(f"o pacote traz um link: {item.filename!r}")
            caminho = os.path.join(destino, *[p for p in partes if p])
            if item.is_dir():
                os.makedirs(caminho, exist_ok=True)
                continue
            os.makedirs(os.path.dirname(caminho), exist_ok=True)
            with arquivo.open(item) as origem, open(caminho, "wb") as saida:
                shutil.copyfileobj(origem, saida)
            # O Grafana roda com outro usuário: leitura para todos.
            os.chmod(caminho, 0o755 if modo & 0o111 else 0o644)
    for pasta, _, _ in os.walk(destino):
        os.chmod(pasta, 0o755)


def instalar(pacote, esperado, saida):
    obtido = hashlib.sha256(pacote).hexdigest()
    if obtido != esperado:
        sys.exit("o pacote do plugin baixado não confere com o SHA-256 fixado")
    temporaria = os.path.join(saida, ".novo")
    shutil.rmtree(temporaria, ignore_errors=True)
    os.makedirs(temporaria)
    extrair(pacote, temporaria)
    final = os.path.join(saida, PLUGIN)
    shutil.rmtree(final, ignore_errors=True)
    os.replace(os.path.join(temporaria, PLUGIN), final)
    shutil.rmtree(temporaria, ignore_errors=True)
    os.chmod(saida, 0o755)
    with open(marca(saida), "w", encoding="ascii") as arquivo:
        arquivo.write(esperado)


def marca(saida):
    return os.path.join(saida, f".{PLUGIN}.sha256")


def instalado(saida, esperado):
    try:
        with open(marca(saida), encoding="ascii") as arquivo:
            anterior = arquivo.read().strip()
    except OSError:
        return False
    return anterior == esperado and os.path.isfile(os.path.join(saida, PLUGIN, "plugin.json"))


def main():
    arquitetura = ARQUITETURAS.get(platform.machine().lower())
    if arquitetura is None:
        sys.exit(f"arquitetura sem pacote fixado: {platform.machine()}")
    esperado = SHA256[arquitetura]
    if instalado(SAIDA, esperado):
        print(f"plugin {PLUGIN} {VERSAO} já instalado")
        return
    try:
        with urllib.request.urlopen(endereco(arquitetura), timeout=120) as resposta:
            pacote = resposta.read()
    except OSError as erro:
        print(f"AVISO: não baixei o plugin {PLUGIN} ({type(erro).__name__}); sem a tabela de preços")
        return
    instalar(pacote, esperado, SAIDA)
    print(f"plugin {PLUGIN} {VERSAO} ({arquitetura}) conferido pelo SHA-256 e instalado")


if __name__ == "__main__":
    main()
