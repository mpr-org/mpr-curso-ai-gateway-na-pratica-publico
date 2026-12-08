"""Regra do CPF: dígitos verificadores (módulo 11), validação e geração.

Sem dependências: usada pelo reconhecedor do Presidio, pelo gerador e pelos testes.
Algoritmo público da Receita Federal. Os CPFs que esta lógica gera são fictícios,
mas matematicamente válidos: só os mantenha em memória, nunca em arquivo.
"""
import random


def _digito(digitos):
    # Pesos: de len(digitos)+1 descendo até 2. Resto < 2 vira 0.
    peso = len(digitos) + 1
    soma = sum(d * (peso - i) for i, d in enumerate(digitos))
    resto = soma % 11
    return 0 if resto < 2 else 11 - resto


def digitos_verificadores(base9):
    """Recebe os 9 primeiros dígitos (lista de int) e devolve os 2 verificadores."""
    d1 = _digito(base9)
    d2 = _digito(list(base9) + [d1])
    return d1, d2


def so_digitos(texto):
    return [int(c) for c in texto if c.isdigit()]


def valido(texto):
    """True se o texto tem 11 dígitos, não são todos iguais e os verificadores batem."""
    d = so_digitos(texto)
    if len(d) != 11 or len(set(d)) == 1:
        return False
    return tuple(d[9:]) == digitos_verificadores(d[:9])


def gerar(com_pontuacao=True, rng=random):
    """Gera um CPF fictício válido (nunca com os 9 dígitos iniciais todos iguais)."""
    while True:
        base = [rng.randint(0, 9) for _ in range(9)]
        if len(set(base)) > 1:
            break
    d = base + list(digitos_verificadores(base))
    s = "".join(str(x) for x in d)
    if com_pontuacao:
        return "%s.%s.%s-%s" % (s[:3], s[3:6], s[6:9], s[9:])
    return s


def invalidar(cpf):
    """Devolve o mesmo CPF com o último dígito trocado, deixando-o inválido."""
    d = so_digitos(cpf)
    d[10] = (d[10] + 1) % 10
    s = "".join(str(x) for x in d)
    if "." in cpf or "-" in cpf:
        return "%s.%s.%s-%s" % (s[:3], s[3:6], s[6:9], s[9:])
    return s
