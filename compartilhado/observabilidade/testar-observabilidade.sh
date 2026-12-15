#!/usr/bin/env bash
# Testa a observabilidade de ponta a ponta: bash testar-observabilidade.sh [--manter]
#
# Sobe, num projeto Compose descartável, o LiteLLM, o Postgres, os provedores
# simulados (mais um que sempre responde 500, só deste teste), o Prometheus, o
# Grafana, o Collector e o Jaeger. Cria times e chaves fictícios, gera carga e
# confere:
#   1. a chave de leitura: o que ela abre, o que ela não abre, nada em log;
#   2. alvo do Prometheus, fontes de dados, plugin Infinity e regra de coleta quieta;
#   3. carga em streaming, fallback, cooldown e 429; métricas do gateway e do k6;
#   4. todos os painéis com dados (conferir_paineis.py);
#   5. trace do fallback no Jaeger e pelo Grafana, sem texto de prompt/resposta;
#   6. orçamento acima de 80% e o alerta disparado;
#   7. um segundo `up` reaproveita a chave.
# Sem opção: portas aleatórias e `down -v` no fim.
# --manter: deixa tudo no ar em 127.0.0.1:3000 (Grafana), :9090 (Prometheus) e
#   :16686 (Jaeger), com uma carga de aquecimento no fim.
# Variáveis: OBS_DURACAO (duração de cada carga, padrão 60s), OBS_DIR (pasta de
# trabalho, que precisa não existir ou estar vazia; sem --manter ela é apagada)
# e COMPOSE_BIN (outro binário do Compose, para testar a versão mínima).
# Não toca no .env. Nunca imprime senha nem chave.
# O primeiro `up` baixa da internet o plugin Infinity e o painel do k6.
# O que o teste não prova sai como PENDÊNCIA, sem contar como falha.
# Precisa de: docker (Compose 2.27+), curl, python3, openssl.
set -u
LC_ALL=C
export LC_ALL
unset CDPATH

MANTER=0
for arg in "$@"; do
  case "$arg" in
    --manter) MANTER=1 ;;
    -h | --help)
      sed -n '2,24p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    *)
      echo "opção desconhecida: $arg (use --manter ou --help)"
      exit 2
      ;;
  esac
done

AQUI="$(cd "$(dirname "$0")" && pwd)"
COMPOSE_DIR="$(cd "$AQUI/../compose" && pwd)"
SIMULADO_PY="$(cd "$AQUI/../simulado" && pwd)/servidor.py"
for f in docker curl python3 openssl; do
  command -v "$f" >/dev/null 2>&1 || { echo "falta a ferramenta '$f'"; exit 2; }
done
docker info >/dev/null 2>&1 || { echo "o Docker não está respondendo"; exit 2; }

DURACAO_CARGA="${OBS_DURACAO:-60s}"
case "$DURACAO_CARGA" in
  *[!0-9sm]* | [sm]*) echo "OBS_DURACAO precisa ser como 60s ou 2m"; exit 2 ;;
  *s | *m) ;;
  *) echo "OBS_DURACAO precisa ser como 60s ou 2m"; exit 2 ;;
esac

porta_ocupada() {
  python3 -I -c '
import socket, sys
s = socket.socket()
s.settimeout(1)
sys.exit(0 if s.connect_ex(("127.0.0.1", int(sys.argv[1]))) == 0 else 1)' "$1"
}
if [ "$MANTER" = 1 ]; then
  for porta in 3000 9090 16686; do
    if porta_ocupada "$porta"; then
      echo "a porta 127.0.0.1:$porta já está em uso; derrube quem a usa antes do --manter"
      exit 2
    fi
  done
fi

umask 077
if [ -n "${OBS_DIR:-}" ]; then
  # Nunca escreve por cima de nada: apontar para a raiz do repositório apagaria o seu .env.
  if [ -e "$OBS_DIR" ] && { [ ! -d "$OBS_DIR" ] || [ -n "$(ls -A "$OBS_DIR")" ]; }; then
    echo "OBS_DIR precisa não existir ou ser uma pasta vazia"
    exit 2
  fi
  mkdir -p "$OBS_DIR" || exit 2
  TMP="$(cd "$OBS_DIR" && pwd)"
else
  TMP="$(mktemp -d)" || exit 2
fi

PROJETO="obstest$$"
SOBE=0
PIDS=""
dc() {
  if [ -n "${COMPOSE_BIN:-}" ]; then
    "$COMPOSE_BIN" --ansi never -p "$PROJETO" -f "$TMP/compose.yaml" --profile observabilidade "$@"
  else
    docker compose --ansi never -p "$PROJETO" -f "$TMP/compose.yaml" --profile observabilidade "$@"
  fi
}
comando_derrubar() {
  printf "  %s -p %s -f '%s/compose.yaml' --profile observabilidade --profile carga down -v --remove-orphans && rm -rf '%s'\n" \
    "${COMPOSE_BIN:-docker compose}" "$PROJETO" "$TMP" "$TMP"
}
apagar_credenciais() {
  rm -f "$TMP/auth" "$TMP/auth_ro" "$TMP/auth_at" "$TMP/grafana.curl" "$TMP/segredos"
}
limpar() {
  # shellcheck disable=SC2086
  [ -n "$PIDS" ] && kill $PIDS >/dev/null 2>&1
  if [ "$MANTER" = 1 ] && [ "$SOBE" = 1 ]; then
    apagar_credenciais
    echo
    echo "O ambiente continua no ar. Para derrubar tudo:"
    comando_derrubar
    return
  fi
  if [ "$SOBE" = 1 ]; then
    dc --profile carga down -v --remove-orphans >/dev/null 2>&1
  fi
  rm -rf "$TMP"
}
trap limpar EXIT
trap 'exit 130' INT TERM

FALHAS=0
PENDENCIAS=0
passou() { echo "PASS  $1"; }
falhou() { echo "FAIL  $1"; FALHAS=$((FALHAS + 1)); }
confere() { # descrição, comando...
  d="$1"
  shift
  if "$@" >/dev/null 2>&1; then passou "$d"; else falhou "$d"; fi
}
pendencia() { echo "PEND  $1"; PENDENCIAS=$((PENDENCIAS + 1)); }
contem() { grep -qF -- "$2" "$1"; }
nao() { ! "$@"; }
entre() { awk -v v="$1" -v a="$2" -v b="$3" 'BEGIN { exit !(v != "" && v + 0 >= a && v + 0 <= b) }'; }
# Tira qualquer segredo conhecido antes de mostrar um texto.
tarjar() {
  python3 -I -c '
import re, sys
try:
    segredos = [s for s in open(sys.argv[1], encoding="utf-8").read().split() if s]
except OSError:
    segredos = []
for linha in sys.stdin.buffer:
    texto = linha.decode("utf-8", "replace")
    for s in segredos:
        texto = texto.replace(s, "[segredo]")
    texto = re.sub(r"sk-[A-Za-z0-9_-]{8,}", "sk-[segredo]", texto)
    sys.stdout.buffer.write(texto.encode("utf-8"))' "$TMP/segredos"
}
mostrar() { tarjar <"$1" | sed 's/^/      /'; }
esperar() { # segundos de limite, comando...
  limite=$(($(date +%s) + $1))
  shift
  while :; do
    "$@" >/dev/null 2>&1 && return 0
    [ "$(date +%s)" -ge "$limite" ] && return 1
    sleep 3
  done
}

# --- Ambiente descartável -------------------------------------------------
MASTER="sk-$(openssl rand -hex 16)"
SALT="$(openssl rand -hex 16)"
SENHA_BANCO="$(openssl rand -hex 12)"
SENHA_GRAFANA="$(openssl rand -hex 24)"
{
  printf 'LITELLM_MASTER_KEY=%s\n' "$MASTER"
  printf 'LITELLM_SALT_KEY=%s\n' "$SALT"
  printf 'POSTGRES_PASSWORD=%s\n' "$SENHA_BANCO"
  printf 'GRAFANA_ADMIN_PASSWORD=%s\n' "$SENHA_GRAFANA"
  printf 'SIMULADO_LATENCIA_MS=200\n'
  printf 'SIMULADO_B_LATENCIA_MS=200\n'
} >"$TMP/.env"
printf '%s\n' "$MASTER" "$SALT" "$SENHA_BANCO" "$SENHA_GRAFANA" >"$TMP/segredos"
printf 'Authorization: Bearer %s\n' "$MASTER" >"$TMP/auth"
printf 'user = "admin:%s"\n' "$SENHA_GRAFANA" >"$TMP/grafana.curl"
# Variáveis do seu shell não podem passar por cima do .env descartável.
for var in $(sed -nE 's/^#? *([A-Z_][A-Z0-9_]*)=.*/\1/p' "$AQUI/../../.env.example"); do
  unset "$var"
done
unset CHAVE MODELO TAXA TAXA_FINAL VUS DURACAO TIMEOUT URL MAX_TOKENS STREAM TESTID K6_OUT
unset COMPOSE_PROFILES

# atendimento-instavel só tem o provedor que sempre falha: o fallback é certo.
# Os grupos referencia-* existem só para a tabela de preços; ninguém os chama.
cat >"$TMP/config.yaml" <<'EOF'
model_list:
  - model_name: atendimento-rapido
    litellm_params: { model: openai/simulado, api_base: "http://simulado:8000/v1", api_key: sem-chave }
    model_info: { input_cost_per_token: 0.00001, output_cost_per_token: 0.00003 }
  - model_name: atendimento-instavel
    litellm_params: { model: openai/simulado, api_base: "http://simulado-falho:8000/v1", api_key: sem-chave }
    model_info: { input_cost_per_token: 0.00001, output_cost_per_token: 0.00003 }
  - model_name: atendimento-reserva
    litellm_params: { model: openai/simulado, api_base: "http://simulado-b:8000/v1", api_key: sem-chave }
    model_info: { input_cost_per_token: 0.00001, output_cost_per_token: 0.00003 }
  - model_name: pesquisa-forte
    litellm_params: { model: openai/simulado, api_base: "http://simulado:8000/v1", api_key: sem-chave }
    model_info: { input_cost_per_token: 0.00002, output_cost_per_token: 0.00006 }
  - model_name: pesquisa-forte
    litellm_params: { model: openai/simulado, api_base: "http://simulado-b:8000/v1", api_key: sem-chave }
    model_info: { input_cost_per_token: 0.00002, output_cost_per_token: 0.00006 }
  # Um destino bom e um que sempre falha: é o que faz aparecer o cooldown.
  - model_name: pesquisa-instavel
    litellm_params: { model: openai/simulado, api_base: "http://simulado-b:8000/v1", api_key: sem-chave }
    model_info: { input_cost_per_token: 0.00002, output_cost_per_token: 0.00006 }
  - model_name: pesquisa-instavel
    litellm_params: { model: openai/simulado, api_base: "http://simulado-falho:8000/v1", api_key: sem-chave }
    model_info: { input_cost_per_token: 0.00002, output_cost_per_token: 0.00006 }
  - model_name: referencia-openai
    litellm_params: { model: openai/gpt-6-luna, api_key: sem-chave }
  - model_name: referencia-anthropic
    litellm_params: { model: anthropic/claude-haiku-5-5, api_key: sem-chave }
  - model_name: referencia-deepseek
    litellm_params: { model: deepseek/deepseek-flash, api_key: sem-chave }
router_settings:
  num_retries: 0
  timeout: 10
  cooldown_time: 5
  fallbacks:
    - { "atendimento-rapido": ["atendimento-reserva"] }
    - { "atendimento-instavel": ["atendimento-reserva"] }
litellm_settings:
  callbacks: ["prometheus", "otel"]
  prometheus_initialize_budget_metrics: true
  prometheus_exclude_labels: ["client_ip", "user_agent", "user_email"]
  turn_off_message_logging: true
EOF
chmod 644 "$TMP/config.yaml"

IMAGEM_SIMULADO="$(sed -n 's/^ *image: *//p' "$COMPOSE_DIR/simulado.yaml" | head -1)"
cat >"$TMP/override.yaml" <<EOF
services:
  litellm:
    command: ["--config", "/app/config.yaml", "--port", "4000"]
    environment:
      OTEL_EXPORTER: otlp_http
      OTEL_ENDPOINT: http://otel-collector:4318
      OTEL_SERVICE_NAME: litellm
      OTEL_INSTRUMENTATION_GENAI_CAPTURE_MESSAGE_CONTENT: NO_CONTENT
      LITELLM_LOCAL_MODEL_COST_MAP: "True"
    volumes:
      - ./config.yaml:/app/config.yaml:ro,z
    ports: !override
      - "127.0.0.1::4000"
    depends_on:
      simulado:
        condition: service_healthy
      simulado-b:
        condition: service_healthy
      simulado-falho:
        condition: service_healthy

  # Só deste teste: responde 500 a tudo, sem precisar recriar contêiner no meio.
  simulado-falho:
    image: $IMAGEM_SIMULADO
    command: ["python", "-u", "/app/servidor.py"]
    user: "65534:65534"
    read_only: true
    volumes:
      - "$SIMULADO_PY:/app/servidor.py:ro,z"
    environment:
      SIMULADO_NOME: simulado-falho
      SIMULADO_TAXA_500: "1"
    healthcheck:
      test: ["CMD", "python", "-c", "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8000/health', timeout=3)"]
      interval: 5s
      timeout: 5s
      retries: 5
EOF

PORTAS=""
if [ "$MANTER" = 0 ]; then
  cat >"$TMP/portas.yaml" <<'EOF'
services:
  prometheus:
    ports: !override
      - "127.0.0.1::9090"
  grafana:
    ports: !override
      - "127.0.0.1::3000"
  jaeger:
    ports: !override
      - "127.0.0.1::16686"
EOF
  PORTAS="      - \"$TMP/portas.yaml\""
fi

cat >"$TMP/compose.yaml" <<EOF
include:
  - path:
      - "$COMPOSE_DIR/postgres.yaml"
      - "$COMPOSE_DIR/litellm.yaml"
      - "$TMP/override.yaml"
    project_directory: "$TMP"
    env_file: "$TMP/.env"
  - path: "$COMPOSE_DIR/simulado.yaml"
    env_file: "$TMP/.env"
  - path: "$COMPOSE_DIR/simulado-b.yaml"
    env_file: "$TMP/.env"
  - path:
      - "$COMPOSE_DIR/chave-observabilidade.yaml"
      - "$COMPOSE_DIR/prometheus.yaml"
      - "$COMPOSE_DIR/grafana.yaml"
      - "$COMPOSE_DIR/otel.yaml"
$PORTAS
    env_file: "$TMP/.env"
  - path: "$COMPOSE_DIR/carga.yaml"
    env_file: "$TMP/.env"
EOF

echo "Compose: $(dc version --short 2>/dev/null)"
echo "Subindo a pilha (o primeiro up baixa imagens, o plugin e o painel do k6)..."
INICIO="$(date +%s)"
SOBE=1
if ! dc up -d --wait --wait-timeout 420 >"$TMP/up.log" 2>&1; then
  tail -20 "$TMP/up.log" | tarjar | cut -c1-160
  dc ps -a 2>&1 | cut -c1-160
  dc logs --no-color --tail 15 litellm chave-observabilidade grafana 2>&1 | tarjar | cut -c1-160
  echo "a pilha não subiu"
  exit 1
fi
echo "MEDIDO up com --wait: $(($(date +%s) - INICIO)) s"
BASE="http://$(dc port litellm 4000)"
GRAFANA="http://$(dc port grafana 3000)"
PROM="http://$(dc port prometheus 9090)"
JAEGER="http://$(dc port jaeger 16686)"
if [ "$MANTER" = 1 ]; then
  echo "INFO  para derrubar tudo, a qualquer momento:"
  comando_derrubar
fi

# As chaves vão por arquivo de cabeçalho, para não aparecer na lista de processos.
status() { # opções do curl..., URL
  curl -s -m 30 -o /dev/null -w '%{http_code}' "$@"
}
api() { # caminho, corpo JSON
  curl -sS -m 30 -H "@$TMP/auth" -H 'Content-Type: application/json' -d "$2" "$BASE$1"
}
graf() { # caminho, opções extras do curl
  caminho="$1"
  shift
  curl -s -m 60 -K "$TMP/grafana.curl" "$@" "$GRAFANA$caminho"
}
campo() { python3 -I -c 'import json,sys; print(json.load(sys.stdin)[sys.argv[1]])' "$1" 2>/dev/null; }
# Primeiro valor de uma consulta instantânea no Prometheus; vazio se não houver.
prom() { # expressão
  curl -s -m 30 -G "$PROM/api/v1/query" --data-urlencode "query=$1" | python3 -I -c '
import json, sys
r = json.load(sys.stdin)["data"]["result"]
if r and r[0]["value"][1] not in ("NaN", "+Inf", "-Inf"):
    print(r[0]["value"][1])' 2>/dev/null
}
prom_maior_que_zero() { entre "$(prom "$1")" 0.000000001 1000000000000; }

# --- 1. Chave de leitura ----------------------------------------------------
echo
echo "1. A chave de leitura da observabilidade"
{
  printf 'Authorization: Bearer '
  dc exec -T grafana cat /chave/litellm
  printf '\n'
} >"$TMP/auth_ro"
confere "o Grafana lê a chave no volume" grep -q '^Authorization: Bearer sk-' "$TMP/auth_ro"
# Só linha com chave: um padrão vazio no grep -f casaria com tudo.
sed -n 's/^Authorization: Bearer \(..*\)$/\1/p' "$TMP/auth_ro" >>"$TMP/segredos"
confere "/metrics/ sem chave: 401" test "$(status "$BASE/metrics/")" = 401
confere "/metrics/ com a chave de leitura: 200" test "$(status -H "@$TMP/auth_ro" "$BASE/metrics/")" = 200
confere "/model/info com a chave de leitura: 200" test "$(status -H "@$TMP/auth_ro" "$BASE/model/info")" = 200
confere "chat com a chave de leitura: 403" test "$(status -H "@$TMP/auth_ro" -H 'Content-Type: application/json' \
  -d '{"model":"pesquisa-forte","messages":[{"role":"user","content":"oi"}]}' "$BASE/v1/chat/completions")" = 403
confere "/key/list com a chave de leitura: 403" test "$(status -H "@$TMP/auth_ro" "$BASE/key/list")" = 403
dc logs --no-color --no-log-prefix chave-observabilidade >"$TMP/chave.log" 2>&1
mostrar "$TMP/chave.log"
confere "o one-shot diz que criou a chave" contem "$TMP/chave.log" "chave de leitura criada"
confere "o log do one-shot não tem chave" nao grep -qE 'sk-[A-Za-z0-9_-]{6,}' "$TMP/chave.log"

curl -s -m 30 -H "@$TMP/auth_ro" "$BASE/model/info" >"$TMP/modelinfo.json"
confere "os três modelos de referência têm preço de tabela" python3 -I -c '
import json, sys
dados = json.load(open(sys.argv[1], encoding="utf-8"))["data"]
precos = {d["model_name"]: d["model_info"] for d in dados if d["model_name"].startswith("referencia-")}
for nome in sorted(precos):
    print(nome, precos[nome].get("input_cost_per_token"), precos[nome].get("output_cost_per_token"))
ok = len(precos) == 3 and all(p.get("input_cost_per_token") and p.get("output_cost_per_token") for p in precos.values())
sys.exit(not ok or any("api_key" in d["litellm_params"] for d in dados))' "$TMP/modelinfo.json"

# --- 2. Prometheus e Grafana --------------------------------------------------
echo
echo "2. Alvo do Prometheus, fontes de dados e plugin"
alvo_up() {
  curl -s -m 15 "$PROM/api/v1/targets" | python3 -I -c '
import json, sys
a = [t for t in json.load(sys.stdin)["data"]["activeTargets"] if t["labels"]["job"] == "litellm"]
sys.exit(not (a and all(t["health"] == "up" for t in a)))'
}
confere "o alvo litellm do Prometheus está up" esperar 40 alvo_up
# Confere uma regra do Grafana pelo uid: estado e, se pedido, os times alertando.
regra() { # uid, estado esperado, [times esperados, separados por vírgula]
  graf /api/prometheus/grafana/api/v1/rules >"$TMP/regras.json"
  python3 -I -c '
import json, sys
uid, estado = sys.argv[2], sys.argv[3]
regras = [r for g in json.load(open(sys.argv[1], encoding="utf-8"))["data"]["groups"]
          for r in g["rules"] if r.get("uid") == uid]
if len(regras) != 1 or regras[0]["state"] != estado:
    sys.exit(1)
if len(sys.argv) > 4:
    times = [a["labels"].get("team_alias") for a in regras[0].get("alerts", [])
             if a["state"].startswith(("Alerting", "firing"))]
    sys.exit(0 if sorted(times) == sys.argv[4].split(",") else 1)' "$TMP/regras.json" "$@"
}
coleta_quieta() { regra coleta-do-gateway-caida inactive; }
fonte_ok() { # uid
  graf "/api/datasources/uid/$1/health" >"$TMP/saude-$1.json"
  [ "$(campo status <"$TMP/saude-$1.json")" = OK ]
}
for uid in prometheus jaeger litellm-info; do
  confere "fonte de dados $uid saudável" esperar 30 fonte_ok "$uid"
done
confere "a regra de coleta do gateway está inactive" esperar 120 coleta_quieta
versao="$(graf /api/plugins/yesoreyeram-infinity-datasource/settings |
  python3 -I -c 'import json,sys; print(json.load(sys.stdin)["info"]["version"])' 2>/dev/null)"
confere "plugin Infinity na versão 4.1.8 (veio ${versao:-nada})" test "$versao" = 4.1.8
dc logs --no-color --no-log-prefix plugin-infinity >"$TMP/plugin.log" 2>&1
mostrar "$TMP/plugin.log"
confere "o plugin foi conferido pelo SHA-256 fixo" contem "$TMP/plugin.log" "conferido pelo SHA-256"
dc logs --no-color --no-log-prefix painel-k6 >"$TMP/painel.log" 2>&1
mostrar "$TMP/painel.log"
OPCIONAL=""
if contem "$TMP/painel.log" "sem o painel do k6"; then
  pendencia "painel do k6: não foi baixado (sem internet?)"
  OPCIONAL="ccbb2351-2ae2-462f-ae0e-f2c893ad1028"
fi

# --- Times e chaves -----------------------------------------------------------
echo
echo "Times fictícios e chaves virtuais"
T_ATEND="$(api /team/new '{"team_alias":"atendimento","max_budget":5}' | campo team_id)"
T_PESQ="$(api /team/new '{"team_alias":"pesquisa","max_budget":50}' | campo team_id)"
chave() { # corpo JSON
  api /key/generate "$1" | campo key
}
K_ASSIST="$(chave "{\"team_id\":\"$T_ATEND\",\"key_alias\":\"atendimento-assistente\"}")"
K_LIMITADA="$(chave "{\"team_id\":\"$T_ATEND\",\"key_alias\":\"atendimento-limitada\",\"rpm_limit\":10}")"
K_PESQ="$(chave "{\"team_id\":\"$T_PESQ\",\"key_alias\":\"pesquisa-agente\"}")"
if [ -z "$T_ATEND" ] || [ -z "$T_PESQ" ] || [ -z "$K_ASSIST" ] || [ -z "$K_LIMITADA" ] || [ -z "$K_PESQ" ]; then
  falhou "criar times e chaves"
  exit 1
fi
passou "times atendimento e pesquisa e três chaves criados"
printf '%s\n' "$K_ASSIST" "$K_LIMITADA" "$K_PESQ" >>"$TMP/segredos"
printf 'Authorization: Bearer %s\n' "$K_ASSIST" >"$TMP/auth_at"

# --- 3. Carga -----------------------------------------------------------------
TUDO="$TMP/tudo.txt"
: >"$TUDO"
carga_bg() { # arquivo de saída, chave, opções -e...
  saida="$1"
  valor="$2"
  shift 2
  (
    CHAVE="$valor"
    export CHAVE
    dc run --rm -T -e CHAVE -e K6_OUT=experimental-prometheus-rw -e "DURACAO=$DURACAO_CARGA" "$@" carga >"$saida" 2>&1
  ) &
  PIDS="$PIDS $!"
}
rodada() { # prefixo dos arquivos; as cinco cargas ao mesmo tempo
  PIDS=""
  carga_bg "$TMP/$1-rapido.txt" "$K_ASSIST" -e MODELO=atendimento-rapido -e STREAM=1 -e TAXA=3
  carga_bg "$TMP/$1-instavel.txt" "$K_ASSIST" -e MODELO=atendimento-instavel -e STREAM=1 -e TAXA=2
  carga_bg "$TMP/$1-pesquisa.txt" "$K_PESQ" -e MODELO=pesquisa-forte -e STREAM=1 -e TAXA=3
  carga_bg "$TMP/$1-cooldown.txt" "$K_PESQ" -e MODELO=pesquisa-instavel -e STREAM=1 -e TAXA=2
  carga_bg "$TMP/$1-limitada.txt" "$K_LIMITADA" -e MODELO=atendimento-rapido -e TESTID=atendimento-limitada -e TAXA=2
  RC_CARGA=0
  for pid in $PIDS; do
    wait "$pid" || RC_CARGA=$((RC_CARGA + 1))
  done
  PIDS=""
}
enviadas() { awk '/^Resultado:/ { print $2 }' "$1" | tr -d .; }
linha() { awk -v n="$2" '$1 == n { v = $2 } END { gsub(/\./, "", v); print v + 0 }' "$1"; }
quase_tudo() { # arquivo: pelo menos 95% de sucesso
  total="$(enviadas "$1")"
  [ "${total:-0}" -gt 0 ] && [ $(($(linha "$1" sucesso) * 100)) -ge $((total * 95)) ]
}

echo
echo "Aquecimento do gateway recém-subido (40s a 1 req/s por grupo, fora da conta)"
# Sem isto, a primeira carga pega o gateway frio: com cerca de 12 req/s, medimos
# p50 de 9 s e, com a máquina ocupada, pedidos além do timeout de 30 s.
PIDS=""
carga_bg "$TMP/frio-rapido.txt" "$K_ASSIST" -e MODELO=atendimento-rapido -e STREAM=1 -e TAXA=1 -e DURACAO=40s
carga_bg "$TMP/frio-instavel.txt" "$K_ASSIST" -e MODELO=atendimento-instavel -e STREAM=1 -e TAXA=1 -e DURACAO=40s
carga_bg "$TMP/frio-pesquisa.txt" "$K_PESQ" -e MODELO=pesquisa-forte -e STREAM=1 -e TAXA=1 -e DURACAO=40s
for pid in $PIDS; do
  wait "$pid"
done
PIDS=""
cat "$TMP/frio-rapido.txt" "$TMP/frio-instavel.txt" "$TMP/frio-pesquisa.txt" >>"$TUDO"
awk '$1 == "sucessos" { print "MEDIDO aquecimento: p50 " $2 " ms, max " $5 " ms" }' "$TMP"/frio-*.txt

echo
echo "3. Carga em taxa constante por $DURACAO_CARGA (cinco rodadas ao mesmo tempo)"
rodada carga
for nome in rapido instavel pesquisa cooldown limitada; do
  echo "   -- $nome"
  grep -v -e Container -e deprecated "$TMP/carga-$nome.txt" >"$TMP/carga-$nome.limpo"
  mostrar "$TMP/carga-$nome.limpo"
  cat "$TMP/carga-$nome.txt" >>"$TUDO"
done
confere "as cinco cargas terminaram com código 0" test "$RC_CARGA" -eq 0
confere "atendimento-rapido: pelo menos 95% de sucesso" quase_tudo "$TMP/carga-rapido.txt"
confere "atendimento-instavel: o fallback salvou pelo menos 95%" quase_tudo "$TMP/carga-instavel.txt"
confere "pesquisa-forte: pelo menos 95% de sucesso" quase_tudo "$TMP/carga-pesquisa.txt"
confere "chave limitada: houve 429" test "$(linha "$TMP/carga-limitada.txt" 429)" -gt 0

echo
echo "   Métricas no Prometheus"
confere "fallback de atendimento-instavel para atendimento-reserva" esperar 30 prom_maior_que_zero \
  'sum(litellm_deployment_successful_fallbacks_total{requested_model="atendimento-instavel",fallback_model="atendimento-reserva"})'
confere "429 com api_key_alias da chave limitada" esperar 20 prom_maior_que_zero \
  'sum(litellm_proxy_failed_requests_metric_total{exception_status="429",route="/v1/chat/completions",api_key_alias="atendimento-limitada",team_alias="atendimento"})'
confere "cooldown do destino que sempre falha em pesquisa-instavel" esperar 20 prom_maior_que_zero \
  'sum(litellm_deployment_cooled_down_total{api_base="http://simulado-falho:8000/v1"})'
confere "TTFT medido nas cargas em streaming" esperar 20 prom_maior_que_zero \
  'sum(litellm_llm_api_time_to_first_token_metric_count)'
confere "sucessos separados por api_base" esperar 20 prom_maior_que_zero \
  'count(count by (api_base) (litellm_deployment_success_responses_total{api_base!=""})) > 1'
series() { # seletor: quantas séries existem
  curl -s -m 30 -G "$PROM/api/v1/series" --data-urlencode "match[]=$1" |
    python3 -I -c 'import json,sys; r=json.load(sys.stdin); assert r["status"]=="success"; print(len(r["data"]))' 2>/dev/null
}
# Pela lista de séries: depois da carga, a consulta instantânea pode já não vê-las.
tem_series() { [ "$(series "$1")" -gt 0 ]; }
for testid in atendimento-rapido atendimento-instavel pesquisa-forte pesquisa-instavel atendimento-limitada; do
  confere "métricas k6_* com testid=$testid" esperar 20 tem_series \
    "{__name__=~\"k6_.+\",testid=\"$testid\"}"
done
confere "há séries com team_alias (controle)" test "$(series '{team_alias="atendimento"}')" -gt 0
confere "nenhuma série com client_ip" test "$(series '{client_ip!=""}')" = 0
confere "nenhuma série com user_agent" test "$(series '{user_agent!=""}')" = 0
curl -s -m 30 -H "@$TMP/auth_ro" "$BASE/metrics/" >"$TMP/metricas.txt"
confere "o /metrics/ não tem os rótulos client_ip e user_agent" nao grep -qE '[{,](client_ip|user_agent)=' "$TMP/metricas.txt"
grep '^litellm_deployment_state{' "$TMP/metricas.txt" |
  sed -E 's/.*api_base="([^"]*)".*litellm_model_name="([^"]*)".*\} /\1 \2 /; s/.*litellm_model_name="([^"]*)".*\} /\1 /' |
  head -10 | sed 's/^/INFO  deployment_state: /' | cut -c1-120

# --- 4. Painéis ---------------------------------------------------------------
# Logo depois da carga, para as consultas instantâneas ainda terem tráfego.
echo
echo "4. Todos os painéis com dados"
sleep 10
if [ -n "$OPCIONAL" ]; then
  python3 -I "$AQUI/conferir_paineis.py" "$GRAFANA" --curl-config "$TMP/grafana.curl" \
    --janela 15m --opcional "$OPCIONAL" >"$TMP/paineis.txt" 2>&1
else
  python3 -I "$AQUI/conferir_paineis.py" "$GRAFANA" --curl-config "$TMP/grafana.curl" \
    --janela 15m >"$TMP/paineis.txt" 2>&1
fi
rc=$?
mostrar "$TMP/paineis.txt"
cat "$TMP/paineis.txt" >>"$TUDO"
confere "conferir_paineis.py sem falhas" test "$rc" -eq 0

# --- 5. Traces ------------------------------------------------------------------
echo
echo "5. O trace do fallback"
# A busca usa a API v3 do Jaeger, que responde em OTLP/JSON. Este auxiliar a
# reduz a traces com spans: id, pai, nome, início e duração (µs), tags e erro.
cat >"$TMP/otlp.py" <<'EOF'
import json, sys

def valor(v):
    for tipo, conteudo in v.items():
        return int(conteudo) if tipo == "intValue" else conteudo
    return ""

def traces(caminho):
    resposta = json.load(open(caminho, encoding="utf-8"))
    achados = {}
    for recurso in (resposta.get("result") or {}).get("resourceSpans") or []:
        for escopo in recurso.get("scopeSpans") or []:
            for s in escopo.get("spans") or []:
                inicio = int(s["startTimeUnixNano"])
                achados.setdefault(s["traceId"], []).append({
                    "spanID": s["spanId"],
                    "pai": s.get("parentSpanId") or "",
                    "nome": s["name"],
                    "inicio": inicio / 1000,
                    "duracao": (int(s["endTimeUnixNano"]) - inicio) / 1000,
                    "tags": {a["key"]: valor(a.get("value") or {}) for a in s.get("attributes") or []},
                    "erro": (s.get("status") or {}).get("code") in (2, "STATUS_CODE_ERROR"),
                })
    return [{"traceID": i, "spans": spans} for i, spans in achados.items()]

def fallback(entrada, saida):
    for t in traces(entrada):
        pedidos = [s for s in t["spans"] if s["nome"] == "litellm_request"]
        erro = [p for p in pedidos if p["erro"] and p["tags"].get("litellm.model_group") == "atendimento-instavel"]
        ok = [p for p in pedidos if not p["erro"] and p["tags"].get("litellm.model_group") == "atendimento-reserva"]
        if len(pedidos) == 2 and erro and ok:
            json.dump(t, open(saida, "w", encoding="utf-8"))
            print(t["traceID"])
            return 0
    return 1

def arvore(entrada):
    t = json.load(open(entrada, encoding="utf-8"))
    spans = {s["spanID"]: s for s in t["spans"]}
    inicio = min(s["inicio"] for s in spans.values())
    print("      %-40s %9s %9s  %-5s %s" % ("span", "inicio ms", "dur. ms", "erro", "grupo"))
    def mostra(s, nivel):
        erro = ("sim " + str(s["tags"].get("error.code", ""))) if s["erro"] else "-"
        nome = "  " * nivel + s["nome"]
        grupo = s["tags"].get("litellm.model_group") or s["tags"].get("metadata.model_group") or ""
        print("      %-40s %9.0f %9.0f  %-5s %s" % (nome[:40], (s["inicio"] - inicio) / 1000, s["duracao"] / 1000, erro, grupo))
        for f in sorted((f for f in spans.values() if f["pai"] == s["spanID"]), key=lambda f: f["inicio"]):
            mostra(f, nivel + 1)
    for raiz in sorted((s for s in spans.values() if s["pai"] not in spans), key=lambda s: s["inicio"]):
        mostra(raiz, 0)
    tem = any("fallback" in s["nome"].lower() for s in spans.values())
    print("INFO  %d spans; span com \"fallback\" no nome: %s" % (len(spans), "sim" if tem else "não"))
    return 0

if sys.argv[1] == "fallback":
    sys.exit(fallback(sys.argv[2], sys.argv[3]))
if sys.argv[1] == "arvore":
    sys.exit(arvore(sys.argv[2]))
print(len(traces(sys.argv[2])))
EOF
instante() { # horas a somar a agora: data RFC 3339 em UTC
  python3 -I -c 'import datetime as d, sys
print((d.datetime.now(d.timezone.utc) + d.timedelta(hours=int(sys.argv[1]))).strftime("%Y-%m-%dT%H:%M:%SZ"))' "$1"
}
buscar_traces() { # segundos de limite, arquivo de saída, profundidade, filtros...
  limite_s="$1"
  destino="$2"
  profundidade="$3"
  shift 3
  curl -s -m "$limite_s" -G "$JAEGER/api/v3/traces" \
    --data-urlencode query.serviceName=litellm \
    --data-urlencode "query.startTimeMin=$(instante -2)" \
    --data-urlencode "query.startTimeMax=$(instante 1)" \
    --data-urlencode "query.searchDepth=$profundidade" "$@" >"$destino"
}
TRACE=""
achar_trace() {
  buscar_traces 30 "$TMP/fallback.json" 100 \
    --data-urlencode query.operationName=litellm_request \
    --data-urlencode 'query.attributes={"litellm.model_group":"atendimento-instavel"}'
  python3 -I "$TMP/otlp.py" fallback "$TMP/fallback.json" "$TMP/trace.json" >"$TMP/traceid" 2>/dev/null
}
if esperar 45 achar_trace; then
  TRACE="$(cat "$TMP/traceid")"
  passou "trace com dois spans litellm_request: erro no primário, sucesso na reserva"
  python3 -I "$TMP/otlp.py" arvore "$TMP/trace.json"
else
  falhou "trace com dois spans litellm_request: erro no primário, sucesso na reserva"
fi

buscar_traces 120 "$TMP/traces.json" 5000
echo "MEDIDO traces varridos: $(python3 -I "$TMP/otlp.py" contar "$TMP/traces.json" 2>/dev/null)"
confere "a varredura inclui spans litellm_request (controle)" contem "$TMP/traces.json" "litellm_request"
confere "nenhum texto de prompt nos traces" nao contem "$TMP/traces.json" "Pedido ficticio"
confere "nenhum texto de resposta nos traces" nao contem "$TMP/traces.json" "Resposta fixa do provedor"
confere "nenhuma chave nem senha nos traces" nao grep -qF -f "$TMP/segredos" "$TMP/traces.json"

if [ -n "$TRACE" ]; then
  graf /api/ds/query -H 'Content-Type: application/json' \
    -d "{\"queries\":[{\"refId\":\"A\",\"datasource\":{\"uid\":\"jaeger\",\"type\":\"jaeger\"},\"query\":\"$TRACE\"}],\"from\":\"now-1h\",\"to\":\"now\"}" >"$TMP/dsjaeger.json"
  confere "o Grafana traz o mesmo trace pela fonte Jaeger" python3 -I -c '
import json, sys
r = json.load(open(sys.argv[1], encoding="utf-8"))["results"]["A"]
t = json.load(open(sys.argv[2], encoding="utf-8"))
quadro = r["frames"][0]
nomes = [c["name"] for c in quadro["schema"]["fields"]]
ids = quadro["data"]["values"][nomes.index("traceID")]
sys.exit(not (len(ids) == len(t["spans"]) and set(ids) == {t["traceID"]}))' "$TMP/dsjaeger.json" "$TMP/trace.json"
  # Se a consulta falhou, mostra o motivo que o Grafana devolveu.
  python3 -I -c '
import json, sys
erro = json.load(open(sys.argv[1], encoding="utf-8"))["results"]["A"].get("error")
if erro:
    print("INFO  erro da fonte Jaeger: " + str(erro)[:300])' "$TMP/dsjaeger.json" 2>/dev/null
fi

# --- 6. Orçamento e alerta ----------------------------------------------------
gasto_metrica() {
  curl -s -m 30 -H "@$TMP/auth_ro" "$BASE/metrics/" | awk '
    /^litellm_spend_metric_total\{/ && /team_alias="atendimento"/ { s += $NF }
    END { printf "%.10f", s }'
}
gasto_banco() {
  curl -s -m 30 -H "@$TMP/auth" "$BASE/team/info?team_id=$T_ATEND" |
    python3 -I -c 'import json,sys; print("%.10f" % json.load(sys.stdin)["team_info"]["spend"])' 2>/dev/null
}
gasto_gravado() {
  GASTO_M="$(gasto_metrica)"
  GASTO_B="$(gasto_banco)"
  awk -v m="$GASTO_M" -v b="$GASTO_B" 'BEGIN { exit !(m > 0 && b >= 0.99 * m) }'
}
orcamento_do_time() { # novo max_budget
  api /team/update "{\"team_id\":\"$T_ATEND\",\"max_budget\":$1}" >/dev/null 2>&1
}
USO='1 - (min(litellm_remaining_team_budget_metric{team_alias="atendimento"}) / max(litellm_team_max_budget_metric{team_alias="atendimento"}))'
acima_de_80() {
  # Um pedido a cada volta: o gauge só muda quando o gateway atende alguém.
  curl -s -m 30 -o /dev/null -H "@$TMP/auth_at" -H 'Content-Type: application/json' \
    -d '{"model":"atendimento-rapido","max_tokens":20,"messages":[{"role":"user","content":"Pedido ficticio da Acme: qual o prazo de troca?"}]}' \
    "$BASE/v1/chat/completions"
  sleep 5
  USO_AGORA="$(prom "$USO")"
  entre "$USO_AGORA" 0.8000001 1000
}
alerta_disparado() { regra orcamento-do-time-acima-de-80 firing atendimento; }
estourar_orcamento() {
  if esperar 180 gasto_gravado; then
    passou "o gasto do time atendimento foi gravado no banco"
  else
    pendencia "o gasto no banco não alcançou o da métrica em 180 s"
  fi
  echo "MEDIDO gasto do atendimento: métrica $GASTO_M, banco $GASTO_B"
  NOVO="$(awk -v b="$GASTO_B" 'BEGIN { if (b > 0) printf "%.10f", b / 0.9 }')"
  if [ -z "$NOVO" ]; then
    falhou "sem gasto no banco para calcular o orçamento"
    return
  fi
  orcamento_do_time "$NOVO"
  USO_AGORA=""
  confere "o gauge de orçamento passou de 80%" esperar 150 acima_de_80
  USO_AGORA="$(prom "$USO")"
  echo "MEDIDO orçamento do atendimento: max_budget $NOVO, uso ${USO_AGORA:-?}"
  confere "e ficou abaixo de 100%" entre "$USO_AGORA" 0.8 0.9999999
  confere "o alerta de orçamento está firing só para o atendimento" esperar 90 alerta_disparado
  confere "e a regra de coleta do gateway continua inactive" coleta_quieta
}

echo
echo "6. Orçamento acima de 80% e alerta"
estourar_orcamento

# --- 7. Segundo up --------------------------------------------------------------
echo
echo "7. Um segundo up reaproveita a chave"
if dc up -d --wait --wait-timeout 300 >"$TMP/up2.log" 2>&1; then
  passou "o segundo up terminou bem"
else
  falhou "o segundo up terminou bem"
  tail -15 "$TMP/up2.log" | tarjar | cut -c1-160
fi
reaproveitou() {
  dc logs --no-color --no-log-prefix chave-observabilidade 2>&1 | grep -q "chave de leitura reaproveitada"
}
confere "o one-shot diz que reaproveitou a chave" esperar 30 reaproveitou
{
  printf 'Authorization: Bearer '
  dc exec -T grafana cat /chave/litellm
  printf '\n'
} >"$TMP/auth_ro2"
confere "a chave no volume é a mesma" test "$(cat "$TMP/auth_ro")" = "$(cat "$TMP/auth_ro2")"
rm -f "$TMP/auth_ro2"

# --- Segredos em log ou saída ---------------------------------------------------
echo
echo "8. Nenhum segredo em log ou saída"
dc logs --no-color >"$TMP/logs.txt" 2>&1
confere "há logs para varrer (controle)" contem "$TMP/logs.txt" "chave de leitura"
for servico in litellm chave-observabilidade prometheus grafana otel-collector jaeger painel-k6 plugin-infinity; do
  dc logs --no-color --no-log-prefix "$servico" >"$TMP/log-$servico.txt" 2>&1
  confere "log do $servico sem chave nem senha" nao grep -qF -f "$TMP/segredos" "$TMP/log-$servico.txt"
done
confere "saída das cargas e dos painéis sem chave nem senha" nao grep -qF -f "$TMP/segredos" "$TUDO"

# --- Aquecimento para a inspeção ------------------------------------------------
if [ "$MANTER" = 1 ]; then
  echo
  echo "9. Aquecimento: mais uma rodada de $DURACAO_CARGA, para os painéis terem dados recentes"
  # Folga durante a carga; depois o orçamento volta para perto de 90%.
  orcamento_do_time 1000
  sleep 65 # o limite por minuto e o cache do time viram
  rodada aquecimento
  confere "as cinco cargas de aquecimento terminaram com código 0" test "$RC_CARGA" -eq 0
  confere "o aquecimento teve sucesso no atendimento" quase_tudo "$TMP/aquecimento-rapido.txt"
  estourar_orcamento
fi

echo
echo "--"
echo "falhas: $FALHAS, pendências: $PENDENCIAS, tempo: $(($(date +%s) - INICIO)) s"
if [ "$MANTER" = 1 ]; then
  echo
  echo "Grafana:    $GRAFANA  (usuário admin; pasta AI Gateway)"
  echo "Prometheus: $PROM"
  echo "Jaeger:     $JAEGER"
  [ -n "$TRACE" ] && echo "Trace do fallback: $JAEGER/trace/$TRACE"
  echo "Gateway:    $BASE"
  echo "Senha do Grafana: variável GRAFANA_ADMIN_PASSWORD do arquivo"
  echo "  $TMP/.env"
fi
[ "$FALHAS" -eq 0 ]
