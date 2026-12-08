"""Assistente de suporte do time Atendimento da Acme (empresa fictícia).

A aplicação só conhece o gateway: o endereço, o nome do modelo e a chave
virtual do time, lida de um arquivo. Nenhuma chave de provedor entra aqui.

Segue o tutorial oficial do Streamlit para aplicações de chat:
https://docs.streamlit.io/develop/tutorials/chat-and-llm-apps/build-conversational-apps
"""

import logging
import os
from pathlib import Path

import openai
import streamlit as st

# O nome é um grupo do gateway: trocar de provedor não muda esta linha.
MODELO = "atendimento-rapido"
INSTRUCOES = (
    "Você é o assistente de suporte da Acme, uma empresa fictícia. "
    "Responda em português, em poucas frases."
)
MAXIMO_DE_TOKENS = 500

st.title("Suporte Acme")
st.caption("Assistente de demonstração. Não digite dados reais de pessoas.")

# O SDK da OpenAI aponta para o gateway e usa a chave virtual do time.
cliente = openai.OpenAI(
    base_url=os.environ["URL_GATEWAY"],
    api_key=Path(os.environ["ARQUIVO_CHAVE"]).read_text(encoding="ascii").strip(),
    max_retries=0,  # quem repete e troca de destino é o gateway
)

if "mensagens" not in st.session_state:
    st.session_state.mensagens = []

for mensagem in st.session_state.mensagens:
    with st.chat_message(mensagem["role"]):
        st.markdown(mensagem["content"])

if pergunta := st.chat_input("Como podemos ajudar?"):
    st.session_state.mensagens.append({"role": "user", "content": pergunta})
    with st.chat_message("user"):
        st.markdown(pergunta)
    with st.chat_message("assistant"):
        try:
            fluxo = cliente.chat.completions.create(
                model=MODELO,
                messages=[{"role": "system", "content": INSTRUCOES}]
                + st.session_state.mensagens,
                max_completion_tokens=MAXIMO_DE_TOKENS,
                stream=True,
            )
            resposta = st.write_stream(fluxo)
        except openai.APIError as erro:
            # Orçamento, limite ou modelo não permitido: quem decide é o gateway.
            # O cliente vê só o status; o detalhe vai para o log.
            logging.warning("o gateway recusou o pedido: %s", erro)
            st.session_state.mensagens.pop()
            status = getattr(erro, "status_code", "sem resposta")
            st.error(f"Não consegui responder agora (gateway: {status}).")
        else:
            st.session_state.mensagens.append(
                {"role": "assistant", "content": resposta}
            )
