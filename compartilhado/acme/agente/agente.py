"""Agente do time Pesquisa da Acme (empresa fictícia).

Só conhece o gateway: o modelo "pesquisa-forte" e o endereço MCP do gateway
(/mcp), os dois com a mesma chave virtual do time. Não há chave de provedor nem
o endereço do servidor de ferramentas aqui.

Mostra três coisas:
1. a lista de ferramentas que o gateway entrega ao time;
2. o agente respondendo uma pergunta com a busca em documentos;
3. uma chamada forçada de envio de e-mail, com a mesma sessão e a mesma chave,
   recusada pelo gateway.

Código de saída: 0 quando o gateway recusa o e-mail com a mensagem de
permissão; 2 em outro erro na chamada forçada; 3 se o e-mail passou (a
permissão não bloqueou). O 1 fica para falha do próprio programa.

LangChain: https://docs.langchain.com/oss/python/langchain/agents
MCP no LangChain: https://docs.langchain.com/oss/python/langchain/mcp
"""

import asyncio
import os
import sys
from pathlib import Path

from langchain.agents import create_agent
from langchain_mcp_adapters.client import MultiServerMCPClient
from langchain_mcp_adapters.tools import load_mcp_tools
from langchain_openai import ChatOpenAI

# O nome é um grupo do gateway: trocar de provedor não muda esta linha.
MODELO = "pesquisa-forte"
INSTRUCOES = (
    "Você é o agente de pesquisa da Acme, uma empresa fictícia. "
    "Consulte os documentos internos antes de responder. "
    "Responda em português, em poucas frases."
)
PERGUNTA_PADRAO = "Qual é o prazo para pedir reembolso na Acme?"
MAXIMO_DE_TOKENS = 500
# Teto de passos do grafo: um agente preso em ferramentas para sozinho.
LIMITE_DE_PASSOS = 8
# O gateway põe o nome do servidor na frente do nome de cada ferramenta.
BLOQUEADA = "ferramentas_acme-enviar_email"
RECUSA_DO_GATEWAY = "is not allowed for your key/team"


async def main(pergunta):
    gateway = os.environ["URL_GATEWAY"]
    chave = Path(os.environ["ARQUIVO_CHAVE"]).read_text(encoding="ascii").strip()
    mcp = MultiServerMCPClient(
        {
            "gateway": {
                "transport": "http",  # Streamable HTTP
                "url": f"{gateway}/mcp",
                "headers": {"x-litellm-api-key": f"Bearer {chave}"},
            }
        }
    )
    modelo = ChatOpenAI(
        model=MODELO,
        base_url=f"{gateway}/v1",
        api_key=chave,
        max_completion_tokens=MAXIMO_DE_TOKENS,
        max_retries=0,  # quem repete e troca de destino é o gateway
    )

    async with mcp.session("gateway") as sessao:
        ferramentas = await load_mcp_tools(sessao)
        print("1) Ferramentas que o gateway entregou ao time:")
        for ferramenta in ferramentas:
            print(f"   - {ferramenta.name}")

        print(f"\n2) Pergunta: {pergunta}")
        agente = create_agent(modelo, ferramentas, system_prompt=INSTRUCOES)
        resultado = await agente.ainvoke(
            {"messages": [{"role": "user", "content": pergunta}]},
            config={"recursion_limit": LIMITE_DE_PASSOS},
        )
        for mensagem in resultado["messages"]:
            if mensagem.type == "ai":
                for pedido in mensagem.tool_calls:
                    print(f"   o modelo pediu a ferramenta {pedido['name']}")
                if mensagem.text:
                    print(f"   resposta do agente: {mensagem.text}")
            elif mensagem.type == "tool":
                print(f"   a ferramenta devolveu: {mensagem.text.strip()[:300]}")

        # O agente nem sabe que esta ferramenta existe: a chamada é forçada para
        # provar que a recusa vem do gateway, e não da lista que o agente recebeu.
        print(f"\n3) Chamada forçada de {BLOQUEADA}, com a mesma chave:")
        recusa = await sessao.call_tool(
            BLOQUEADA,
            {
                "destinatario": "cliente@example.com",
                "assunto": "Teste de permissão",
                "corpo": "Mensagem fictícia.",
            },
        )
        texto = " ".join(parte.text for parte in recusa.content if parte.type == "text")
        print(f"   erro: {'sim' if recusa.isError else 'não'}")
        print(f"   o gateway respondeu: {texto}")

    if recusa.isError and RECUSA_DO_GATEWAY in texto:
        return 0
    if recusa.isError:
        print("   (outro erro: não é a recusa de permissão do gateway)")
        return 2
    print("   (a ferramenta respondeu: a permissão do time não bloqueou)")
    return 3


if __name__ == "__main__":
    sys.exit(asyncio.run(main(" ".join(sys.argv[1:]) or PERGUNTA_PADRAO)))
