# Confere o agente e as ferramentas MCP da aula 7.3.
# Rodado pelo validar-aulas.sh, num projeto descartável.
set -euo pipefail
: "${PROJETO:?rode pelo validar-aulas.sh}"

falhar() { echo "$1"; exit 1; }
ferramentas_chamadas() { # quantas vezes o servidor de ferramentas executou $1
  docker compose -p "$PROJETO" logs --no-color ferramentas |
    grep -c "ferramenta executada: $1" || true
}

# 1. O agente: lista filtrada, uso da busca e recusa do e-mail pelo gateway.
saida="$(docker compose -p "$PROJETO" run --rm -T --build agente-pesquisa \
  "Qual é o prazo para pedir reembolso na Acme?")" || falhar "o agente terminou com erro"
echo "$saida"
lista="$(printf '%s\n' "$saida" | sed -n '/^1)/,/^2)/p' | grep -c '^   - ' || true)"
[ "$lista" = 1 ] || falhar "o time deveria ver uma ferramenta só, viu $lista"
case "$saida" in
  *"- ferramentas_acme-buscar_documentos"*) ;;
  *) falhar "a ferramenta liberada não é a busca" ;;
esac
case "$saida" in
  *"sete dias corridos"*) ;;
  *) falhar "a busca não trouxe o documento de reembolso" ;;
esac
case "$saida" in
  *"Tool 'enviar_email' is not allowed for your key/team on server 'ferramentas_acme'"*) ;;
  *) falhar "faltou a recusa do gateway" ;;
esac

# 2. Quem recusou foi o gateway: o pedido de e-mail nem chegou ao servidor.
[ "$(ferramentas_chamadas buscar_documentos)" -ge 1 ] || falhar "a busca não chegou ao servidor"
[ "$(ferramentas_chamadas enviar_email)" = 0 ] || falhar "o e-mail chegou ao servidor de ferramentas"

# 3. A ferramenta existe e responde: com a chave mestra, o gateway deixa passar.
docker compose -p "$PROJETO" exec -T litellm python - <<'PY'
import json, os, urllib.request

CHAVE = os.environ["LITELLM_MASTER_KEY"]


def pedir(rota, corpo=None):
    pedido = urllib.request.Request(
        "http://127.0.0.1:4000" + rota,
        data=json.dumps(corpo).encode() if corpo else None,
        headers={"Authorization": "Bearer " + CHAVE, "Content-Type": "application/json"},
    )
    with urllib.request.urlopen(pedido, timeout=60) as resposta:
        return json.loads(resposta.read())


servidor = next(s for s in pedir("/v1/mcp/server") if s["server_name"] == "ferramentas_acme")
resposta = pedir("/mcp-rest/tools/call", {
    "server_id": servidor["server_id"], "name": "enviar_email",
    "arguments": {"destinatario": "cliente@example.com", "assunto": "teste", "corpo": "teste"},
})
assert "Nada foi enviado" in json.dumps(resposta, ensure_ascii=False), resposta
PY
[ "$(ferramentas_chamadas enviar_email)" = 1 ] || falhar "a chave mestra deveria alcançar a ferramenta"

# 4. O time Atendimento não tem ferramenta nenhuma; o Pesquisa conecta (controle).
#    E só o gateway alcança o servidor de ferramentas: os outros nem resolvem o nome.
CONECTAR='
import json, os, socket, sys, urllib.error, urllib.request
from pathlib import Path

chave = Path(os.environ["ARQUIVO_CHAVE"]).read_text(encoding="ascii").strip()
pedido = urllib.request.Request(
    "http://litellm:4000/mcp",
    data=json.dumps({"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {
        "protocolVersion": "2025-06-18", "capabilities": {},
        "clientInfo": {"name": "verificar", "version": "1"}}}).encode(),
    headers={"x-litellm-api-key": "Bearer " + chave, "Content-Type": "application/json",
             "Accept": "application/json, text/event-stream"},
)
try:
    status = urllib.request.urlopen(pedido, timeout=30).status
except urllib.error.HTTPError as erro:
    status = erro.code
assert status == int(sys.argv[1]), status
try:
    socket.create_connection(("ferramentas", 8000), 3).close()
except OSError:
    pass
else:
    raise SystemExit("o servidor de ferramentas está ao alcance fora do gateway")
'
docker compose -p "$PROJETO" exec -T app-atendimento python -c "$CONECTAR" 403
docker compose -p "$PROJETO" run --rm -T --no-deps --entrypoint python agente-pesquisa -c "$CONECTAR" 200

# 5. Nenhuma chave de provedor no agente.
docker compose -p "$PROJETO" run --rm -T --entrypoint python agente-pesquisa -c '
import os
from pathlib import Path
suspeitas = [n for n, v in os.environ.items() if n.endswith("_API_KEY") or v.startswith("sk-")]
assert not suspeitas, suspeitas
codigo = Path("/app/agente.py").read_text(encoding="utf-8")
assert "sk-" not in codigo and "_API_KEY" not in codigo
'
echo "agente: lista filtrada, busca usada, e-mail recusado pelo gateway; Atendimento sem ferramentas; sem chave de provedor"
