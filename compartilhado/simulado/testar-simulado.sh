#!/bin/sh
# Testa o provedor simulado: sh testar-simulado.sh [--local]
#
# Padrão: sobe contêineres descartáveis com a mesma imagem (por digest) do
# compose/simulado.yaml e o mesmo servidor.py, publicados só em 127.0.0.1 numa
# porta aleatória (nunca a 4000), e remove tudo no fim.
#
# --local: não usa o Docker. Sobe o servidor.py com o python3 da máquina em
# uma porta alta própria (SIMULADO_PORTA) e roda os mesmos casos. Serve para
# rodar o cliente dentro de cada distribuição Linux.
#
# POSIX puro (macOS bash 3.2, dash, busybox ash). Exige: curl, awk, sed, head, mktemp e,
# conforme o modo, docker (padrão) ou python3 (--local). Não usa segredo.
set -u
LC_ALL=C
export LC_ALL
unset CDPATH

MODO=docker
case "${1:-}" in
  "") ;;
  --local) MODO=local ;;
  *) echo "uso: sh testar-simulado.sh [--local]"; exit 2 ;;
esac

AQUI="$(cd "$(dirname "$0")" && pwd)"
YAML="$AQUI/../compose/simulado.yaml"
SERVIDOR="$AQUI/servidor.py"
NL='
'

falta() { echo "falta a ferramenta '$1': $2"; exit 2; }
for f in curl awk sed head mktemp; do
  command -v "$f" >/dev/null 2>&1 || falta "$f" "instale-a (ex.: apk add curl, dnf install curl, apt-get install curl)"
done

PREFIXO="simulado-teste-$$"
N=0
PID=""
NOME=""
URL=""
LOG=""

if [ "$MODO" = docker ]; then
  command -v docker >/dev/null 2>&1 || falta docker "instale o Docker, ou use --local com python3"
  docker info >/dev/null 2>&1 || { echo "o Docker não está respondendo"; exit 2; }
  IMAGEM="$(sed -n 's/^[[:space:]]*image:[[:space:]]*\(python:[^[:space:]]*@sha256:[0-9a-f]*\).*$/\1/p' "$YAML" | head -1)"
  [ -n "$IMAGEM" ] || { echo "não achei a imagem em $YAML"; exit 2; }
  echo "modo docker, imagem: $IMAGEM"
else
  PY=""
  for c in python3 python; do
    command -v "$c" >/dev/null 2>&1 && { PY="$c"; break; }
  done
  [ -n "$PY" ] || falta python3 "o modo --local precisa dele"
  "$PY" -c 'import sys; sys.exit(sys.version_info < (3, 8))' || { echo "python 3.8 ou mais novo"; exit 2; }
  command -v env >/dev/null 2>&1 || falta env "coreutils"
  echo "modo local, $("$PY" -V 2>&1)"
fi

parar() {
  if [ "$MODO" = docker ]; then
    [ -n "$NOME" ] && docker rm -f "$NOME" >/dev/null 2>&1
  else
    if [ -n "$PID" ]; then
      kill "$PID" >/dev/null 2>&1
      wait "$PID" >/dev/null 2>&1
    fi
  fi
  NOME=""
  PID=""
}
limpar() {
  parar
  [ -n "$LOG" ] && rm -f "$LOG"
  if [ "$MODO" = docker ]; then
    for id in $(docker ps -aq --filter "name=^${PREFIXO}-" 2>/dev/null); do
      docker rm -f "$id" >/dev/null 2>&1
    done
  fi
}
trap limpar EXIT
trap 'exit 130' INT TERM
LOG="$(mktemp)" || exit 2

FALHAS=0
confere() { # descrição, comando...
  d="$1"
  shift
  if "$@" >/dev/null 2>&1; then
    echo "PASS  $d"
  else
    echo "FAIL  $d"
    FALHAS=$((FALHAS + 1))
  fi
}
contem() { case "$1" in *"$2"*) return 0 ;; *) return 1 ;; esac; }
nao() { ! "$@"; }
igual() { [ "$1" = "$2" ]; }
maior_ou_igual() { awk -v a="$1" -v b="$2" 'BEGIN { exit !(a + 0 >= b + 0) }'; }

# subir [VAR=valor...]: deixa URL (e NOME ou PID); falha se não responder
subir() {
  N=$((N + 1))
  if [ "$MODO" = docker ]; then
    NOME="${PREFIXO}-$N"
    EXTRA=""
    for v in "$@"; do EXTRA="$EXTRA -e $v"; done
    # EXTRA sem aspas de propósito: os valores dos testes não têm espaço.
    # shellcheck disable=SC2086
    docker run -d --name "$NOME" --user 65534:65534 --read-only \
      -p 127.0.0.1::8000 -v "$SERVIDOR:/app/servidor.py:ro,z" $EXTRA \
      "$IMAGEM" python -u /app/servidor.py >/dev/null 2>&1 || return 1
    porta="$(docker port "$NOME" 8000/tcp 2>/dev/null | head -1 | sed 's/.*://')"
    [ -n "$porta" ] || return 1
  else
    # Porta própria por execução e por servidor: dois testes não se chocam.
    porta=$((20000 + ($$ + N * 7) % 30000))
    if curl -s --max-time 1 "http://127.0.0.1:$porta/health" >/dev/null 2>&1; then
      echo "a porta $porta já está em uso"; return 1
    fi
    env SIMULADO_PORTA="$porta" "$@" "$PY" -u "$SERVIDOR" >"$LOG" 2>&1 &
    PID=$!
  fi
  URL="http://127.0.0.1:$porta"
  i=0
  while [ "$i" -lt 50 ]; do
    curl -fs --max-time 2 "$URL/health" >/dev/null 2>&1 && return 0
    sleep 1
    i=$((i + 1))
  done
  return 1
}

CORPO='{"model":"x","messages":[{"role":"user","content":"uma duas tres"},{"role":"user","content":"quatro"}]}'
CORPO_STREAM='{"model":"x","stream":true,"messages":[{"role":"user","content":"uma duas tres"},{"role":"user","content":"quatro"}]}'
CORPO_USO='{"model":"x","stream":true,"stream_options":{"include_usage":true},"messages":[{"role":"user","content":"uma duas tres"},{"role":"user","content":"quatro"}]}'
FERRAMENTAS='"tools":[{"type":"function","function":{"name":"buscar","parameters":{"type":"object","properties":{"consulta":{"type":"string"},"limite":{"type":"integer"}},"required":["consulta","limite"]}}},{"type":"function","function":{"name":"outra","parameters":{"type":"object"}}}]'
PEDIDO='{"role":"user","content":"prazo de reembolso"}'
CORPO_FERRAMENTA="{\"model\":\"x\",$FERRAMENTAS,\"messages\":[$PEDIDO]}"
CORPO_FERRAMENTA_STREAM="{\"model\":\"x\",\"stream\":true,$FERRAMENTAS,\"messages\":[$PEDIDO]}"
CORPO_SEM_ESCOLHA="{\"model\":\"x\",\"tool_choice\":\"none\",$FERRAMENTAS,\"messages\":[$PEDIDO]}"
CORPO_RESULTADO="{\"model\":\"x\",$FERRAMENTAS,\"messages\":[$PEDIDO,{\"role\":\"tool\",\"tool_call_id\":\"c1\",\"content\":[{\"type\":\"text\",\"text\":\"sete dias corridos\"}]}]}"
chamar() { # corpo; deixa RESP (cabeçalhos + corpo), STATUS e TEMPO
  saida="$(curl -s --max-time 20 -D - -w '\n__%{http_code} %{time_total}' \
    -H 'Content-Type: application/json' -d "$1" "$URL/v1/chat/completions" 2>/dev/null)"
  RESP="${saida%"$NL"__*}"
  saida="${saida##*"$NL"__}"
  STATUS="${saida% *}"
  TEMPO="${saida#* }"
}
registro() { # log do servidor em pé, com a saída de erro
  if [ "$MODO" = docker ]; then docker logs "$NOME" 2>&1; else cat "$LOG"; fi
}
# desistir corpo: o curl espera 1s por uma resposta que leva 2s; deixa CODIGO
desistir() {
  curl -s -o /dev/null --max-time 1 -H 'Content-Type: application/json' \
    -d "$1" "$URL/v1/chat/completions" 2>/dev/null
  CODIGO=$?
}
# Cliente que fecha com RST antes da resposta: a escrita do servidor falha sempre.
CORTE='
import socket, struct, sys, time
corpo = sys.argv[2].encode()
s = socket.create_connection(("127.0.0.1", int(sys.argv[1])), 5)
s.sendall(b"POST /v1/chat/completions HTTP/1.1\r\nHost: x\r\nContent-Length: %d\r\n\r\n" % len(corpo) + corpo)
time.sleep(0.5)
s.setsockopt(socket.SOL_SOCKET, socket.SO_LINGER, struct.pack("ii", 1, 0))
s.close()
'
cortar() { # corpo; roda o cliente com o python da imagem ou o da máquina
  if [ "$MODO" = docker ]; then
    docker exec "$NOME" python -c "$CORTE" 8000 "$1"
  else
    "$PY" -c "$CORTE" "$porta" "$1"
  fi
}
esperar_registro() { # deixa REGISTRO depois que o servidor tentou responder
  sleep 3
  REGISTRO="$(registro)"
}
falhou_subir() { echo "FAIL  servidor do caso $1 não subiu"; FALHAS=$((FALHAS + 1)); }

echo "# 1. JSON normal"
if subir SIMULADO_NOME=teste-a SIMULADO_LATENCIA_MS=0; then
  chamar "$CORPO"
  confere "status 200" igual "$STATUS" 200
  confere "texto fixo com o nome" contem "$RESP" "Resposta fixa do provedor teste-a."
  confere "prompt_tokens = 4 (uma palavra, um token)" contem "$RESP" '"prompt_tokens": 4'
  confere "total_tokens presente" contem "$RESP" '"total_tokens"'
  confere "finish_reason stop" contem "$RESP" '"finish_reason": "stop"'
  confere "cabeçalho x-simulado-nome" contem "$RESP" "x-simulado-nome: teste-a"
  confere "pedido inválido dá 400" igual "$(curl -s -o /dev/null -w '%{http_code}' -d 'nada' "$URL/v1/chat/completions")" 400

  echo "# 2. Streaming"
  chamar "$CORPO_STREAM"
  confere "sem include_usage: sem usage" nao contem "$RESP" '"usage"'
  confere "finish_reason stop" contem "$RESP" '"finish_reason": "stop"'
  confere "termina com data: [DONE]" contem "$RESP" "data: [DONE]"
  confere "cabeçalho x-simulado-nome no streaming" contem "$RESP" "x-simulado-nome: teste-a"
  chamar "$CORPO_USO"
  confere "com include_usage: manda usage" contem "$RESP" '"prompt_tokens": 4'
  confere "com include_usage: termina com [DONE]" contem "$RESP" "data: [DONE]"
else
  falhou_subir 1
fi
parar

echo "# 3. SIMULADO_USAGE_SEMPRE=1"
if subir SIMULADO_LATENCIA_MS=0 SIMULADO_USAGE_SEMPRE=1; then
  chamar "$CORPO_STREAM"
  confere "streaming sem include_usage traz usage" contem "$RESP" '"prompt_tokens": 4'
  confere "termina com [DONE]" contem "$RESP" "data: [DONE]"
else
  falhou_subir 3
fi
parar

echo "# 4. Erros"
for caso in "SIMULADO_INDISPONIVEL=1 503" "SIMULADO_TAXA_500=1 500" "SIMULADO_TAXA_429=1 429"; do
  var="${caso% *}"
  if subir SIMULADO_LATENCIA_MS=0 "$var"; then
    chamar "$CORPO"
    confere "$var responde ${caso#* }" igual "$STATUS" "${caso#* }"
    confere "$var: corpo de erro no formato da OpenAI" contem "$RESP" '"error"'
  else
    falhou_subir 4
  fi
  parar
done

echo "# 5. Latência"
if subir SIMULADO_LATENCIA_MS=800; then
  chamar "$CORPO"
  confere "status 200" igual "$STATUS" 200
  confere "demorou >= 0.8s (medido: ${TEMPO}s)" maior_ou_igual "$TEMPO" 0.8
else
  falhou_subir 5
fi
parar

echo "# 6. Timeout"
if subir SIMULADO_LATENCIA_MS=0 SIMULADO_TIMEOUT_TAXA=1 SIMULADO_TIMEOUT_MS=1500; then
  chamar "$CORPO"
  confere "status 200 depois da espera" igual "$STATUS" 200
  confere "demorou >= 1.5s (medido: ${TEMPO}s)" maior_ou_igual "$TEMPO" 1.5
else
  falhou_subir 6
fi
parar

echo "# 7. Recriar com outra variável, mesma imagem"
if subir SIMULADO_LATENCIA_MS=0; then
  chamar "$CORPO"
  confere "antes: 200" igual "$STATUS" 200
else
  falhou_subir 7
fi
parar
if subir SIMULADO_LATENCIA_MS=0 SIMULADO_TAXA_500=1; then
  chamar "$CORPO"
  confere "depois de recriar com TAXA_500=1: 500" igual "$STATUS" 500
  if [ "$MODO" = docker ]; then
    confere "a imagem continua a mesma" igual \
      "$(docker inspect --format '{{.Config.Image}}' "$NOME")" "$IMAGEM"
  fi
else
  falhou_subir 7
fi
parar

echo "# 8. Valor inválido derruba o servidor"
for var in SIMULADO_LATENCIA_MS=abc SIMULADO_TAXA_500=2 SIMULADO_TAXA_429=-1 SIMULADO_TIMEOUT_TAXA=x SIMULADO_TIMEOUT_MS=-5; do
  N=$((N + 1))
  if [ "$MODO" = docker ]; then
    NOME="${PREFIXO}-$N"
    saida="$(docker run --name "$NOME" --user 65534:65534 --read-only \
      -v "$SERVIDOR:/app/servidor.py:ro,z" -e "$var" \
      "$IMAGEM" python -u /app/servidor.py 2>&1)"
    codigo=$?
    parar
  else
    saida="$(env "$var" "$PY" -u "$SERVIDOR" 2>&1)"
    codigo=$?
  fi
  confere "$var: sai com erro" nao igual "$codigo" 0
  confere "$var: mensagem cita ${var%%=*}" contem "$saida" "${var%%=*}"
done

echo "# 9. Cliente desiste antes da resposta"
AVISO="teste-c: o cliente desistiu antes da resposta"
if subir SIMULADO_NOME=teste-c SIMULADO_LATENCIA_MS=2000; then
  desistir "$CORPO_STREAM"
  esperar_registro
  confere "streaming: o curl desistiu por tempo (saída 28)" igual "$CODIGO" 28
  confere "streaming: o log avisa que o cliente desistiu" contem "$REGISTRO" "$AVISO"
  confere "streaming: log sem Traceback" nao contem "$REGISTRO" "Traceback"
  confere "streaming: o servidor continua respondendo" curl -fs --max-time 2 "$URL/health"
else
  falhou_subir 9
fi
parar
if subir SIMULADO_NOME=teste-c SIMULADO_LATENCIA_MS=2000; then
  confere "JSON: o cliente cortou a conexão" cortar "$CORPO"
  esperar_registro
  confere "JSON: o log avisa que o cliente desistiu" contem "$REGISTRO" "$AVISO"
  confere "JSON: log sem Traceback" nao contem "$REGISTRO" "Traceback"
  # Fechamento normal do curl: conforme o tempo da rede, a escrita do JSON pode
  # nem falhar, então aqui o aviso não é garantido; o traceback nunca pode sair.
  desistir "$CORPO"
  esperar_registro
  confere "JSON: o curl desistiu por tempo (saída 28)" igual "$CODIGO" 28
  confere "JSON, curl: log sem Traceback" nao contem "$REGISTRO" "Traceback"
  confere "JSON: o servidor continua respondendo" curl -fs --max-time 2 "$URL/health"
else
  falhou_subir 9
fi
parar

echo "# 10. Ferramentas (tool calling)"
if subir SIMULADO_NOME=teste-f SIMULADO_LATENCIA_MS=0; then
  chamar "$CORPO_FERRAMENTA"
  confere "status 200" igual "$STATUS" 200
  confere "pede a primeira ferramenta" contem "$RESP" '"name": "buscar"'
  confere "não pede a segunda" nao contem "$RESP" '"name": "outra"'
  confere "campos obrigatórios saem do texto do usuário" contem "$RESP" \
    '"arguments": "{\"consulta\": \"prazo de reembolso\", \"limite\": 0}"'
  confere "finish_reason tool_calls" contem "$RESP" '"finish_reason": "tool_calls"'
  chamar "$CORPO_FERRAMENTA_STREAM"
  confere "streaming: manda o nome da ferramenta" contem "$RESP" '"name": "buscar"'
  confere "streaming: argumentos aos pedaços" contem "$RESP" '"arguments": " reembolso\",'
  confere "streaming: finish_reason tool_calls" contem "$RESP" '"finish_reason": "tool_calls"'
  confere "streaming: termina com data: [DONE]" contem "$RESP" "data: [DONE]"
  chamar "$CORPO_RESULTADO"
  confere "depois do resultado: cita o resultado" contem "$RESP" "a partir da ferramenta: sete dias corridos"
  confere "depois do resultado: finish_reason stop" contem "$RESP" '"finish_reason": "stop"'
  confere "depois do resultado: não pede ferramenta" nao contem "$RESP" '"tool_calls"'
  chamar "$CORPO_SEM_ESCOLHA"
  confere "tool_choice none: texto fixo" contem "$RESP" "Resposta fixa do provedor teste-f."
  chamar '{"model":"x","messages":[],"tools":[{"type":"function","function":{"name":"buscar"}}]}'
  confere "ferramentas sem mensagem: 400" igual "$STATUS" 400
else
  falhou_subir 10
fi
parar

echo
if [ "$FALHAS" -gt 0 ]; then
  echo "$FALHAS falha(s)"
  exit 1
fi
echo "todos os testes passaram"
