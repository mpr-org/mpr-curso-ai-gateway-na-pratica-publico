"""Ponto de entrada do analisador: registra o BrCpfRecognizer e entrega o app oficial.

O Presidio acha a classe de um reconhecedor pelo nome entre as subclasses de
EntityRecognizer já importadas. Importar o módulo antes de criar o app basta;
nenhum arquivo da biblioteca é alterado.
"""
import reconhecedor_cpf  # noqa: F401  (o import registra a subclasse)
from app import create_app  # noqa: F401  (usado pelo gunicorn: app_br:create_app())
