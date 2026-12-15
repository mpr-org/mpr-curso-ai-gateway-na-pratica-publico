#!/usr/bin/env bash
# Testa o script de carga de ponta a ponta: bash testar-carga.sh
#
# Sobe, num projeto Compose descartável, o LiteLLM, o Postgres e os dois provedores
# simulados, cria os times atendimento e pesquisa com uma chave virtual cada e confere:
#   1. chave do Pesquisa abaixo de qualquer limite: só sucessos, taxa e p95;
#   2. chave do Atendimento com rpm_limit: sucessos até o limite, o resto 429;
#   3. o /metrics depois dos 429 (só informativo: vira entrada do lab L7);
#   4. provedor "simulado" derrubado no meio da carga: o que o cliente vê;
#   5. Ctrl-C: o resumo sai mesmo assim;
#   6. chave errada: aborta com mensagem clara;
#   7. concorrência fixa (VUS), rampa de taxa (TAXA_FINAL) e streaming (STREAM=1);
#   8. toda a saída em ASCII, sem ANSI, até 80 colunas e sem chave inteira.
# Não toca no .env: usa segredos descartáveis e não publica a porta 4000.
# O que o teste não prova sai como PENDÊNCIA, sem contar como falha.
# Precisa de: docker (Compose 2.27+), curl, python3, openssl.
# COMPOSE_BIN aponta para outro binário do Compose (para testar a versão mínima).
set -u
LC_ALL=C
export LC_ALL
unset CDPATH

AQUI="$(cd "$(dirname "$0")" && pwd)"
COMPOSE_DIR="$AQUI/../compose"
for f in docker curl python3 openssl; do
  command -v "$f" >/dev/null 2>&1 || { echo "falta a ferramenta '$f'"; exit 2; }
done
docker info >/dev/null 2>&1 || { echo "o Docker não está respondendo"; exit 2; }

TMP="$(mktemp -d)"
PROJETO="cargatest$$"
SOBE=0
dc() {
  if [ -n "${COMPOSE_BIN:-}" ]; then
    "$COMPOSE_BIN" --ansi never -p "$PROJETO" -f "$TMP/compose.yaml" "$@"
  else
    docker compose --ansi never -p "$PROJETO" -f "$TMP/compose.yaml" "$@"
  fi
}
limpar() {
  docker rm -f "$PROJETO-int" >/dev/null 2>&1
  if [ "$SOBE" = 1 ]; then
    dc --profile carga down -v --remove-orphans >/dev/null 2>&1
  fi
  rm -rf "$TMP"
}
trap limpar EXIT
trap 'exit 130' INT TERM

FALHAS=0
PENDENCIAS=0
confere() { # descrição, comando...
  d="$1"
  shift
  if "$@" >/dev/null 2>&1; then echo "PASS  $d"; else echo "FAIL  $d"; FALHAS=$((FALHAS + 1)); fi
}
pendencia() { echo "PEND  $1"; PENDENCIAS=$((PENDENCIAS + 1)); }
contem() { grep -qF -- "$2" "$1"; }
nao() { ! "$@"; }
entre() { awk -v v="$1" -v a="$2" -v b="$3" 'BEGIN { exit !(v != "" && v + 0 >= a && v + 0 <= b) }'; }
mostrar() { sed 's/^/      /' "$1"; }

# --- Ambiente descartável -------------------------------------------------
MASTER="sk-$(openssl rand -hex 16)"
{
  printf 'LITELLM_MASTER_KEY=%s\n' "$MASTER"
  printf 'LITELLM_SALT_KEY=%s\n' "$(openssl rand -hex 16)"
  printf 'POSTGRES_PASSWORD=%s\n' "$(openssl rand -hex 12)"
  printf 'SIMULADO_LATENCIA_MS=200\n'
  printf 'SIMULADO_B_LATENCIA_MS=200\n'
} >"$TMP/.env"
# Variáveis do seu shell não podem passar por cima do .env descartável.
for var in $(sed -nE 's/^#? *([A-Z_][A-Z0-9_]*)=.*/\1/p' "$AQUI/../../.env.example"); do
  unset "$var"
done
unset CHAVE MODELO TAXA TAXA_FINAL VUS DURACAO TIMEOUT URL MAX_TOKENS STREAM TESTID K6_OUT

# atendimento-rapido tem dois destinos; pesquisa-forte, só o primeiro.
cat >"$TMP/config.yaml" <<'EOF'
model_list:
  - model_name: atendimento-rapido
    litellm_params:
      model: openai/simulado
      api_base: http://simulado:8000/v1
      api_key: sem-chave
  - model_name: atendimento-rapido
    litellm_params:
      model: openai/simulado
      api_base: http://simulado-b:8000/v1
      api_key: sem-chave
  - model_name: pesquisa-forte
    litellm_params:
      model: openai/simulado
      api_base: http://simulado:8000/v1
      api_key: sem-chave
litellm_settings:
  callbacks: ["prometheus"]
EOF

cat >"$TMP/override.yaml" <<'EOF'
services:
  litellm:
    command: ["--config", "/app/config.yaml", "--port", "4000"]
    volumes:
      - ./config.yaml:/app/config.yaml:ro,z
    ports: !override
      - "127.0.0.1::4000"
    depends_on:
      simulado:
        condition: service_healthy
      simulado-b:
        condition: service_healthy
EOF

cat >"$TMP/compose.yaml" <<EOF
include:
  - path:
      - $COMPOSE_DIR/postgres.yaml
      - $COMPOSE_DIR/litellm.yaml
      - $TMP/override.yaml
    project_directory: $TMP
    env_file: $TMP/.env
  - path: $COMPOSE_DIR/simulado.yaml
    env_file: $TMP/.env
  - path: $COMPOSE_DIR/simulado-b.yaml
    env_file: $TMP/.env
  - path: $COMPOSE_DIR/carga.yaml
    env_file: $TMP/.env
EOF

echo "Compose: $(dc version --short 2>/dev/null)"
echo "Subindo o gateway num projeto descartável..."
SOBE=1
if ! dc up -d --wait --wait-timeout 300 >"$TMP/up.log" 2>&1; then
  tail -20 "$TMP/up.log" | cut -c1-80
  dc logs --no-color --tail 20 litellm | cut -c1-80
  echo "o gateway não subiu"
  exit 1
fi
confere "o serviço carga não sobe no up" nao sh -c \
  "docker ps -a --format '{{.Names}}' | grep -q '^$PROJETO-carga'"
BASE="http://$(dc port litellm 4000)"

# A chave vai por arquivo de cabeçalho, para não aparecer na lista de processos.
printf 'Authorization: Bearer %s\n' "$MASTER" >"$TMP/auth"
api() { # caminho, corpo JSON
  curl -sS -m 30 -H "@$TMP/auth" -H 'Content-Type: application/json' -d "$2" "$BASE$1"
}
campo() { python3 -I -c 'import json,sys; print(json.load(sys.stdin)[sys.argv[1]])' "$1"; }

LIMITE=30
time_atendimento="$(api /team/new '{"team_alias":"atendimento"}' | campo team_id)"
time_pesquisa="$(api /team/new '{"team_alias":"pesquisa"}' | campo team_id)"
chave() { # corpo JSON
  api /key/generate "$1" | campo key
}
K_PESQUISA="$(chave "{\"team_id\":\"$time_pesquisa\",\"key_alias\":\"pesquisa\"}")"
K_LIMITADA="$(chave "{\"team_id\":\"$time_atendimento\",\"key_alias\":\"atendimento\",\"rpm_limit\":$LIMITE}")"
K_FALHA="$(chave "{\"team_id\":\"$time_atendimento\",\"key_alias\":\"atendimento-falha\"}")"
if [ -z "$K_PESQUISA" ] || [ -z "$K_LIMITADA" ] || [ -z "$K_FALHA" ]; then
  echo "não consegui criar times e chaves"
  exit 1
fi

TUDO="$TMP/tudo.txt"
: >"$TUDO"
carga() { # arquivo de saída, chave, opções -e...
  saida="$1"
  CHAVE="$2"
  export CHAVE
  shift 2
  dc run --rm -T -e CHAVE "$@" carga >"$saida" 2>&1
  codigo=$?
  unset CHAVE
  cat "$saida" >>"$TUDO"
  return "$codigo"
}
# Leitura do resumo.
enviadas() { awk '/^Resultado:/ { print $2 }' "$1"; }
taxa() { sed -n 's/^Resultado:.*(\([0-9.]*\),\([0-9]\) req\/s.*/\1.\2/p' "$1"; }
linha() { awk -v n="$2" '$1 == n { v = $2 } END { print v + 0 }' "$1"; }
p95() { awk '$1 == "sucessos" { gsub(/\./, "", $3); print $3 }' "$1"; }
sem_resposta() { awk '/^  sem resposta/ { v = $3 } END { print v + 0 }' "$1"; }

# --- 1. Pesquisa: só sucessos ---------------------------------------------
echo
echo "1. Chave do Pesquisa, 5 req/s por 10s"
carga "$TMP/pesquisa.txt" "$K_PESQUISA" -e MODELO=pesquisa-forte -e TAXA=5 -e DURACAO=10s
rc=$?
mostrar "$TMP/pesquisa.txt"
n="$(enviadas "$TMP/pesquisa.txt")"
confere "terminou com código 0" test "$rc" -eq 0
confere "enviou cerca de 50 pedidos" entre "$n" 49 52
confere "todos com sucesso" test "$(linha "$TMP/pesquisa.txt" sucesso)" = "$n"
confere "taxa real a 10% da pedida" entre "$(taxa "$TMP/pesquisa.txt")" 4.5 5.5
confere "p95 entre a latência do simulado e 600 ms" entre "$(p95 "$TMP/pesquisa.txt")" 200 600
confere "nenhum erro visto" contem "$TMP/pesquisa.txt" "Nenhum erro visto"

# --- 2. Atendimento: rpm_limit ---------------------------------------------
echo
echo "2. Chave do Atendimento com rpm_limit=$LIMITE, 5 req/s por 10s"
carga "$TMP/limite.txt" "$K_LIMITADA" -e TAXA=5 -e DURACAO=10s
mostrar "$TMP/limite.txt"
n="$(enviadas "$TMP/limite.txt")"
ok="$(linha "$TMP/limite.txt" sucesso)"
recusadas="$(linha "$TMP/limite.txt" 429)"
echo "MEDIDO limite $LIMITE rpm: $n enviadas, $ok sucessos, $recusadas com 429"
confere "houve 429" test "$recusadas" -gt 0
confere "sucessos perto do limite (até $((LIMITE + 2)))" entre "$ok" $((LIMITE - 2)) $((LIMITE + 2))
confere "sucessos + 429 = enviadas" test $((ok + recusadas)) -eq "${n:-0}"

echo "   de novo, ainda no mesmo minuto (o limite já estourado não aborta)"
carga "$TMP/limite2.txt" "$K_LIMITADA" -e TAXA=2 -e DURACAO=3s
mostrar "$TMP/limite2.txt"
confere "a segunda rodada roda e vê 429" test "$(linha "$TMP/limite2.txt" 429)" -gt 0

# --- 3. /metrics (informativo, para o L7) -----------------------------------
echo
echo "3. /metrics depois dos 429 (informativo)"
sem="$(curl -s -m 15 -o /dev/null -w '%{http_code}' "$BASE/metrics/")"
echo "INFO  /metrics/ sem chave: status $sem"
echo "INFO  /metrics sem barra: status $(curl -s -m 15 -o /dev/null -w '%{http_code}' -H "@$TMP/auth" "$BASE/metrics")"
curl -s -m 15 -H "@$TMP/auth" "$BASE/metrics/" >"$TMP/metricas.txt"
if grep '^litellm_proxy_failed_requests_metric' "$TMP/metricas.txt" |
  grep 'exception_status="429"' | grep -q 'team_alias="atendimento"'; then
  echo "INFO  429 do limitador aparece em litellm_proxy_failed_requests_metric"
  echo "INFO  com team_alias=\"atendimento\", sem licença"
else
  pendencia "L7: o 429 não apareceu em /metrics com team_alias"
fi

# --- 4. Queda do provedor ---------------------------------------------------
echo
echo "4. Chave do Atendimento sem limite, 5 req/s por 20s; simulado cai aos 5s"
(
  i=0
  until docker ps --format '{{.Names}}' | grep -q "^$PROJETO-carga" || [ "$i" -ge 60 ]; do
    i=$((i + 1))
    sleep 1
  done
  sleep 5
  dc stop -t 0 simulado >/dev/null 2>&1
) &
derruba=$!
carga "$TMP/queda.txt" "$K_FALHA" -e TAXA=5 -e DURACAO=20s -e TIMEOUT=10s
rc=$?
wait "$derruba"
mostrar "$TMP/queda.txt"
confere "a carga terminou" test "$rc" -eq 0
confere "o simulado ficou parado" nao sh -c \
  "docker ps --format '{{.Names}}' | grep -q '^$PROJETO-simulado-1$'"
n="$(enviadas "$TMP/queda.txt")"
ok="$(linha "$TMP/queda.txt" sucesso)"
echo "MEDIDO queda: $n enviadas, $ok sucessos, $(sem_resposta "$TMP/queda.txt") sem resposta"
echo "MEDIDO $(grep -E '^(Erros vistos|Nenhum erro)' "$TMP/queda.txt")"
confere "a taxa se manteve durante a queda" contem "$TMP/queda.txt" ", 0 nao enviadas"
confere "o simulado-b seguiu atendendo" test "$ok" -gt $((${n:-100} / 2))
dc start simulado >/dev/null 2>&1

# --- 5. Ctrl-C --------------------------------------------------------------
echo
echo "5. Interrupção (SIGINT) no meio de uma carga de 60s"
CHAVE="$K_PESQUISA"
export CHAVE
dc run --rm -T --name "$PROJETO-int" -e CHAVE -e MODELO=pesquisa-forte \
  -e TAXA=5 -e DURACAO=60s carga >"$TMP/int.txt" 2>&1 &
rodando=$!
unset CHAVE
i=0
until docker ps --format '{{.Names}}' | grep -q "^$PROJETO-int$" || [ "$i" -ge 60 ]; do
  i=$((i + 1))
  sleep 1
done
sleep 8
docker kill -s INT "$PROJETO-int" >/dev/null 2>&1
wait "$rodando"
rc=$?
cat "$TMP/int.txt" >>"$TUDO"
mostrar "$TMP/int.txt"
confere "o resumo saiu mesmo assim" contem "$TMP/int.txt" "Resultado:"
confere "código de saída 105" test "$rc" -eq 105
confere "taxa calculada sobre o tempo que rodou" entre "$(taxa "$TMP/int.txt")" 4.5 5.5

# --- 6. Chave errada --------------------------------------------------------
echo
echo "6. Chave que não existe"
carga "$TMP/errada.txt" "sk-chaveficticia0000000000" -e DURACAO=3s
rc=$?
mostrar "$TMP/errada.txt"
confere "aborta com código diferente de 0" test "$rc" -ne 0
confere "diz que o gateway recusou a chave" contem "$TMP/errada.txt" "recusou a chave"
confere "nenhum pedido enviado" contem "$TMP/errada.txt" "Nenhum pedido enviado"

# --- 7. Concorrência fixa e rampa -------------------------------------------
echo
echo "7a. Concorrência fixa: VUS=10 por 8s"
carga "$TMP/vus.txt" "$K_PESQUISA" -e MODELO=pesquisa-forte -e VUS=10 -e DURACAO=8s
rc=$?
mostrar "$TMP/vus.txt"
n="$(enviadas "$TMP/vus.txt" | tr -d .)"
confere "terminou com código 0" test "$rc" -eq 0
confere "o título diz 10 simultâneos" contem "$TMP/vus.txt" "10 simultaneos por 8s"
confere "todos com sucesso" test "$(linha "$TMP/vus.txt" sucesso)" = "$n"
# Lei de Little: ritmo perto de 10 / latência. A mediana é a referência.
ritmo="$(sed -n 's/^Resultado:.*(\([0-9]*\),\([0-9]\) respostas\/s.*/\1.\2/p' "$TMP/vus.txt")"
p50="$(awk '$1 == "sucessos" { gsub(/\./, "", $2); print $2 }' "$TMP/vus.txt")"
simultaneos="$(awk -v r="$ritmo" -v l="$p50" 'BEGIN { printf "%.1f", r * l / 1000 }')"
echo "MEDIDO VUS=10: $ritmo respostas/s, p50 $p50 ms, ritmo x latência = $simultaneos"
confere "ritmo coerente com 10 simultâneos (7 a 12)" entre "$simultaneos" 7 12

echo
echo "7b. Rampa: de 2 a 10 req/s em 10s"
carga "$TMP/rampa.txt" "$K_PESQUISA" -e MODELO=pesquisa-forte -e TAXA=2 -e TAXA_FINAL=10 -e DURACAO=10s
rc=$?
mostrar "$TMP/rampa.txt"
confere "terminou com código 0" test "$rc" -eq 0
confere "o título diz 2 a 10 req/s" contem "$TMP/rampa.txt" "2 a 10 req/s em 10s"
confere "enviou perto de 60 (média de 6 req/s)" entre "$(enviadas "$TMP/rampa.txt")" 55 62
confere "nada deixou de ser enviado" contem "$TMP/rampa.txt" "0 nao enviadas"

echo
echo "7c. Rampa com rpm_limit: onde começa o erro"
sleep 61
carga "$TMP/rampa429.txt" "$K_LIMITADA" -e TAXA=2 -e TAXA_FINAL=10 -e DURACAO=15s
mostrar "$TMP/rampa429.txt"
confere "houve 429" test "$(linha "$TMP/rampa429.txt" 429)" -gt 0
confere "mostra a taxa do primeiro erro" contem "$TMP/rampa429.txt" "Primeiro pedido com erro saiu aos"

echo
echo "7d. VUS junto com TAXA"
carga "$TMP/conflito.txt" "$K_PESQUISA" -e VUS=5 -e TAXA=5
rc=$?
mostrar "$TMP/conflito.txt"
confere "aborta e explica" contem "$TMP/conflito.txt" "nao os dois"
confere "código diferente de 0" test "$rc" -ne 0

# --- Streaming ---------------------------------------------------------------
echo
echo "7e. Streaming (STREAM=1), 2 req/s por 5s"
carga "$TMP/stream.txt" "$K_PESQUISA" -e MODELO=pesquisa-forte -e STREAM=1 -e TAXA=2 -e DURACAO=5s
rc=$?
mostrar "$TMP/stream.txt"
n="$(enviadas "$TMP/stream.txt")"
confere "terminou com código 0" test "$rc" -eq 0
confere "o título diz streaming" contem "$TMP/stream.txt" "streaming, chave"
confere "todos com sucesso" test "$(linha "$TMP/stream.txt" sucesso)" = "$n"
# O simulado pausa entre os pedaços: a resposta inteira demora mais que a latência dele.
confere "a latência inclui o stream inteiro (a partir de 300 ms)" entre "$(p95 "$TMP/stream.txt")" 300 3000
confere "o gateway recebeu pedidos em streaming" sh -c \
  "curl -s -m 15 -H '@$TMP/auth' '$BASE/metrics/' | grep -q '^litellm_llm_api_time_to_first_token_metric_count'"
carga "$TMP/stream_ruim.txt" "$K_PESQUISA" -e STREAM=sim
rc=$?
confere "STREAM inválido aborta" test "$rc" -ne 0

# --- 8. Forma da saída ------------------------------------------------------
echo
echo "8. Forma de toda a saída das cargas"
larga="$(awk '{ if (length($0) > m) m = length($0) } END { print m + 0 }' "$TUDO")"
echo "MEDIDO linha mais larga: $larga colunas"
confere "nenhuma linha passa de 80 colunas" test "$larga" -le 80
confere "só ASCII, sem ANSI" python3 -I -c '
import sys
d = open(sys.argv[1], "rb").read()
sys.exit(any(b != 10 and not 32 <= b <= 126 for b in d))' "$TUDO"
for k in "$K_PESQUISA" "$K_LIMITADA" "$K_FALHA" "$MASTER"; do
  printf '%s\n' "$k"
done >"$TMP/chaves"
confere "nenhuma chave inteira na saída" nao grep -qF -f "$TMP/chaves" "$TUDO"

echo
echo "--"
echo "falhas: $FALHAS, pendências: $PENDENCIAS"
[ "$FALHAS" -eq 0 ]
