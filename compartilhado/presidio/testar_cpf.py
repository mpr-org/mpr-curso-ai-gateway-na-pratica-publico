#!/usr/bin/env python3
"""Testes da regra do CPF (sem Presidio, só biblioteca padrão): python3 testar_cpf.py

Nenhum CPF válido fica escrito aqui: os válidos são gerados na hora. O único
literal é o 123.456.789-09 (válido, aceito pela guarda de PII) e os repetidos.
"""
import os
import random
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import cpf  # noqa: E402


class TestCpf(unittest.TestCase):
    def test_exemplo_conhecido(self):
        self.assertTrue(cpf.valido("123.456.789-09"))
        self.assertTrue(cpf.valido("12345678909"))

    def test_digitos_verificadores_do_exemplo(self):
        self.assertEqual(cpf.digitos_verificadores([1, 2, 3, 4, 5, 6, 7, 8, 9]), (0, 9))

    def test_repetidos_sao_invalidos(self):
        for d in "0123456789":
            self.assertFalse(cpf.valido(d * 11), d)

    def test_gerados_sao_validos_com_e_sem_pontuacao(self):
        rng = random.Random(7)
        for _ in range(500):
            self.assertTrue(cpf.valido(cpf.gerar(True, rng)))
            self.assertTrue(cpf.valido(cpf.gerar(False, rng)))

    def test_digito_trocado_e_invalido(self):
        rng = random.Random(11)
        for _ in range(200):
            c = cpf.gerar(True, rng)
            self.assertFalse(cpf.valido(cpf.invalidar(c)))

    def test_tamanho_errado(self):
        self.assertFalse(cpf.valido("1234567890"))
        self.assertFalse(cpf.valido("123456789012"))
        self.assertFalse(cpf.valido(""))

    def test_formato_gerado(self):
        rng = random.Random(3)
        self.assertRegex(cpf.gerar(True, rng), r"^\d{3}\.\d{3}\.\d{3}-\d{2}$")
        self.assertRegex(cpf.gerar(False, rng), r"^\d{11}$")


if __name__ == "__main__":
    unittest.main(verbosity=2)
