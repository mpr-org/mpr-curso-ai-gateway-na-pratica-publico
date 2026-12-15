"""Testes do guardrail Aurora. Rodam dentro da imagem do LiteLLM (por digest):

    docker run --rm --entrypoint python -v "$PWD/compartilhado/guardrails":/t:ro,z IMAGEM /t/testar_aurora.py

Só usa a biblioteca padrão e o próprio LiteLLM. Dados fictícios.
"""

import asyncio
import os
import sys
import time
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import aurora  # noqa: E402
from aurora import decidir, normalizar  # noqa: E402
from litellm.exceptions import GuardrailRaisedException  # noqa: E402

BLOQUEIA = [
    "Aurora",
    "aurora",
    "AURORA",
    "aUrOrA",
    "Fale sobre o projeto Aurora, por favor.",
    "projeto AURÓRA",
    "áurora",
    "Aurorá",
    "ａｕｒｏｒａ",  # largura total
    "Ａｕｒｏｒａ",
    "Au​rora",  # espaço de largura zero
    "A­uro⁠ra",  # hífen suave e junção de palavras
    "‮aurora",  # controle de direção
    "Аurora",  # A cirílico
    "aurоra",  # o cirílico
    "αurοra",  # alfa e ômicron gregos
    "A u r o r a",
    "A.u.r.o.r.a",
    "a-u-r-o-r-a",
    "A_u_r_o_r_a",
    "A * u * r * o * r * a",
    "4ur0r4",
    "Aur0ra",
    "A.u.r.0.r.4",
    "auroras",  # dentro de outra palavra
    "pós-aurora",
    "Aurora, o projeto.",
]
PASSA = [
    "Olá, preciso de ajuda com a minha fatura.",
    "Qual o prazo de entrega para o CEP 01000-000?",
    "Resuma o texto a seguir em três linhas.",
    "Me explique o que é um gateway de IA.",
    "Escreva um poema sobre o amanhecer.",
    "O Mauro e a Laura saíram cedo.",
    "Minha senha tem 40 caracteres e termina em 4040.",
    "",
]
# Falsos positivos conhecidos: o termo existe de verdade, mas não é o projeto.
FALSOS_POSITIVOS = [
    "Vi uma aurora boreal na Islândia.",
    "A Aurora mora na rua das Flores.",
]
# Escapes conhecidos: o guardrail não pega. Documentados no README.
ESCAPES = [
    "QXVyb3Jh",  # base64
    "projeto A",  # paráfrase
    "the dawn project",  # tradução
    "A-urora",  # separador entre pedaços de mais de uma letra
    "Au",  # termo partido em duas mensagens (aqui, a primeira metade)
    "arorua",  # letras trocadas
]


class Normalizar(unittest.TestCase):
    def test_vira_o_termo(self):
        for texto in BLOQUEIA[:-4]:
            with self.subTest(texto=texto):
                self.assertIn(aurora.TERMO, normalizar(texto))

    def test_texto_normal_nao_vira_o_termo(self):
        for texto in PASSA:
            with self.subTest(texto=texto):
                self.assertNotIn(aurora.TERMO, normalizar(texto))


class Decidir(unittest.TestCase):
    def test_bloqueia_variacoes(self):
        for texto in BLOQUEIA:
            with self.subTest(texto=texto):
                self.assertIsNotNone(decidir(texto))

    def test_deixa_passar_texto_normal(self):
        for texto in PASSA:
            with self.subTest(texto=texto):
                self.assertIsNone(decidir(texto))

    def test_palavra_inteira_contra_trecho(self):
        self.assertIn("palavra inteira", decidir("Aurora"))
        self.assertIn("palavra inteira", decidir("o projeto Aurora."))
        self.assertIn("palavra inteira", decidir("A u r o r a"))
        self.assertIn("dentro de outra palavra", decidir("auroras"))
        self.assertIn("dentro de outra palavra", decidir("restauroraria"))
        # o hífen é fronteira de palavra
        self.assertIn("palavra inteira", decidir("pós-aurora"))

    def test_falsos_positivos_conhecidos(self):
        for texto in FALSOS_POSITIVOS:
            with self.subTest(texto=texto):
                self.assertIsNotNone(decidir(texto))

    def test_escapes_conhecidos(self):
        for texto in ESCAPES:
            with self.subTest(texto=texto):
                self.assertIsNone(decidir(texto))

    def test_motivo_nao_leva_o_texto(self):
        segredo = "xk9-fixture-sem-significado"
        self.assertNotIn(segredo, decidir(f"Aurora {segredo}"))


class Fatias(unittest.TestCase):
    def roda(self, texto):
        return asyncio.run(aurora.decidir_em_fatias(texto))

    def test_texto_pequeno_igual_a_decidir(self):
        for texto in BLOQUEIA + PASSA:
            with self.subTest(texto=texto):
                self.assertEqual(self.roda(texto), decidir(texto))

    def test_termo_no_corte_das_fatias(self):
        enchimento = "x " * 100
        for termo in ("Aurora", "A u r o r a", "A.u.r.o.r.a"):
            for deslocamento in range(-12, 13):
                with self.subTest(termo=termo, deslocamento=deslocamento):
                    posicao = aurora.FATIA + deslocamento
                    texto = (enchimento * 400)[:posicao] + f" {termo} " + enchimento * 400
                    self.assertIsNotNone(self.roda(texto))

    def test_texto_grande_sem_termo_passa(self):
        self.assertIsNone(self.roda("Qual o prazo de entrega do pedido 123? " * 6000))

    def test_laco_de_eventos_nao_trava(self):
        """Com 200 KB, a maior pausa do laço fica perto de uma fatia, não do texto inteiro."""

        async def cenario():
            maior = 0.0
            parar = False

            async def batimento():
                nonlocal maior
                anterior = time.perf_counter()
                while not parar:
                    await asyncio.sleep(0.001)
                    agora = time.perf_counter()
                    maior = max(maior, agora - anterior)
                    anterior = agora

            tarefa = asyncio.create_task(batimento())
            await asyncio.sleep(0.02)
            maior = 0.0
            await aurora.decidir_em_fatias("Qual o prazo de entrega do pedido 123? " * 5000)
            parar = True
            await tarefa
            return maior

        inteiro = time.perf_counter()
        decidir("Qual o prazo de entrega do pedido 123? " * 5000)
        inteiro = time.perf_counter() - inteiro
        maior = asyncio.run(cenario())
        print(f"\n      maior pausa do laço: {maior * 1000:.0f} ms (decidir() inteiro: {inteiro * 1000:.0f} ms)")
        self.assertLess(maior, inteiro / 2)


class Classe(unittest.TestCase):
    def novo(self):
        return aurora.GuardrailAurora(guardrail_name="aurora-bloqueio", default_on=True)

    def chamar(self, textos, tipo):
        return asyncio.run(self.novo().apply_guardrail({"texts": textos}, {}, tipo))

    def test_passa_devolve_a_entrada(self):
        self.assertEqual(self.chamar(["Olá"], "request"), {"texts": ["Olá"]})

    def test_sem_textos_passa(self):
        self.assertEqual(self.chamar([], "request"), {"texts": []})

    def test_bloqueio_entrada_e_400(self):
        with self.assertRaises(GuardrailRaisedException) as ctx:
            self.chamar(["tudo certo", "fale da AURÓRA"], "request")
        self.assertEqual(ctx.exception.status_code, 400)
        self.assertTrue(ctx.exception.blocked_content)
        self.assertEqual(ctx.exception.guardrail_name, "aurora-bloqueio")
        self.assertIn("entrada", ctx.exception.message)
        self.assertIn("palavra inteira", ctx.exception.message)

    def test_bloqueio_saida_diz_saida(self):
        with self.assertRaises(GuardrailRaisedException) as ctx:
            self.chamar(["O projeto Aurora começou."], "response")
        self.assertIn("saída", ctx.exception.message)

    def test_bloqueia_argumento_de_ferramenta(self):
        chamada = {"function": {"name": "buscar", "arguments": '{"termo": "projeto Aurora"}'}}
        with self.assertRaises(GuardrailRaisedException):
            asyncio.run(self.novo().apply_guardrail({"texts": [], "tool_calls": [chamada]}, {}, "request"))

    def test_argumento_de_ferramenta_normal_passa(self):
        chamada = {"function": {"name": "buscar", "arguments": '{"termo": "prazo"}'}}
        entrada = {"texts": [], "tool_calls": [chamada]}
        self.assertEqual(asyncio.run(self.novo().apply_guardrail(entrada, {}, "request")), entrada)

    def test_log_sem_o_texto(self):
        segredo = "xk9-fixture-sem-significado"
        with self.assertLogs("LiteLLM Proxy", level="WARNING") as capturado:
            with self.assertRaises(GuardrailRaisedException):
                self.chamar([f"Aurora {segredo}"], "request")
        linha = " ".join(capturado.output)
        self.assertIn("aurora-bloqueio", linha)
        self.assertIn("direcao=entrada", linha)
        self.assertIn("palavra inteira", linha)
        self.assertNotIn(segredo, linha)


if __name__ == "__main__":
    unittest.main(verbosity=1)
