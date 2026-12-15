"""Mede o custo de CPU do guardrail Aurora por texto. Roda dentro da imagem do LiteLLM:

    docker run --rm --entrypoint python -v "$PWD/compartilhado/guardrails":/t:ro,z IMAGEM -I -B /t/medir_custo.py

Não faz chamada de rede e não custa nada em API. Imprime tempo por chamada de decidir().
Os números dependem da máquina: compare entre si, não com outra máquina.
"""

import os
import sys
import timeit

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from aurora import decidir  # noqa: E402

FRASE = "Qual o prazo de entrega do pedido 123 para o CEP 01000-000? "
CASOS = [
    ("60 caracteres, passa", FRASE),
    ("1 KB, passa", FRASE * 17),
    ("50 KB, passa", FRASE * 850),
    ("200 KB, passa", FRASE * 3400),
    ("1 KB, bloqueia no fim", FRASE * 17 + "Aurora"),
    ("1 KB, com disfarces (A u r o r a)", FRASE * 17 + "A u r o r a"),
]

for nome, texto in CASOS:
    repeticoes = max(5, min(2000, 2_000_000 // len(texto)))
    melhor = min(timeit.repeat(lambda: decidir(texto), number=repeticoes, repeat=5)) / repeticoes
    print(f"{nome:36} {len(texto):8} caracteres  {melhor * 1e6:10.1f} µs por chamada")
