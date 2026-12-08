# Confere que o gateway consegue chamar o provedor simulado.
# Rodado pelo validar-aulas.sh, num projeto descartável: cadastra um modelo
# temporário pela API, chama, e apaga.
set -euo pipefail
: "${PROJETO:?rode pelo validar-aulas.sh}"

docker compose -p "$PROJETO" exec -T litellm python - <<'PY'
import json, os, time, urllib.error, urllib.request

CHAVE = os.environ["LITELLM_MASTER_KEY"]

def chamar(rota, corpo):
    pedido = urllib.request.Request(
        "http://127.0.0.1:4000" + rota,
        data=json.dumps(corpo).encode(),
        headers={"Authorization": "Bearer " + CHAVE,
                 "Content-Type": "application/json"},
    )
    with urllib.request.urlopen(pedido, timeout=30) as resposta:
        return resposta.read().decode()

chamar("/model/new", {
    "model_name": "verificacao",
    "litellm_params": {"model": "openai/simulado", "api_key": "sem-chave",
                       "api_base": "http://simulado:8000/v1"},
    "model_info": {"id": "verificacao"},
})
conversa = {"model": "verificacao",
            "messages": [{"role": "user", "content": "uma pergunta de teste"}]}
try:
    for tentativa in range(30):
        try:
            resposta = json.loads(chamar("/v1/chat/completions", conversa))
            break
        except urllib.error.HTTPError:
            if tentativa == 29:
                raise
            time.sleep(2)
    assert "provedor simulado" in resposta["choices"][0]["message"]["content"]
    assert resposta["usage"]["prompt_tokens"] == 4, resposta["usage"]
    fluxo = chamar("/v1/chat/completions", {**conversa, "stream": True})
    assert "data: [DONE]" in fluxo, fluxo[-200:]
    print("gateway chamou o simulado, com e sem streaming")
finally:
    chamar("/model/delete", {"id": "verificacao"})
PY

# Testa o próprio simulado com contêineres descartáveis (porta aleatória em
# 127.0.0.1, sem relação com o projeto da aula).
sh ../../compartilhado/simulado/testar-simulado.sh
