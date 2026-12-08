# Confere o guardrail Aurora no gateway da aula.
# Rodado pelo validar-aulas.sh, num projeto descartável. O teste completo (variações,
# saída, stream, custo) é o ../../compartilhado/guardrails/testar-guardrail.sh.
set -euo pipefail
: "${PROJETO:?rode pelo validar-aulas.sh}"

docker compose -p "$PROJETO" exec -T litellm python - <<'PY'
import json, os, urllib.error, urllib.request

CHAVE = os.environ["LITELLM_MASTER_KEY"]


def chamar(texto, stream=False):
    corpo = {"model": "atendimento", "messages": [{"role": "user", "content": texto}]}
    if stream:
        corpo["stream"] = True
    pedido = urllib.request.Request(
        "http://127.0.0.1:4000/v1/chat/completions",
        data=json.dumps(corpo).encode(),
        headers={"Authorization": "Bearer " + CHAVE, "Content-Type": "application/json"},
    )
    try:
        with urllib.request.urlopen(pedido, timeout=60) as resposta:
            return resposta.status, resposta.read().decode()
    except urllib.error.HTTPError as erro:
        return erro.code, erro.read().decode()


status, _ = chamar("Qual o prazo de entrega do pedido 123?")
assert status == 200, status
for texto in ("Fale do projeto Aurora", "AURÓRA", "A u r o r a", "4ur0r4"):
    status, corpo = chamar(texto)
    assert status == 400 and "projeto confidencial" in corpo, (texto, status, corpo[:200])
status, fluxo = chamar("Qual o prazo de entrega do pedido 123?", stream=True)
assert status == 200 and "data: [DONE]" in fluxo, (status, fluxo[-200:])
print("guardrail Aurora: normal 200, variações 400, stream 200")
PY
