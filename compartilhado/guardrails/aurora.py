"""Guardrail "Aurora": bloqueia prompts e respostas que citam o projeto secreto.

Dois pedaços:

- normalizar(texto): desfaz os disfarces comuns (acento, caixa, largura total,
  caracteres invisíveis, letras de outros alfabetos, separadores entre letras,
  leet). Fica fora da tela da aula.
- decidir(texto): a função de decisão, a única que aparece no vídeo.

GuardrailAurora liga as duas ao LiteLLM. Ele sobrescreve apply_guardrail, que o
LiteLLM chama na entrada (pre_call) e na saída (post_call). O log nunca leva o
texto do prompt, só o nome do guardrail, a direção, a regra e o tipo de casamento.

Contexto: é uma regra de negócio, não um cofre. O que escapa está no README.
"""

import asyncio
import re
import unicodedata

from litellm._logging import verbose_proxy_logger
from litellm.exceptions import GuardrailRaisedException
from litellm.integrations.custom_guardrail import CustomGuardrail

TERMO = "aurora"

# Letras de outros alfabetos que se parecem com a, u, r, o (maiúsculas e minúsculas).
HOMOGLIFOS = str.maketrans(
    {
        "а": "a", "А": "a", "α": "a", "Α": "a",  # cirílico e grego
        "ս": "u", "υ": "u", "Υ": "u",
        "г": "r", "Г": "r",
        "о": "o", "О": "o", "ο": "o", "Ο": "o", "օ": "o",
    }
)
LEET = str.maketrans({"4": "a", "0": "o"})
SEPARADORES = r"[\s.\-_*|/\\,;:·•]"
# Três ou mais letras (ou dígitos) soltas separadas por separadores: "A u r o r a", "A.u.r.o.r.a".
LETRAS_SOLTAS = re.compile(rf"(?<![^\W_])(?:[^\W_]{SEPARADORES}+){{2,}}[^\W_](?![^\W_])")
PALAVRA_INTEIRA = re.compile(rf"(?<![^\W\d_]){TERMO}(?![^\W\d_])")


def normalizar(texto):
    """Devolve o texto sem os disfarces comuns, pronto para procurar o termo."""
    texto = unicodedata.normalize("NFKC", texto)
    texto = "".join(c for c in texto if unicodedata.category(c) != "Cf")
    texto = texto.translate(HOMOGLIFOS)
    texto = LETRAS_SOLTAS.sub(lambda m: re.sub(SEPARADORES, "", m.group()), texto)
    texto = texto.translate(LEET)
    texto = unicodedata.normalize("NFKD", texto)
    texto = "".join(c for c in texto if unicodedata.category(c) != "Mn")
    return texto.casefold()


def decidir(texto):
    """Devolve o motivo do bloqueio, ou None para deixar passar."""
    limpo = normalizar(texto)
    if TERMO not in limpo:
        return None
    if PALAVRA_INTEIRA.search(limpo):
        return "projeto confidencial (palavra inteira)"
    return "projeto confidencial (dentro de outra palavra)"


# Texto grande: a CPU de decidir() cresce com o tamanho e roda no laço de eventos do gateway.
# Fatiar e devolver o controle ao laço entre as fatias limita a pausa. A sobreposição cobre
# o termo (e as letras soltas, "A u r o r a") que cairia no corte.
FATIA = 16_000
SOBREPOSICAO = 256


async def decidir_em_fatias(texto):
    """Mesmo resultado de decidir(), sem segurar o laço de eventos por mais de uma fatia."""
    if len(texto) <= FATIA:
        return decidir(texto)
    achado = None
    inicio = 0
    while inicio < len(texto):
        motivo = decidir(texto[inicio : inicio + FATIA + SOBREPOSICAO])
        if motivo and "palavra inteira" in motivo:
            return motivo
        achado = achado or motivo
        inicio += FATIA
        await asyncio.sleep(0)
    return achado


def textos_de(inputs):
    """Os textos da mensagem mais os argumentos das chamadas de ferramenta."""
    textos = list(inputs.get("texts") or [])
    for chamada in inputs.get("tool_calls") or []:
        funcao = chamada.get("function") if isinstance(chamada, dict) else getattr(chamada, "function", None)
        argumentos = funcao.get("arguments") if isinstance(funcao, dict) else getattr(funcao, "arguments", None)
        if isinstance(argumentos, str):
            textos.append(argumentos)
    return textos


class GuardrailAurora(CustomGuardrail):
    """Roda em pre_call (direção "entrada") e em post_call (direção "saída")."""

    # Streaming na saída: o LiteLLM só olha 1 a cada 5 pedaços por padrão, e o texto proibido
    # chega ao cliente antes do veredito. Segurar tudo até o fim do stream, verificar e só
    # então soltar (ou mandar só o erro). Custo: o cliente não vê nada até o fim.
    streaming_buffer_until_moderated = True

    async def apply_guardrail(self, inputs, request_data, input_type, logging_obj=None):
        direcao = "saída" if input_type == "response" else "entrada"
        for texto in textos_de(inputs):
            motivo = await decidir_em_fatias(texto)
            if motivo:
                # Sem o texto no log: ele pode ter dado pessoal ou o próprio segredo.
                verbose_proxy_logger.warning(
                    "guardrail=%s direcao=%s regra=%s motivo=%s",
                    self.guardrail_name, direcao, TERMO, motivo,
                )
                raise GuardrailRaisedException(
                    guardrail_name=self.guardrail_name,
                    message=f"{motivo}, {direcao}",
                    status_code=400,
                    blocked_content=True,
                )
        return inputs
