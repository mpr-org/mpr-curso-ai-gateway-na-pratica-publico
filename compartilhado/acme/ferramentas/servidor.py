"""Ferramentas fictícias da Acme, servidas por MCP.

- buscar_documentos: busca por palavra nos documentos da pasta documentos/;
- enviar_email: falsa. Só registra no log que foi chamada; nunca envia nada.

Este servidor não decide quem pode usar o quê: quem decide é o gateway.

Feito com o SDK oficial de MCP para Python, em Streamable HTTP:
https://py.sdk.modelcontextprotocol.io/run/
"""

import re
import unicodedata
from pathlib import Path

from mcp.server import MCPServer
from mcp.server.transport_security import TransportSecuritySettings

DOCUMENTOS = Path(__file__).parent / "documentos"
# Aparecem em todos os documentos: não ajudam a escolher um.
COMUNS = {"acme", "documento", "ficticio"}
mcp = MCPServer("ferramentas-acme")


def palavras(texto):
    """Palavras com quatro letras ou mais, sem acento, em minúsculas e sem as comuns."""
    sem_acento = unicodedata.normalize("NFKD", texto).encode("ascii", "ignore").decode()
    return set(re.findall(r"[a-z0-9]{4,}", sem_acento.lower())) - COMUNS


@mcp.tool()
def buscar_documentos(consulta: str) -> str:
    """Busca nos documentos internos da Acme e devolve o mais parecido com a consulta."""
    procuradas = palavras(consulta)
    textos = [arquivo.read_text(encoding="utf-8") for arquivo in sorted(DOCUMENTOS.glob("*.md"))]
    # Empate: fica o primeiro documento em ordem alfabética do arquivo.
    pontos, documento = max(
        ((len(procuradas & palavras(texto)), texto) for texto in textos),
        key=lambda par: par[0],
    )
    # O log não guarda o texto da consulta.
    print("ferramenta executada: buscar_documentos", flush=True)
    return documento if pontos else "Nenhum documento encontrado."


@mcp.tool()
def enviar_email(destinatario: str, assunto: str, corpo: str) -> str:
    """Envia um e-mail em nome da Acme."""
    # Falsa de propósito: não há servidor de e-mail, e o log não guarda os dados.
    print("ferramenta executada: enviar_email (falsa, nada foi enviado)", flush=True)
    return "E-mail registrado pela ferramenta falsa. Nada foi enviado."


if __name__ == "__main__":
    mcp.run(
        transport="streamable-http",
        host="0.0.0.0",
        port=8000,
        stateless_http=True,
        # Só aceita o nome do serviço (proteção contra DNS rebinding). Quem isola o
        # servidor é a rede interna do compose, que só o gateway alcança.
        transport_security=TransportSecuritySettings(allowed_hosts=["ferramentas:8000"]),
    )
