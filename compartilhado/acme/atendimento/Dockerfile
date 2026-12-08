# Página de suporte do time Atendimento.
# Base fixada pelo digest do índice multi-arquitetura (amd64 e arm64).
FROM python:3.13.18-slim-trixie@sha256:168d3a5d10f2152f8e8d77b6843ac82c22a846cfefeef7afdf9aa630404e82a7

ENV PIP_DISABLE_PIP_VERSION_CHECK=1 PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1
WORKDIR /app

# Só entra o que foi conferido: versões exatas, com hash e sem compilar nada
# (https://pip.pypa.io/en/stable/topics/secure-installs/).
COPY requirements.txt .
RUN pip install --no-cache-dir --require-hashes --only-binary=:all: -r requirements.txt

RUN useradd --system --uid 10001 --create-home app
COPY app.py .
USER 10001

EXPOSE 8501
# browser.serverAddress: sem ele, o Streamlit consulta um serviço externo e
# imprime no log o IP público da máquina.
ENTRYPOINT ["streamlit", "run", "app.py", \
    "--server.port=8501", "--server.address=0.0.0.0", "--server.headless=true", \
    "--server.fileWatcherType=none", "--client.toolbarMode=viewer", \
    "--browser.serverAddress=localhost", "--browser.gatherUsageStats=false"]
