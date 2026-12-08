# Agente do time Pesquisa. Ambiente separado do servidor de ferramentas: o
# langchain-mcp-adapters usa o SDK mcp 1.x e conversa com o gateway pela rede.
# Base fixada pelo digest do índice multi-arquitetura (amd64 e arm64).
FROM python:3.13.18-slim-trixie@sha256:168d3a5d10f2152f8e8d77b6843ac82c22a846cfefeef7afdf9aa630404e82a7

ENV PIP_DISABLE_PIP_VERSION_CHECK=1 PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1
WORKDIR /app

# Só entra o que foi conferido: versões exatas, com hash e sem compilar nada
# (https://pip.pypa.io/en/stable/topics/secure-installs/).
COPY requirements.txt .
RUN pip install --no-cache-dir --require-hashes --only-binary=:all: -r requirements.txt

COPY agente.py .
USER 65534:65534

ENTRYPOINT ["python", "agente.py"]
