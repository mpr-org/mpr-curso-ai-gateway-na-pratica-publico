#!/usr/bin/env python3
"""Gera CPFs fictícios válidos (dígitos verificadores corretos) para teste.

Uso: python3 gerar_cpf.py [quantidade] [--sem-pontuacao]

Os números saem só na tela. Não grave em arquivo, commit ou PR: são válidos
na conta, e a guarda de PII bloqueia CPF com máscara fora da lista de exemplos.
Para texto de aula, use 123.456.789-09 (válido, aceito pela guarda).
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import cpf  # noqa: E402


def main(argv):
    pontuacao = "--sem-pontuacao" not in argv
    args = [a for a in argv if not a.startswith("--")]
    n = int(args[0]) if args else 1
    for _ in range(n):
        print(cpf.gerar(com_pontuacao=pontuacao))


if __name__ == "__main__":
    main(sys.argv[1:])
