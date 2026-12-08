"""Confere, pela API do Grafana, se todos os painéis do laboratório têm dados.

Uso (a senha vem sempre de um arquivo, nunca da linha de comando):

  python3 -I conferir_paineis.py http://127.0.0.1:3000 --curl-config grafana.curl
  python3 -I conferir_paineis.py http://127.0.0.1:3000 --senha-arquivo senha.txt

O --curl-config é o arquivo do `curl -K`, com a linha user = "usuario:senha".
Lê cada painel pela API, troca as variáveis pelos valores atuais (ou "All"),
roda cada consulta em /api/ds/query e diz PASS ou FAIL por painel. Painéis de
texto e linhas (row) não são conferidos. Só usa a biblioteca padrão (3.9+).

Não aplica as transformações do painel: confere se as consultas trazem dados.
"""

import argparse
import base64
import json
import re
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

UIDS = ("acme-operacao", "acme-custo", "ccbb2351-2ae2-462f-ae0e-f2c893ad1028")

IGNORADOS = ("row", "text")
SEM_CONSULTA = ("alertlist", "dashlist", "news")
INTERVALO = "15s"
INTERVALO_TAXA = "1m"
SEM_PROXY = urllib.request.build_opener(urllib.request.ProxyHandler({}))


# --- Funções puras (testadas em testar_conferir.py) ---------------------------
def ler_curl_config(texto):
    """Devolve (usuario, senha) da linha `user = "u:s"` de um arquivo do curl."""
    for linha in texto.splitlines():
        achado = re.match(r'^\s*(?:user|-u|--user)\s*[=: ]\s*(.+?)\s*$', linha)
        if not achado:
            continue
        valor = achado.group(1)
        if len(valor) > 1 and valor[0] == '"' and valor[-1] == '"':
            valor = re.sub(r"\\(.)", r"\1", valor[1:-1])
        usuario, separador, senha = valor.partition(":")
        if separador:
            return usuario, senha
    raise ValueError("não achei a linha user = \"usuario:senha\" no arquivo")


def paineis_de(painel_ou_dashboard):
    """Lista os painéis a conferir, inclusive os de dentro de linhas fechadas."""
    achados = []
    for painel in painel_ou_dashboard.get("panels") or []:
        if painel.get("type") not in IGNORADOS:
            achados.append(painel)
        achados.extend(paineis_de(painel))
    return achados


def filtrar_pela_regex(valores, regex):
    """Aplica a regex de uma variável do Grafana (com ou sem /.../g)."""
    if not regex:
        return list(valores)
    achado = re.match(r"^/(.*)/([a-z]*)$", regex)
    padrao = re.compile(achado.group(1) if achado else regex)
    saida = []
    for valor in valores:
        casou = padrao.search(valor)
        if not casou:
            continue
        escolhido = casou.group(1) if padrao.groups else valor
        if escolhido not in saida:
            saida.append(escolhido)
    return saida


def valor_atual(variavel):
    """Valor salvo no painel, "All" já resolvido; None se for preciso consultar."""
    atual = (variavel.get("current") or {}).get("value")
    if isinstance(atual, list):
        atual = [v for v in atual if v != ""]
        if "$__all" in atual:
            atual = "$__all"
        elif len(atual) == 1:
            atual = atual[0]
    todos = variavel.get("allValue") or ".*"
    if atual == "$__all":
        return todos
    if atual not in (None, "", []):
        if variavel.get("type") == "interval" and str(atual).startswith("$__auto"):
            return INTERVALO_TAXA
        return atual
    if variavel.get("includeAll"):
        return todos
    tipo = variavel.get("type")
    if tipo in ("constant", "textbox"):
        return str(variavel.get("query") or "")
    if tipo in ("custom", "interval"):
        opcoes = [o.get("value") for o in variavel.get("options") or []]
        if not opcoes:
            opcoes = [p.strip() for p in str(variavel.get("query") or "").split(",")]
        opcoes = [o for o in opcoes if o and not str(o).startswith("$__")]
        return opcoes[0] if opcoes else INTERVALO_TAXA
    return None


def embutidas(janela):
    """Variáveis internas do Grafana para a janela pedida (ex.: 30m)."""
    segundos = int(janela[:-1]) * {"s": 1, "m": 60, "h": 3600, "d": 86400}[janela[-1]]
    return {
        "__rate_interval": INTERVALO_TAXA,
        "__interval": INTERVALO,
        "__interval_ms": "15000",
        "__range": janela,
        "__range_s": str(segundos),
        "__range_ms": str(segundos * 1000),
    }


def formatar(valor, formato):
    if not isinstance(valor, list):
        return str(valor)
    if formato == "csv":
        return ",".join(str(v) for v in valor)
    if formato == "pipe":
        return "|".join(str(v) for v in valor)
    return "(" + "|".join(str(v) for v in valor) + ")"


VARIAVEL = re.compile(
    r"\$\{(\w+)(?::(\w+))?\}|\[\[(\w+)(?::(\w+))?\]\]|\$(\w+)"
)


def substituir(objeto, valores):
    """Troca $var, ${var} e [[var]] em todos os textos. Desconhecidas ficam."""
    if isinstance(objeto, dict):
        return {chave: substituir(v, valores) for chave, v in objeto.items()}
    if isinstance(objeto, list):
        return [substituir(v, valores) for v in objeto]
    if not isinstance(objeto, str):
        return objeto

    def trocar(achado):
        nome = achado.group(1) or achado.group(3) or achado.group(5)
        if nome not in valores:
            return achado.group(0)
        return formatar(valores[nome], achado.group(2) or achado.group(4))

    return VARIAVEL.sub(trocar, objeto)


def datasource_de(alvo, painel, valores, fontes):
    """Fonte de dados de uma consulta: {uid, type}, ou None se não for consultável."""
    ref = alvo.get("datasource") or painel.get("datasource")
    if isinstance(ref, dict) and ref.get("uid") == "-- Mixed --":
        ref = alvo.get("datasource")
    ref = substituir(ref, valores)
    padrao = next((f for f in fontes if f.get("isDefault")), None)
    if ref is None:
        achada = padrao
    else:
        if isinstance(ref, dict):
            nome, tipo = ref.get("uid"), ref.get("type")
        else:
            nome, tipo = ref, None
        if nome == "__expr__" or tipo == "__expr__":
            return {"uid": "__expr__", "type": "__expr__"}
        if nome in (None, "", "default"):
            achada = next((f for f in fontes if f.get("type") == tipo
                           and f.get("isDefault")), None)
            achada = achada or next((f for f in fontes if f.get("type") == tipo), padrao)
        else:
            achada = next((f for f in fontes if nome in (f.get("uid"), f.get("name"))), None)
    if achada is None:
        return None
    return {"uid": achada["uid"], "type": achada.get("type")}


def tem_dados(resultado):
    """(há dados?, observação) de um item de `results` do /api/ds/query."""
    quadros = resultado.get("frames") or []
    if not quadros:
        return False, "nenhuma série"
    linhas = 0
    colunas_nulas = []
    achou = False
    for quadro in quadros:
        esquema = quadro.get("schema") or {}
        campos = esquema.get("fields") or []
        colunas = (quadro.get("data") or {}).get("values") or []
        # Parser de frontend do Infinity: os dados vêm crus no meta.
        cru = ((esquema.get("meta") or {}).get("custom") or {}).get("data")
        if not any(colunas) and cru:
            return True, "dados crus (parser de frontend)"
        uteis = [i for i, c in enumerate(campos) if c.get("type") != "time"]
        if not uteis:
            uteis = list(range(len(colunas)))
        for i in uteis:
            if i >= len(colunas) or not colunas[i]:
                continue
            linhas += len(colunas[i])
            if any(v is not None for v in colunas[i]):
                achou = True
            elif i < len(campos):
                colunas_nulas.append(str(campos[i].get("name")))
    if achou:
        nota = ""
        if colunas_nulas and len(quadros) == 1:
            nota = "colunas só com nulos: " + ", ".join(colunas_nulas)
        return True, nota
    return False, "só nulos ou NaN" if linhas else "nenhuma linha"


def erro_de(resultado):
    erro = resultado.get("error")
    if erro:
        return str(erro)
    if int(resultado.get("status") or 200) >= 400:
        return "status %s" % resultado["status"]
    return None


def julgar(consultas):
    """consultas: lista de (refId, erro, há dados, observação) de um painel.

    FAIL se alguma consulta der erro ou se nenhuma trouxer dados. Uma consulta
    vazia ao lado de outra com dados vira só observação.
    """
    if not consultas:
        return "FAIL", "nenhuma consulta executável"
    erros = ["%s: %s" % (r, e) for r, e, _, _ in consultas if e]
    if erros:
        return "FAIL", "erro em " + "; ".join(erros)
    notas = ["%s %s" % (r, n) for r, _, dados, n in consultas if dados and n]
    vazias = ["%s %s" % (r, n) for r, _, dados, n in consultas if not dados]
    if len(vazias) == len(consultas):
        return "FAIL", "sem dados (" + "; ".join(vazias) + ")"
    if vazias:
        notas.append("vazias: " + "; ".join(vazias))
    return "PASS", "; ".join(notas)


# --- API do Grafana -----------------------------------------------------------
class Grafana:
    def __init__(self, url, usuario, senha):
        self.url = url.rstrip("/")
        par = ("%s:%s" % (usuario, senha)).encode()
        self.autorizacao = "Basic " + base64.b64encode(par).decode()

    def pedir(self, caminho, corpo=None):
        pedido = urllib.request.Request(self.url + caminho)
        pedido.add_header("Authorization", self.autorizacao)
        if corpo is not None:
            pedido.data = json.dumps(corpo).encode()
            pedido.add_header("Content-Type", "application/json")
        try:
            with SEM_PROXY.open(pedido, timeout=60) as resposta:
                return resposta.status, json.loads(resposta.read() or b"null")
        except urllib.error.HTTPError as erro:
            try:
                return erro.code, json.loads(erro.read() or b"null")
            except ValueError:
                return erro.code, None


def opcoes_da_consulta(grafana, variavel, valores, fontes):
    """Opções de uma variável de consulta do Prometheus."""
    consulta = variavel.get("query")
    if isinstance(consulta, dict):
        consulta = consulta.get("query")
    consulta = substituir(str(consulta or variavel.get("definition") or ""), valores).strip()
    fonte = datasource_de({}, variavel, valores, fontes)
    if not fonte or fonte["type"] != "prometheus":
        return []
    base = "/api/datasources/uid/%s/resources/api/v1/" % fonte["uid"]
    metricas = re.match(r"^metrics\((.*)\)$", consulta)
    rotulos = re.match(r"^label_values\((?:(.+),\s*)?([A-Za-z_]\w*)\)$", consulta)
    if metricas:
        _, corpo = grafana.pedir(base + "label/__name__/values")
        nomes = [n for n in (corpo or {}).get("data") or []
                 if re.search(metricas.group(1), n)]
    elif rotulos:
        caminho = base + "label/%s/values" % rotulos.group(2)
        if rotulos.group(1):
            caminho += "?" + urllib.parse.urlencode({"match[]": rotulos.group(1)})
        _, corpo = grafana.pedir(caminho)
        nomes = (corpo or {}).get("data") or []
    else:
        return []
    return filtrar_pela_regex(nomes, variavel.get("regex"))


def resolver_variaveis(grafana, dashboard, fontes, janela):
    valores = embutidas(janela)
    for variavel in (dashboard.get("templating") or {}).get("list") or []:
        nome, tipo = variavel.get("name"), variavel.get("type")
        if tipo == "adhoc" or not nome:
            continue
        if tipo == "datasource":
            atual = (variavel.get("current") or {}).get("value")
            achada = next((f for f in fontes if atual in (f.get("uid"), f.get("name"))), None)
            if achada is None:
                do_tipo = [f for f in fontes if f.get("type") == variavel.get("query")]
                do_tipo.sort(key=lambda f: not f.get("isDefault"))
                achada = do_tipo[0] if do_tipo else None
            if achada:
                valores[nome] = achada["uid"]
            continue
        valor = valor_atual(variavel)
        if valor is None:
            opcoes = opcoes_da_consulta(grafana, variavel, valores, fontes)
            if not opcoes:
                print("AVISO variável $%s sem valor em %s" % (nome, dashboard.get("uid")))
                continue
            valor = opcoes[0]
        valores[nome] = valor
    return valores


def conferir_painel(grafana, painel, valores, fontes, janela):
    alvos = painel.get("targets") or []
    com_expressao = any(
        (datasource_de(a, painel, valores, fontes) or {}).get("uid") == "__expr__"
        for a in alvos
    )
    consultas, falhas = [], []
    for posicao, alvo in enumerate(alvos):
        ref = alvo.get("refId") or chr(ord("A") + posicao)
        if alvo.get("hide") and not com_expressao:
            continue
        fonte = datasource_de(alvo, painel, valores, fontes)
        if fonte is None:
            falhas.append((ref, "fonte de dados não encontrada", False, ""))
            continue
        consulta = substituir(dict(alvo), valores)
        consulta.update(refId=ref, datasource=fonte, intervalMs=15000, maxDataPoints=500)
        if fonte["type"] == "prometheus" and not (
            consulta.get("instant") or consulta.get("range")
        ):
            consulta["range"] = True
        consultas.append(consulta)
    # Expressões dependem das outras consultas: vão todas no mesmo pedido.
    lotes = [consultas] if com_expressao else [[c] for c in consultas]
    julgadas = list(falhas)
    for lote in lotes:
        if not lote:
            continue
        status, corpo = grafana.pedir(
            "/api/ds/query", {"queries": lote, "from": "now-" + janela, "to": "now"}
        )
        resultados = (corpo or {}).get("results") or {}
        for consulta in lote:
            if consulta.get("hide"):
                continue
            ref = consulta["refId"]
            resultado = resultados.get(ref)
            if resultado is None:
                motivo = (corpo or {}).get("message") or "sem resultado"
                julgadas.append((ref, "status %s: %s" % (status, motivo), False, ""))
                continue
            erro = erro_de(resultado)
            dados, nota = (False, "") if erro else tem_dados(resultado)
            julgadas.append((ref, erro, dados, nota))
    return julgar(julgadas)


def conferir_dashboard(grafana, uid, fontes, opcoes):
    """Devolve a lista de (estado, título, motivo), ou None se o uid não existe."""
    status, corpo = grafana.pedir("/api/dashboards/uid/" + urllib.parse.quote(uid))
    if status == 404:
        return None
    if status != 200:
        return [("FAIL", "(painel)", "a API respondeu status %s" % status)]
    dashboard = corpo["dashboard"]
    valores = resolver_variaveis(grafana, dashboard, fontes, opcoes.janela)
    pendentes = list(enumerate(paineis_de(dashboard)))
    linhas = {}
    for tentativa in range(max(opcoes.tentativas, 1)):
        if tentativa:
            time.sleep(opcoes.intervalo)
        sobraram = []
        for posicao, painel in pendentes:
            titulo = painel.get("title") or "(sem título, id %s)" % painel.get("id")
            if painel.get("type") in SEM_CONSULTA:
                linhas[posicao] = ("INFO", titulo, "tipo sem consulta, não conferido")
                continue
            estado, motivo = conferir_painel(grafana, painel, valores, fontes, opcoes.janela)
            linhas[posicao] = (estado, titulo, motivo)
            if estado == "FAIL":
                sobraram.append((posicao, painel))
        pendentes = sobraram
        if not pendentes:
            break
    if not linhas:
        return [("FAIL", "(painel)", "nenhum painel para conferir")]
    return [linhas[p] for p in sorted(linhas)]


def argumentos(lista=None):
    leitor = argparse.ArgumentParser(description="Confere os dados dos painéis do Grafana.")
    leitor.add_argument("url", help="ex.: http://127.0.0.1:3000")
    senha = leitor.add_mutually_exclusive_group(required=True)
    senha.add_argument("--curl-config", help="arquivo do curl -K com user = \"u:s\"")
    senha.add_argument("--senha-arquivo", help="arquivo só com a senha")
    leitor.add_argument("--usuario", default="admin", help="com --senha-arquivo")
    leitor.add_argument("--uid", action="append", help="repita; padrão: os três do lab")
    leitor.add_argument("--opcional", action="append", default=[],
                        help="uid que, se não existir, vira pendência")
    leitor.add_argument("--janela", default="30m", help="ex.: 15m")
    leitor.add_argument("--tentativas", type=int, default=3)
    leitor.add_argument("--intervalo", type=int, default=10, help="segundos")
    opcoes = leitor.parse_args(lista)
    if not re.match(r"^[1-9]\d*[smhd]$", opcoes.janela):
        leitor.error("--janela precisa ser como 15m ou 1h")
    return opcoes


def main(lista=None):
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    opcoes = argumentos(lista)
    try:
        with open(opcoes.curl_config or opcoes.senha_arquivo, encoding="utf-8") as arquivo:
            texto = arquivo.read()
        if opcoes.curl_config:
            usuario, senha = ler_curl_config(texto)
        else:
            usuario, senha = opcoes.usuario, texto.strip("\r\n")
        grafana = Grafana(opcoes.url, usuario, senha)
        status, fontes = grafana.pedir("/api/datasources")
    except (OSError, ValueError) as erro:
        print("não consegui falar com o Grafana (%s)" % erro)
        return 2
    if status != 200:
        print("o Grafana recusou a leitura das fontes de dados (status %s)" % status)
        return 2
    total = falhas = pendencias = 0
    for uid in opcoes.uid or UIDS:
        try:
            linhas = conferir_dashboard(grafana, uid, fontes, opcoes)
        except (OSError, ValueError, KeyError) as erro:
            linhas = [("FAIL", "(painel)", "%s: %s" % (type(erro).__name__, erro))]
        if linhas is None:
            if uid in opcoes.opcional:
                print("PEND  %s: o painel não existe neste Grafana" % uid)
                pendencias += 1
            else:
                print("FAIL  %s: o painel não existe neste Grafana" % uid)
                falhas += 1
            continue
        for estado, titulo, motivo in linhas:
            total += 1
            falhas += estado == "FAIL"
            sufixo = (": " + " ".join(motivo.split())[:300]) if motivo else ""
            print("%-5s %s | %s%s" % (estado, uid, titulo, sufixo))
    print("painéis: %d conferidos, %d falhas, %d pendências" % (total, falhas, pendencias))
    return 1 if falhas else 0


if __name__ == "__main__":
    sys.exit(main())
