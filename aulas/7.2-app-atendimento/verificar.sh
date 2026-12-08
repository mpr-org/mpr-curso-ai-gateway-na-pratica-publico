# Confere o assistente de suporte da aula 7.2.
# Rodado pelo validar-aulas.sh, num projeto descartável.
set -euo pipefail
: "${PROJETO:?rode pelo validar-aulas.sh}"

# Tudo roda dentro do contêiner da página, com o que ela tem: a chave do time.
docker compose -p "$PROJETO" exec -T app-atendimento python - <<'PY'
import json, os, urllib.error, urllib.request
from pathlib import Path

from streamlit.testing.v1 import AppTest

SEM_PROXY = urllib.request.build_opener(urllib.request.ProxyHandler({}))

# 1. Nenhuma chave de provedor no ambiente nem no código da página.
suspeitas = [n for n, v in os.environ.items() if n.endswith("_API_KEY") or v.startswith("sk-")]
assert not suspeitas, suspeitas
codigo = Path("/app/app.py").read_text(encoding="utf-8")
assert "sk-" not in codigo and "_API_KEY" not in codigo

# 2. A chave do time vale para o modelo dele e só para ele.
chave = Path(os.environ["ARQUIVO_CHAVE"]).read_text(encoding="ascii").strip()


def chamar(modelo):
    pedido = urllib.request.Request(
        os.environ["URL_GATEWAY"] + "/chat/completions",
        data=json.dumps({"model": modelo, "messages": [{"role": "user", "content": "oi"}]}).encode(),
        headers={"Authorization": "Bearer " + chave, "Content-Type": "application/json"},
    )
    try:
        with SEM_PROXY.open(pedido, timeout=60) as resposta:
            return resposta.status, resposta.read().decode()
    except urllib.error.HTTPError as erro:
        return erro.code, erro.read().decode()


status, corpo = chamar("atendimento-rapido")
assert status == 200, (status, corpo[:300])
status, corpo = chamar("pesquisa-forte")
assert status == 403 and "team_model_access_denied" in corpo, (status, corpo[:300])

# 3. A página responde e conversa, com o teste oficial do Streamlit.
for caminho in ("/_stcore/health", "/"):
    assert SEM_PROXY.open("http://127.0.0.1:8501" + caminho, timeout=10).status == 200
pagina = AppTest.from_file("/app/app.py", default_timeout=60).run()
assert not pagina.exception, pagina.exception
pagina.chat_input[0].set_value("Qual o prazo de entrega do pedido 123?").run()
assert not pagina.exception and not pagina.error, (pagina.exception, pagina.error)
resposta = pagina.chat_message[-1].markdown[0].value
assert "provedor simulado" in resposta, resposta
print("página no ar e respondendo; atendimento-rapido 200, pesquisa-forte 403; sem chave de provedor")
PY

# 4. Rodar o criar-times de novo reaproveita a chave.
saida="$(docker compose -p "$PROJETO" run --rm -T criar-times)"
echo "$saida"
case "$saida" in
  *"chave atendimento-assistente reaproveitada"*) ;;
  *) echo "o criar-times não reaproveitou a chave"; exit 1 ;;
esac
