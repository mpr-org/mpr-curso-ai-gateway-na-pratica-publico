#!/usr/bin/env bash
# Testa a aplicação e o agente da Acme de ponta a ponta: bash testar-acme.sh
#
# Copia as pastas aulas/ e compartilhado/ para um lugar temporário, com segredos descartáveis, e
# sobe a aula 7.2 e depois a 7.3 no mesmo projeto Compose, como o aluno faz.
# Além do verificar.sh de cada pasta, confere:
#   1. a passagem da 7.2 para a 7.3 reaproveita a chave e cria o time Pesquisa;
#   2. o gateway registra as chamadas com o time certo, inclusive a recusa;
#   3. liberar o e-mail à mão faz o agente acusar, e o criar-times restaura;
#   4. nenhuma chave aparece nos logs; a página não consulta o IP público;
#      o servidor de ferramentas não grava o destinatário.
# Não toca no .env nem no banco do laboratório.
# Precisa de: docker (Compose 2.27+), openssl e as portas 4000 e 8501 livres.
set -u
LC_ALL=C
export LC_ALL
unset CDPATH

AQUI="$(cd "$(dirname "$0")" && pwd)"
LOCAL_DIR="$(cd "$AQUI/../.." && pwd)"
for f in docker openssl sed grep mktemp; do
  command -v "$f" >/dev/null 2>&1 || { echo "falta a ferramenta '$f'"; exit 2; }
done
docker info >/dev/null 2>&1 || { echo "o Docker não está respondendo"; exit 2; }

TMP="$(mktemp -d)"
PROJETO="acmetest$$"
PASTA=""
limpar() {
  if [ -n "$PASTA" ]; then
    (cd "$PASTA" && docker compose -p "$PROJETO" --profile agente down -v --remove-orphans) >/dev/null 2>&1
  fi
  rm -rf "$TMP"
}
trap limpar EXIT
trap 'exit 130' INT TERM

FALHAS=0
confere() { # descrição, comando...
  d="$1"
  shift
  if "$@" >/dev/null 2>&1; then echo "PASS  $d"; else echo "FAIL  $d"; FALHAS=$((FALHAS + 1)); fi
}
contem() { case "$1" in *"$2"*) return 0 ;; *) return 1 ;; esac; }
nao() { ! "$@"; }
mostrar_fim() { tail -20 "$1" | cut -c1-200; }

# Copia só o que as aulas usam: o .env fica de fora.
mkdir -p "$TMP/repo"
cp -R "$LOCAL_DIR/aulas" "$LOCAL_DIR/compartilhado" "$TMP/repo/" || exit 2
(
  umask 077
  {
    printf 'LITELLM_MASTER_KEY=sk-%s\n' "$(openssl rand -hex 32)"
    printf 'LITELLM_SALT_KEY=%s\n' "$(openssl rand -hex 32)"
    printf 'POSTGRES_PASSWORD=%s\n' "$(openssl rand -hex 24)"
  } >"$TMP/repo/.env"
)
# Variáveis do seu shell não podem passar por cima do .env descartável.
for var in $(sed -nE 's/^#? *([A-Z_][A-Z0-9_]*)=.*/\1/p' "$LOCAL_DIR/.env.example"); do
  unset "$var"
done
AULAS="$TMP/repo/aulas"

compor() { (cd "$PASTA" && docker compose -p "$PROJETO" "$@"); }
subir() { compor up -d --build --wait --wait-timeout 600 >"$TMP/up.log" 2>&1; }
verificar() { (cd "$PASTA" && PROJETO="$PROJETO" bash verificar.sh) >"$1" 2>&1; }
criar_times() { compor run --rm -T criar-times 2>/dev/null; }
agente() { compor run --rm -T "$@" agente-pesquisa >"$TMP/agente.log" 2>&1; }
no_gateway() { compor exec -T litellm python -c "$1"; }
sql() { compor exec -T postgres psql -U litellm -d litellm -At -c "$1" 2>/dev/null; }
# O gateway grava o gasto em lotes: tenta por até um minuto.
registrado() { # condição SQL sobre "LiteLLM_SpendLogs"
  i=0
  while [ "$i" -lt 30 ]; do
    n="$(sql "select count(*) from \"LiteLLM_SpendLogs\" where $1")"
    [ "${n:-0}" -gt 0 ] && return 0
    sleep 2
    i=$((i + 1))
  done
  return 1
}

echo "# 1. Aula 7.2"
PASTA="$AULAS/7.2-app-atendimento"
if ! subir; then echo "FAIL  a pasta 7.2 não subiu"; mostrar_fim "$TMP/up.log"; exit 1; fi
if verificar "$TMP/v72.log"; then echo "PASS  verificar.sh da 7.2"; else
  echo "FAIL  verificar.sh da 7.2"; FALHAS=$((FALHAS + 1)); mostrar_fim "$TMP/v72.log"; fi

echo "# 2. Aula 7.3 sobre o mesmo banco"
PASTA="$AULAS/7.3-agente-pesquisa"
if ! subir; then echo "FAIL  a pasta 7.3 não subiu"; mostrar_fim "$TMP/up.log"; exit 1; fi
times="$(compor logs --no-color criar-times 2>&1)"
confere "a chave do Atendimento foi reaproveitada" contem "$times" "chave atendimento-assistente reaproveitada"
confere "o time Pesquisa e a chave foram criados" contem "$times" "chave pesquisa-agente criada"
if verificar "$TMP/v73.log"; then echo "PASS  verificar.sh da 7.3"; else
  echo "FAIL  verificar.sh da 7.3"; FALHAS=$((FALHAS + 1)); mostrar_fim "$TMP/v73.log"; fi
times="$(criar_times)"
confere "rodar de novo reaproveita as duas chaves" contem "$times" "chave pesquisa-agente reaproveitada"

echo "# 3. Registro no gateway"
confere "chamada do Atendimento com o time" registrado \
  "call_type='acompletion' and status='success' and metadata->>'user_api_key_team_alias'='atendimento'"
confere "chamada do modelo forte com o time Pesquisa" registrado \
  "call_type='acompletion' and model_group='pesquisa-forte' and metadata->>'user_api_key_team_alias'='pesquisa'"
confere "busca registrada com sucesso" registrado \
  "call_type='call_mcp_tool' and status='success' and mcp_namespaced_tool_name='ferramentas_acme/buscar_documentos' and metadata->>'user_api_key_team_alias'='pesquisa'"
confere "recusa do e-mail registrada como falha" registrado \
  "call_type='call_mcp_tool' and status='failure' and mcp_namespaced_tool_name='ferramentas_acme/enviar_email' and metadata->>'user_api_key_team_alias'='pesquisa'"
confere "o texto da conversa não é gravado" test \
  "$(sql "select count(*) from \"LiteLLM_SpendLogs\" where call_type='acompletion' and messages::text not in ('{}','[]','null')")" = 0

echo "# 4. Permissão mudada à mão"
LIBERAR='
import json, os, urllib.request
corpo = {"team_id": "acme-pesquisa", "object_permission": {"mcp_servers": ["ferramentas_acme"],
         "mcp_tool_permissions": {"ferramentas_acme": ["buscar_documentos", "enviar_email"]}}}
pedido = urllib.request.Request("http://127.0.0.1:4000/team/update", data=json.dumps(corpo).encode(),
         headers={"Authorization": "Bearer " + os.environ["LITELLM_MASTER_KEY"], "Content-Type": "application/json"})
urllib.request.urlopen(pedido, timeout=30)
'
confere "liberar o e-mail para o time" no_gateway "$LIBERAR"
agente --no-deps
confere "o agente acusa: sai com 3 quando o e-mail passa" test "$?" = 3
confere "e a saída mostra que a ferramenta respondeu" grep -q "Nada foi enviado" "$TMP/agente.log"
confere "com o criar-times, o bloqueio volta e o agente passa" agente
confere "a recusa do gateway volta" grep -q "is not allowed for your key/team" "$TMP/agente.log"

echo "# 5. O que não pode vazar"
(
  umask 077
  sed -n 's/^LITELLM_MASTER_KEY=//p' "$TMP/repo/.env" >"$TMP/segredos"
  compor exec -T app-atendimento cat /chave/litellm >>"$TMP/segredos"
  echo >>"$TMP/segredos"
  compor run --rm -T --no-deps --entrypoint cat agente-pesquisa /chave/litellm >>"$TMP/segredos" 2>/dev/null
  echo >>"$TMP/segredos"
)
confere "li a master key e as duas chaves para procurar" test "$(grep -c '^sk-' "$TMP/segredos")" = 3
grep '^sk-' "$TMP/segredos" >"$TMP/padroes"
compor --profile agente logs --no-color >"$TMP/logs.txt" 2>&1
confere "nenhuma chave nos logs nem nas saídas" nao grep -qF -f "$TMP/padroes" \
  "$TMP/logs.txt" "$TMP/v72.log" "$TMP/v73.log" "$TMP/agente.log" "$TMP/up.log"
compor logs --no-color app-atendimento >"$TMP/app.log" 2>&1
confere "o log da página foi lido" grep -q "You can now view" "$TMP/app.log"
confere "a página não imprime o IP público" nao grep -q "External URL" "$TMP/app.log"
compor logs --no-color ferramentas >"$TMP/ferramentas.log" 2>&1
confere "o log do servidor de ferramentas foi lido" grep -q "ferramenta executada" "$TMP/ferramentas.log"
confere "o servidor de ferramentas não grava o destinatário" nao grep -q "example.com" "$TMP/ferramentas.log"

echo "# 6. Chave bloqueada continua bloqueada"
BLOQUEAR='
import hashlib, json, os, urllib.request
chave = open("/chaves/pesquisa/litellm").read().strip()
corpo = {"key": hashlib.sha256(chave.encode()).hexdigest()}
pedido = urllib.request.Request("http://litellm:4000/key/block", data=json.dumps(corpo).encode(),
         headers={"Authorization": "Bearer " + os.environ["LITELLM_MASTER_KEY"], "Content-Type": "application/json"})
urllib.request.urlopen(pedido, timeout=30)
'
confere "bloquear a chave do agente" compor run --rm -T --no-deps --entrypoint python criar-times -c "$BLOQUEAR"
times="$(criar_times)"
confere "o criar-times não troca a chave bloqueada" contem "$times" "chave pesquisa-agente reaproveitada"
confere "o agente falha com a chave bloqueada" nao agente
# O cliente vê só o 401; o motivo fica no log do gateway.
confere "o gateway responde 401 ao agente" grep -q "401 Unauthorized" "$TMP/agente.log"
compor logs --no-color litellm >"$TMP/litellm.log" 2>&1
confere "e registra o motivo: chave bloqueada" grep -q "Key is blocked" "$TMP/litellm.log"

echo "# 7. Chave apagada é trocada"
APAGAR='
import json, os, urllib.request
pedido = urllib.request.Request("http://litellm:4000/key/delete", data=json.dumps({"key_aliases": ["pesquisa-agente"]}).encode(),
         headers={"Authorization": "Bearer " + os.environ["LITELLM_MASTER_KEY"], "Content-Type": "application/json"})
urllib.request.urlopen(pedido, timeout=30)
'
confere "apagar a chave do agente" compor run --rm -T --no-deps --entrypoint python criar-times -c "$APAGAR"
times="$(criar_times)"
confere "o criar-times cria uma chave nova" contem "$times" "chave pesquisa-agente criada"
confere "e o agente volta a funcionar" agente

echo
if [ "$FALHAS" -gt 0 ]; then
  echo "$FALHAS falha(s)"
  exit 1
fi
echo "todos os testes passaram"
