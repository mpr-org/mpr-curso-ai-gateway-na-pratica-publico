#!/usr/bin/env bash
# Testa o Presidio com o reconhecedor de CPF, de ponta a ponta: bash testar-presidio.sh
#
# Sobe, num projeto Compose descartável, o LiteLLM (guardrail presidio, pre_call),
# o Postgres, o provedor simulado e o Presidio (analisador em português com BR_CPF
# + anonimizador). Confere:
#   1. o analisador sozinho: CPF válido (com e sem pontuação), dígito errado,
#      repetidos e os formatos que escapam;
#   2. ponta a ponta: nome, CPF e e-mail fictícios chegam MASCARADOS ao simulado.
# Os CPFs são gerados na hora (gerar_cpf.py) e nunca gravados em arquivo.
# Não toca no .env: usa segredos descartáveis e não publica a porta 4000.
# Precisa de: docker (Compose 2.27+), curl, python3, openssl. O primeiro build
# baixa o modelo spaCy em português.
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
PROJETO="presidiotest$$"
SOBE=0
limpar() {
  if [ "$SOBE" = 1 ]; then
    docker compose -p "$PROJETO" -f "$TMP/compose.yaml" down -v --remove-orphans >/dev/null 2>&1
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

# --- Ambiente descartável -------------------------------------------------
MASTER="sk-$(openssl rand -hex 16)"
{
  printf 'LITELLM_MASTER_KEY=%s\n' "$MASTER"
  printf 'LITELLM_SALT_KEY=%s\n' "$(openssl rand -hex 16)"
  printf 'POSTGRES_PASSWORD=%s\n' "$(openssl rand -hex 12)"
  printf 'SIMULADO_REGISTRAR_TEXTO=1\n'
  printf 'SIMULADO_LATENCIA_MS=0\n'
} >"$TMP/.env"

cat >"$TMP/config.yaml" <<'EOF'
model_list:
  - model_name: atendimento-rapido
    litellm_params:
      model: openai/simulado
      api_base: http://simulado:8000/v1
      api_key: sem-chave
guardrails:
  - guardrail_name: presidio-pii
    litellm_params:
      guardrail: presidio
      mode: pre_call
      default_on: true
      presidio_language: pt
      pii_entities_config:
        PERSON: MASK
        EMAIL_ADDRESS: MASK
        BR_CPF: MASK
EOF

cat >"$TMP/override.yaml" <<'EOF'
services:
  litellm:
    command: ["--config", "/app/config.yaml", "--port", "4000"]
    volumes:
      - ./config.yaml:/app/config.yaml:ro,z
    environment:
      PRESIDIO_ANALYZER_API_BASE: http://presidio-analyzer:3000
      PRESIDIO_ANONYMIZER_API_BASE: http://presidio-anonymizer:3000
    ports: !override
      - "127.0.0.1::4000"
    depends_on:
      presidio-analyzer:
        condition: service_healthy
      presidio-anonymizer:
        condition: service_healthy
      simulado:
        condition: service_healthy
EOF

cat >"$TMP/compose.yaml" <<EOF
name: $PROJETO
include:
  - path:
      - $COMPOSE_DIR/postgres.yaml
      - $COMPOSE_DIR/litellm.yaml
      - $TMP/override.yaml
    project_directory: $TMP
    env_file: $TMP/.env
  - path: $COMPOSE_DIR/simulado.yaml
    env_file: $TMP/.env
  - path: $COMPOSE_DIR/presidio.yaml
EOF

C() { docker compose -p "$PROJETO" -f "$TMP/compose.yaml" "$@"; }

echo "# Subindo (o primeiro build baixa o modelo spaCy; o LiteLLM demora)"
SOBE=1
if ! C up -d --build --wait --wait-timeout 420 >"$TMP/up.log" 2>&1; then
  echo "FAIL  o laboratório não subiu"
  tail -25 "$TMP/up.log"
  C logs --tail 15 2>&1 | tail -40
  exit 1
fi
echo "PASS  laboratório de pé"

# --- 1. Analisador sozinho ------------------------------------------------
analisar() { # texto -> entidades achadas, separadas por espaço
  C exec -T presidio-analyzer python -c '
import sys, json, urllib.request as u
req = u.Request("http://127.0.0.1:3000/analyze",
                json.dumps({"text": sys.argv[1], "language": "pt"}).encode(),
                {"Content-Type": "application/json"})
r = u.build_opener(u.ProxyHandler({})).open(req)
print(" ".join(sorted({x["entity_type"] for x in json.load(r)})))' "$1" 2>/dev/null
}

CPF_P="$(python3 -I "$AQUI/gerar_cpf.py")"
CPF_S="$(python3 -I "$AQUI/gerar_cpf.py" 1 --sem-pontuacao)"
CPF_ERRADO="$(python3 -I -c 'import sys; sys.path.insert(0, sys.argv[1]); import cpf; print(cpf.invalidar(cpf.gerar()))' "$AQUI")"
CPF_ESPACOS="$(printf '%s' "$CPF_P" | tr '.-' '  ')"
CPF_MISTO="$(printf '%s' "$CPF_P" | tr '-' ' ')"

echo "# 1. Analisador (BR_CPF)"
confere "BR_CPF está nas entidades suportadas (pt)" \
  contem "$(C exec -T presidio-analyzer python -c 'import urllib.request as u;print(u.build_opener(u.ProxyHandler({})).open("http://127.0.0.1:3000/supportedentities?language=pt").read().decode())' 2>/dev/null)" BR_CPF
confere "CPF válido com pontuação" contem "$(analisar "O CPF do cliente é $CPF_P.")" BR_CPF
confere "CPF válido só com dígitos" contem "$(analisar "CPF $CPF_S do cliente")" BR_CPF
confere "dígito verificador errado não é CPF" nao contem "$(analisar "O CPF é $CPF_ERRADO.")" BR_CPF
confere "dígitos repetidos não são CPF" nao contem "$(analisar "documento 11111111111 e 222.222.222-22")" BR_CPF

echo "# Formatos que escapam (limite para a aula 5.2)"
confere "escapa: separado por espaços" nao contem "$(analisar "O CPF é $CPF_ESPACOS.")" BR_CPF
confere "escapa: pontuação mista" nao contem "$(analisar "O CPF é $CPF_MISTO.")" BR_CPF
confere "escapa: por extenso" nao contem "$(analisar "O CPF é um dois três quatro cinco seis sete oito nove zero nove.")" BR_CPF

# --- 2. Ponta a ponta -----------------------------------------------------
PORTA="$(C port litellm 4000 2>/dev/null | head -1 | sed 's/.*://')"
URL="http://127.0.0.1:$PORTA"
enviar() { # texto -> status HTTP
  corpo="$(python3 -I -c 'import json,sys; print(json.dumps({"model":"atendimento-rapido","messages":[{"role":"user","content":sys.argv[1]}]}))' "$1")"
  curl -s -o "$TMP/resposta.json" -w '%{http_code}' --max-time 60 \
    -H "Authorization: Bearer $MASTER" -H 'Content-Type: application/json' \
    -d "$corpo" "$URL/v1/chat/completions"
}

echo "# 2. Ponta a ponta: o que o provedor simulado recebeu"
TEXTO="Meu nome é Maria Souza, meu CPF é $CPF_P e meu e-mail é maria.souza@example.com."
STATUS="$(enviar "$TEXTO")"
confere "chamada pelo gateway responde 200" test "$STATUS" = 200
[ "$STATUS" = 200 ] || { echo "      status $STATUS: $(head -c 400 "$TMP/resposta.json")"; C logs litellm 2>&1 | grep -i 'error\|presidio\|exception' | tail -8; }
sleep 1
RECEBIDO="$(C logs simulado 2>&1 | grep 'recebeu' | tail -1)"
echo "      provedor recebeu: ${RECEBIDO#*recebeu: }"
confere "CPF chegou mascarado (<BR_CPF>)" contem "$RECEBIDO" "<BR_CPF>"
confere "e-mail chegou mascarado (<EMAIL_ADDRESS>)" contem "$RECEBIDO" "<EMAIL_ADDRESS>"
confere "nome chegou mascarado (<PERSON>)" contem "$RECEBIDO" "<PERSON>"
confere "o CPF original não chegou ao provedor" nao contem "$RECEBIDO" "$CPF_P"
confere "o e-mail original não chegou ao provedor" nao contem "$RECEBIDO" "maria.souza@example.com"
confere "o nome original não chegou ao provedor" nao contem "$RECEBIDO" "Maria Souza"

STATUS="$(enviar "Meu CPF só com dígitos é $CPF_S, ok?")"
sleep 1
RECEBIDO="$(C logs simulado 2>&1 | grep 'recebeu' | tail -1)"
confere "CPF só com dígitos também chega mascarado" contem "$RECEBIDO" "<BR_CPF>"
confere "o CPF só com dígitos não chegou ao provedor" nao contem "$RECEBIDO" "$CPF_S"

STATUS="$(enviar "Cliente com CPF $CPF_ESPACOS pediu segunda via.")"
[ "$STATUS" = 200 ] || echo "      status $STATUS: $(head -c 300 "$TMP/resposta.json")"
sleep 1
RECEBIDO="$(C logs simulado 2>&1 | grep 'recebeu' | tail -1)"
echo "      escape (espaços), provedor recebeu: ${RECEBIDO#*recebeu: }"
confere "escape comprovado: CPF com espaços chega em claro ao provedor" contem "$RECEBIDO" "$CPF_ESPACOS"

echo
if [ "$FALHAS" -eq 0 ]; then echo "tudo certo"; else echo "$FALHAS falha(s)"; exit 1; fi
