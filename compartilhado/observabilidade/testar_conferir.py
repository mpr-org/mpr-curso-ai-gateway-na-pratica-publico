"""Testes sem rede dos Python da observabilidade: python3 -I testar_conferir.py

Cobre as funções puras do conferir_paineis.py e, com o pedido HTTP trocado por
um falso, o criar_chave.py e o baixar_painel_k6.py. Só biblioteca padrão.
"""

import contextlib
import hashlib
import importlib.util
import io
import os
import stat
import sys
import tempfile
import unittest
import zipfile
from unittest import mock

sys.dont_write_bytecode = True  # a pasta pode estar montada só para leitura
AQUI = os.path.dirname(os.path.abspath(__file__))
MESTRA = "sk-mestra-ficticia"
NOVA = "sk-leitura-ficticia"


def carregar(nome):
    spec = importlib.util.spec_from_file_location(nome, os.path.join(AQUI, nome + ".py"))
    modulo = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(modulo)
    return modulo


conferir = carregar("conferir_paineis")
with mock.patch.dict(os.environ, {"LITELLM_MASTER_KEY": MESTRA}):
    criar = carregar("criar_chave")
baixar = carregar("baixar_painel_k6")
baixar_plugin = carregar("baixar_plugin")


def quadro(campos, valores, meta=None):
    esquema = {"fields": [{"name": n, "type": t} for n, t in campos]}
    if meta:
        esquema["meta"] = meta
    return {"schema": esquema, "data": {"values": valores}}


SERIE = [("Time", "time"), ("Value", "number")]


class Conferir(unittest.TestCase):
    def test_curl_config(self):
        self.assertEqual(conferir.ler_curl_config('user = "admin:a:b"\n'), ("admin", "a:b"))
        self.assertEqual(conferir.ler_curl_config("-u admin:x"), ("admin", "x"))
        with self.assertRaises(ValueError):
            conferir.ler_curl_config("silent\n")

    def test_paineis_ignora_texto_e_linha(self):
        dashboard = {"panels": [
            {"type": "text"},
            {"type": "row", "panels": [{"type": "stat", "title": "dentro"}]},
            {"type": "timeseries", "title": "fora"},
        ]}
        self.assertEqual([p["title"] for p in conferir.paineis_de(dashboard)], ["dentro", "fora"])

    def test_regex_de_variavel(self):
        nomes = ["k6_http_req_duration_p95", "k6_http_req_duration_p99", "k6_vus"]
        regex = "/http_req_duration_(min|max|p[0-9]+)/g"
        self.assertEqual(conferir.filtrar_pela_regex(nomes, regex), ["p95", "p99"])
        self.assertEqual(conferir.filtrar_pela_regex(nomes, ""), nomes)

    def test_valor_atual(self):
        v = conferir.valor_atual
        self.assertEqual(v({"current": {"value": ["$__all"]}}), ".*")
        self.assertEqual(v({"current": {"value": "$__all"}, "allValue": ".+"}), ".+")
        self.assertEqual(v({"current": {}, "includeAll": True}), ".*")
        self.assertEqual(v({"current": {"value": ["a"]}}), "a")
        self.assertEqual(v({"type": "custom", "query": "um,dois"}), "um")
        self.assertIsNone(v({"type": "query", "current": {}}))

    def test_substituir(self):
        valores = dict(conferir.embutidas("30m"), testid=".*", time=["a", "b"])
        alvo = {"expr": 'x{t=~"$testid",u=~"${time}"}[$__rate_interval] $testidx', "n": [1, "[[testid]]"]}
        saida = conferir.substituir(alvo, valores)
        self.assertEqual(saida["expr"], 'x{t=~".*",u=~"(a|b)"}[1m] $testidx')
        self.assertEqual(saida["n"], [1, ".*"])
        self.assertEqual(conferir.substituir("${time:csv} $__range_s", valores), "a,b 1800")

    def test_datasource(self):
        fontes = [{"uid": "prometheus", "name": "Prometheus", "type": "prometheus", "isDefault": True},
                  {"uid": "litellm-info", "name": "LiteLLM", "type": "infinity"}]
        d = conferir.datasource_de
        self.assertEqual(d({}, {}, {}, fontes)["uid"], "prometheus")
        self.assertEqual(d({}, {"datasource": "LiteLLM"}, {}, fontes)["uid"], "litellm-info")
        painel = {"datasource": {"uid": "-- Mixed --"}}
        alvo = {"datasource": {"uid": "${ds}"}}
        self.assertEqual(d(alvo, painel, {"ds": "litellm-info"}, fontes)["uid"], "litellm-info")
        self.assertIsNone(d({}, {"datasource": {"uid": "sumiu"}}, {}, fontes))

    def test_tem_dados(self):
        t = conferir.tem_dados
        self.assertFalse(t({})[0])
        self.assertFalse(t({"frames": [quadro(SERIE, [[], []])]})[0])
        self.assertEqual(t({"frames": [quadro(SERIE, [[1, 2], [None, None]])]}), (False, "só nulos ou NaN"))
        self.assertTrue(t({"frames": [quadro(SERIE, [[1], [0]])]})[0])
        cru = quadro([], [], meta={"custom": {"data": [{"a": 1}]}})
        self.assertTrue(t({"frames": [cru]})[0])
        tabela = quadro([("modelo", "string"), ("preco", "number")], [["m"], [None]])
        self.assertIn("preco", t({"frames": [tabela]})[1])

    def test_julgar(self):
        j = conferir.julgar
        self.assertEqual(j([])[0], "FAIL")
        self.assertEqual(j([("A", "quebrou", False, "")])[0], "FAIL")
        self.assertEqual(j([("A", None, True, ""), ("B", None, False, "nenhuma linha")])[0], "PASS")
        self.assertEqual(j([("A", None, False, "nenhuma linha")])[0], "FAIL")
        self.assertEqual(conferir.erro_de({"status": 400}), "status 400")
        self.assertIsNone(conferir.erro_de({"status": 200}))

    def test_fim_a_fim_com_grafana_falso(self):
        fontes = [{"uid": "prometheus", "type": "prometheus", "isDefault": True}]

        class Falso:
            def pedir(self, caminho, corpo=None):
                if corpo is None:
                    if "label/testid" in caminho:
                        return 200, {"data": ["um"]}
                    return 200, {"dashboard": {"uid": "u", "panels": [
                        {"type": "stat", "title": "cheio", "targets": [{"refId": "A", "expr": "$t"}]},
                        {"type": "stat", "title": "vazio", "targets": [{"refId": "A", "expr": "nada"}]},
                    ], "templating": {"list": [
                        {"name": "t", "type": "query", "query": "label_values(testid)"}]}}}
                cheio = corpo["queries"][0]["expr"] == "um"
                valores = [[1], [1]] if cheio else [[], []]
                return 200, {"results": {"A": {"status": 200, "frames": [quadro(SERIE, valores)]}}}

        opcoes = conferir.argumentos(["http://x", "--senha-arquivo", "s", "--tentativas", "1"])
        linhas = conferir.conferir_dashboard(Falso(), "u", fontes, opcoes)
        self.assertEqual([(e, t) for e, t, _ in linhas], [("PASS", "cheio"), ("FAIL", "vazio")])


class CriarChave(unittest.TestCase):
    def setUp(self):
        pasta = tempfile.TemporaryDirectory()
        self.addCleanup(pasta.cleanup)
        self.arquivo = os.path.join(pasta.name, "litellm")
        self.pedidos = []
        self.recusas = 0

    def pedir(self, caminho, chave, corpo=None):
        self.pedidos.append(caminho)
        if caminho == "/key/generate":
            if self.recusas:
                self.recusas -= 1
                return 400, b""
            return 200, b'{"key": "%s"}' % NOVA.encode()
        if caminho == "/key/delete":
            return 200, b""
        return (200 if chave == NOVA else 401), b""

    def rodar(self):
        saida = io.StringIO()
        with mock.patch.object(criar, "pedir", self.pedir), \
                mock.patch.object(criar, "ARQUIVO", self.arquivo), \
                contextlib.redirect_stdout(saida):
            criar.main()
        self.assertNotIn("sk-", saida.getvalue())
        return saida.getvalue()

    def test_cria_e_depois_reaproveita(self):
        self.assertIn("chave de leitura criada", self.rodar())
        self.assertEqual(stat.S_IMODE(os.stat(self.arquivo).st_mode), 0o444)
        self.pedidos = []
        self.assertIn("reaproveitada", self.rodar())
        self.assertNotIn("/key/generate", self.pedidos)

    def test_apelido_que_sobrou_no_banco(self):
        self.recusas = 1
        self.rodar()
        self.assertIn("/key/delete", self.pedidos)

    def test_gateway_recusa(self):
        self.recusas = 2
        with self.assertRaises(SystemExit):
            self.rodar()


class BaixarPainel(unittest.TestCase):
    CORPO = b'{"datasource": "${DS_PROMETHEUS}"}'

    def setUp(self):
        pasta = tempfile.TemporaryDirectory()
        self.addCleanup(pasta.cleanup)
        self.saida = os.path.join(pasta.name, "k6.json")

    def rodar(self, abrir, resumo):
        texto = io.StringIO()
        with mock.patch.object(baixar.urllib.request, "urlopen", abrir), \
                mock.patch.object(baixar, "SAIDA", self.saida), \
                mock.patch.object(baixar, "SHA256", resumo), \
                contextlib.redirect_stdout(texto):
            baixar.main()
        return texto.getvalue()

    def test_troca_a_fonte_de_dados(self):
        resumo = hashlib.sha256(self.CORPO).hexdigest()
        self.rodar(lambda *a, **k: io.BytesIO(self.CORPO), resumo)
        with open(self.saida, "rb") as arquivo:
            self.assertEqual(arquivo.read(), b'{"datasource": "prometheus"}')

    def test_sha_errado(self):
        with self.assertRaises(SystemExit):
            self.rodar(lambda *a, **k: io.BytesIO(self.CORPO), "0" * 64)
        self.assertFalse(os.path.exists(self.saida))

    def test_sem_internet(self):
        def abrir(*a, **k):
            raise OSError("sem rede")

        self.assertIn("sem o painel do k6", self.rodar(abrir, ""))


class TesteBaixarPlugin(unittest.TestCase):
    """Instalação do plugin sem rede: zip montado na memória."""

    def pacote(self, nomes):
        memoria = io.BytesIO()
        with zipfile.ZipFile(memoria, "w") as arquivo:
            for nome, modo in nomes:
                item = zipfile.ZipInfo(nome)
                item.external_attr = modo << 16
                arquivo.writestr(item, "conteudo")
        return memoria.getvalue()

    def test_instala_e_mantem_o_executavel(self):
        base = baixar_plugin.PLUGIN
        pacote = self.pacote([(f"{base}/plugin.json", 0o100664), (f"{base}/gpx", 0o100775)])
        with tempfile.TemporaryDirectory() as saida:
            esperado = hashlib.sha256(pacote).hexdigest()
            self.assertFalse(baixar_plugin.instalado(saida, esperado))
            baixar_plugin.instalar(pacote, esperado, saida)
            self.assertTrue(baixar_plugin.instalado(saida, esperado))
            self.assertEqual(stat.S_IMODE(os.stat(os.path.join(saida, base, "gpx")).st_mode), 0o755)
            self.assertEqual(stat.S_IMODE(os.stat(os.path.join(saida, base, "plugin.json")).st_mode), 0o644)

    def test_hash_diferente_falha_sem_instalar(self):
        pacote = self.pacote([(f"{baixar_plugin.PLUGIN}/plugin.json", 0o100664)])
        with tempfile.TemporaryDirectory() as saida:
            with self.assertRaises(SystemExit):
                baixar_plugin.instalar(pacote, "0" * 64, saida)
            self.assertEqual(os.listdir(saida), [])

    def test_recusa_caminho_fora_da_pasta_do_plugin(self):
        for nome in ("../fora", f"{baixar_plugin.PLUGIN}/../../fora", "/etc/fora", "outro/arquivo"):
            with tempfile.TemporaryDirectory() as saida:
                with self.assertRaises(ValueError):
                    baixar_plugin.extrair(self.pacote([(nome, 0o100664)]), saida)

    def test_hashes_tem_o_formato_certo(self):
        for valor in baixar_plugin.SHA256.values():
            self.assertRegex(valor, "^[0-9a-f]{64}$")


if __name__ == "__main__":
    unittest.main()
