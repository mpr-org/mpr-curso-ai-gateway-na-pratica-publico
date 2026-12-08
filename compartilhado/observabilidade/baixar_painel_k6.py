"""Baixa o painel oficial do k6 (grafana.com, ID 19665) para o Grafana.

O painel é do projeto grafana/xk6-output-prometheus-remote, de licença
AGPL-3.0. Ele não é copiado para este repositório (MIT): é baixado na subida,
com revisão e SHA-256 fixos. A única troca é a fonte de dados.

Sem internet, o laboratório sobe do mesmo jeito, só sem esse painel.
"""

import hashlib
import os
import sys
import urllib.request

REVISAO = 3
URL = f"https://grafana.com/api/dashboards/19665/revisions/{REVISAO}/download"
SHA256 = "8472009d69079aa4c7743da491143ed4c95d40284edc5e63e7528bdd3e05a398"
SAIDA = os.environ.get("ARQUIVO_PAINEL", "/saida/k6.json")


def main():
    try:
        with urllib.request.urlopen(URL, timeout=30) as resposta:
            original = resposta.read()
    except OSError as erro:
        ja_existe = "usando o já baixado" if os.path.exists(SAIDA) else "sem o painel do k6"
        print(f"AVISO: não baixei o painel do k6 ({type(erro).__name__}); {ja_existe}")
        return
    if hashlib.sha256(original).hexdigest() != SHA256:
        sys.exit("o painel do k6 baixado não confere com o SHA-256 fixado")
    # Na importação pela tela o Grafana troca esta marca; por arquivo, não.
    painel = original.replace(b"${DS_PROMETHEUS}", b"prometheus")
    temporario = f"{SAIDA}.novo"
    with open(temporario, "wb") as arquivo:
        arquivo.write(painel)
    os.chmod(temporario, 0o444)
    os.replace(temporario, SAIDA)
    print(f"painel do k6 baixado (grafana.com 19665, revisão {REVISAO})")


if __name__ == "__main__":
    main()
