"""Reconhecedor de CPF para o Presidio (entidade BR_CPF, idioma pt).

Segue o ponto de extensão documentado do Presidio: uma subclasse de
PatternRecognizer com regex e validate_result para o dígito verificador, o mesmo
desenho de CREDIT_CARD e PL_PESEL. Formatos reconhecidos:
  - com pontuação completa: 000.000.000-00
  - só dígitos: 00000000000
Não reconhece (limite documentado no README): espaços, pontuação mista, por extenso.
"""
from typing import List, Optional

from presidio_analyzer import Pattern, PatternRecognizer

import cpf


class BrCpfRecognizer(PatternRecognizer):
    PATTERNS = [
        Pattern("CPF com pontuação", r"(?<!\d)\d{3}\.\d{3}\.\d{3}-\d{2}(?!\d)", 0.5),
        Pattern("CPF só dígitos", r"(?<!\d)\d{11}(?!\d)", 0.3),
    ]
    CONTEXT = ["cpf", "documento", "contribuinte", "cadastro de pessoa física"]

    def __init__(
        self,
        patterns: Optional[List[Pattern]] = None,
        context: Optional[List[str]] = None,
        supported_language: str = "pt",
        supported_entity: str = "BR_CPF",
        name: Optional[str] = None,
    ):
        super().__init__(
            supported_entity=supported_entity,
            patterns=patterns if patterns else self.PATTERNS,
            context=context if context else self.CONTEXT,
            supported_language=supported_language,
            name=name,
        )

    def validate_result(self, pattern_text: str) -> bool:
        # True: o score sobe para o máximo. False: o resultado é descartado.
        return cpf.valido(pattern_text)
