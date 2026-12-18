# A primeira requisição com o SDK oficial da OpenAI, apontada para o gateway.
# Roda dentro do contêiner do gateway, que já traz o SDK:
#   docker compose exec -T litellm python - < primeira_requisicao.py
import os

from openai import OpenAI

cliente = OpenAI(
    base_url="http://localhost:4000/v1",       # 1. o endereço do gateway
    api_key=os.environ["LITELLM_MASTER_KEY"],  # 2. a chave do gateway
)

resposta = cliente.chat.completions.create(
    model="atendimento-rapido",  # o nome do config.yaml, não o do provedor
    messages=[
        {"role": "user", "content": "Qual o prazo do pedido 123?"},
    ],
)

print(resposta.choices[0].message.content)
print("tokens:", resposta.usage.total_tokens)
