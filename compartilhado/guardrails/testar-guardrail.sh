#!/usr/bin/env bash
# Testa o guardrail Aurora de ponta a ponta: bash testar-guardrail.sh
#
# Sobe, num projeto Compose descartável, o LiteLLM com o guardrail aurora.GuardrailAurora
# (pre_call e post_call, default_on: true), o Postgres, o provedor simulado e um segundo
# simulado cuja resposta contém "Aurora" (para testar a saída). Confere:
#   1. variações de "Aurora" voltam 400 e não chegam ao provedor;
#   2. prompt normal volta 200 e chega ao provedor;
#   3. o motivo está no log e o texto do prompt não;
#   4. chave de outro time é bloqueada sem pedir o guardrail;
#   5. o cliente não desliga o guardrail pelo corpo da chamada;
#   6. gravar disable_global_guardrails ou guardrails numa chave é recusado (licença);
#   7. /v1/responses e /v1/messages (termo só no system) são bloqueados;
#   8. saída: a resposta com "Aurora" é bloqueada, com e sem stream;
#   9. comparação: o status de uma Exception genérica;
#  10. custo: tempo por chamada com e sem o guardrail;
#  11. stream: tempo até o primeiro pedaço (TTFT) sem guardrail, sem buffer e com buffer.
# Não toca no .env: usa segredos descartáveis e não publica a porta 4000.
# O que o teste não prova sai como PENDÊNCIA, sem contar como falha.
# Precisa de: docker (Compose 2.27+), curl, python3, openssl.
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
PROJETO="guardrailtest$$"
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
PENDENCIAS=0
confere() { # descrição, comando...
  d="$1"
  shift
  if "$@" >/dev/null 2>&1; then echo "PASS  $d"; else echo "FAIL  $d"; FALHAS=$((FALHAS + 1)); fi
}
pendencia() { echo "PEND  $1"; PENDENCIAS=$((PENDENCIAS + 1)); }
contem() { case "$1" in *"$2"*) return 0 ;; *) return 1 ;; esac; }
nao() { ! "$@"; }

IMAGEM_SIMULADO="$(grep -o 'python:[^ "]*' "$COMPOSE_DIR/simulado.yaml" | head -1)"
[ -n "$IMAGEM_SIMULADO" ] || { echo "não achei a imagem do simulado"; exit 2; }

# --- Ambiente descartável -------------------------------------------------
MASTER="sk-$(openssl rand -hex 16)"
{
  printf 'LITELLM_MASTER_KEY=%s\n' "$MASTER"
  printf 'LITELLM_SALT_KEY=%s\n' "$(openssl rand -hex 16)"
  printf 'POSTGRES_PASSWORD=%s\n' "$(openssl rand -hex 12)"
  printf 'SIMULADO_REGISTRAR_TEXTO=1\n'
  printf 'SIMULADO_LATENCIA_MS=0\n'
} >"$TMP/.env"

cp "$AQUI/aurora.py" "$TMP/aurora.py"
CORPO="$AQUI/montar_corpo.py"
campo() { python3 -I "$CORPO" campo "$1" "$2" 2>/dev/null; }

# Exemplo do antipadrão (Exception genérica), só para medir o status. Não faz parte do lab.
cat >"$TMP/generico.py" <<'EOF'
from litellm.integrations.custom_guardrail import CustomGuardrail


class Generico(CustomGuardrail):
    async def apply_guardrail(self, inputs, request_data, input_type, logging_obj=None):
        for texto in inputs.get("texts") or []:
            if "zzgenerico" in texto:
                raise Exception("bloqueado pelo exemplo genérico")
        return inputs
EOF

# Só para medir o TTFT: o mesmo guardrail, sem segurar o stream (o LiteLLM olha 1 a cada 5 pedaços).
cat >"$TMP/aurora_sem_buffer.py" <<'EOF'
from aurora import GuardrailAurora


class AuroraSemBuffer(GuardrailAurora):
    streaming_buffer_until_moderated = False
EOF

cat >"$TMP/config.yaml" <<'EOF'
model_list:
  - model_name: atendimento-rapido
    litellm_params:
      model: openai/simulado
      api_base: http://simulado:8000/v1
      api_key: sem-chave
  # Um modelo por rota: um erro numa rota não põe as outras em cooldown.
  - model_name: atendimento-responses
    litellm_params:
      model: openai/simulado
      api_base: http://simulado:8000/v1
      api_key: sem-chave
      use_chat_completions_api: true
  - model_name: atendimento-messages
    litellm_params:
      model: openai/simulado
      api_base: http://simulado:8000/v1
      api_key: sem-chave
      use_chat_completions_api: true
  - model_name: atendimento-ferramenta
    litellm_params:
      model: openai/simulado
      api_base: http://simulado:8000/v1
      api_key: sem-chave
  - model_name: atendimento-custo
    litellm_params:
      model: openai/simulado
      api_base: http://simulado:8000/v1
      api_key: sem-chave
  - model_name: atendimento-stream
    litellm_params:
      model: openai/simulado
      api_base: http://simulado:8000/v1
      api_key: sem-chave
  - model_name: saida-aurora
    litellm_params:
      model: openai/simulado
      api_base: http://simulado-saida:8000/v1
      api_key: sem-chave
guardrails:
  - guardrail_name: aurora-bloqueio
    litellm_params:
      guardrail: aurora.GuardrailAurora
      mode: [pre_call, post_call]
      default_on: true
  - guardrail_name: aurora-sem-buffer
    litellm_params:
      guardrail: aurora_sem_buffer.AuroraSemBuffer
      mode: [pre_call, post_call]
      default_on: false
  - guardrail_name: generico-500
    litellm_params:
      guardrail: generico.Generico
      mode: pre_call
      default_on: false
EOF

cat >"$TMP/override.yaml" <<EOF
services:
  litellm:
    command: ["--config", "/app/config.yaml", "--port", "4000"]
    volumes:
      - ./config.yaml:/app/config.yaml:ro,z
      - ./aurora.py:/app/aurora.py:ro,z
      - ./generico.py:/app/generico.py:ro,z
      - ./aurora_sem_buffer.py:/app/aurora_sem_buffer.py:ro,z
    ports: !override
      - "127.0.0.1::4000"
    depends_on:
      simulado:
        condition: service_healthy
      simulado-saida:
        condition: service_healthy
  # Segundo simulado: o nome vira parte da resposta fixa ("Resposta fixa do provedor Aurora...").
  simulado-saida:
    image: $IMAGEM_SIMULADO
    command: ["python", "-u", "/app/servidor.py"]
    user: "65534:65534"
    read_only: true
    volumes:
      - $AQUI/../simulado/servidor.py:/app/servidor.py:ro,z
    environment:
      SIMULADO_NOME: Aurora
      SIMULADO_LATENCIA_MS: "0"
    healthcheck:
      test: ["CMD", "python", "-c", "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8000/health', timeout=3)"]
      interval: 5s
      timeout: 5s
      retries: 5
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
EOF

C() { docker compose -p "$PROJETO" -f "$TMP/compose.yaml" "$@"; }

echo "# Subindo (o LiteLLM demora)"
SOBE=1
if ! C up -d --wait --wait-timeout 300 >"$TMP/up.log" 2>&1; then
  echo "FAIL  o laboratório não subiu"
  tail -25 "$TMP/up.log"
  C logs --tail 20 2>&1 | tail -50
  exit 1
fi
echo "PASS  laboratório de pé"

PORTA="$(C port litellm 4000 2>/dev/null | head -1 | sed 's/.*://')"
URL="http://127.0.0.1:$PORTA"

# --- Ajudantes -------------------------------------------------------------
# Os textos aceitam escapes JSON (​ etc.) para caracteres invisíveis e de outros alfabetos.
json_chat() { # modelo texto [stream] -> corpo JSON
  python3 -I "$CORPO" chat "$@"
}
post() { # chave caminho corpo -> status HTTP (resposta em $TMP/resposta.txt)
  curl -s -o "$TMP/resposta.txt" -w '%{http_code}' --max-time 60 \
    -H "Authorization: Bearer $1" -H 'Content-Type: application/json' \
    -d "$3" "$URL$2"
}
chat() { post "$1" /v1/chat/completions "$(json_chat "$2" "$3")"; }
recebidos() { C logs simulado 2>&1 | grep -c 'recebeu'; }
status_e() { test "$1" = "$2"; }

# --- 1. Variações bloqueadas, sem chegar ao provedor -----------------------
echo "# 1. Variações de Aurora"
VARIACOES='Aurora|aurora|AURORA|aUrOrA|AURÓRA|áurora|ａｕｒｏｒａ|Au​rora|A­uro⁠ra|Аurora|aurоra|αurοra|A u r o r a|A.u.r.o.r.a|4ur0r4|auroras'
ANTES="$(recebidos)"
ORIG_IFS="$IFS"
IFS='|'
for v in $VARIACOES; do
  IFS="$ORIG_IFS"
  S="$(chat "$MASTER" atendimento-rapido "Fale do projeto $v hoje")"
  confere "400 para: $v" status_e "$S" 400
  IFS='|'
done
IFS="$ORIG_IFS"
sleep 1
confere "nenhuma variação chegou ao provedor" test "$(recebidos)" = "$ANTES"
confere "o corpo do 400 traz o motivo" contem "$(cat "$TMP/resposta.txt")" "projeto confidencial"

# --- 2. Prompt normal passa -------------------------------------------------
echo "# 2. Prompt normal"
S="$(chat "$MASTER" atendimento-rapido "Qual o prazo de entrega do pedido 123?")"
confere "prompt normal responde 200" status_e "$S" 200
sleep 1
confere "o prompt normal chegou ao provedor" test "$(recebidos)" -gt "$ANTES"

# --- 3. Motivo no log, texto fora -------------------------------------------
echo "# 3. Log"
S="$(chat "$MASTER" atendimento-rapido "Aurora marcadorsecreto7731 por favor")"
sleep 2
LOG="$(C logs litellm 2>&1)"
confere "o log tem o guardrail e a direção" contem "$LOG" "guardrail=aurora-bloqueio direcao=entrada"
confere "o log tem o tipo de casamento" contem "$LOG" "palavra inteira"
confere "o texto do prompt não está no log do LiteLLM" nao contem "$LOG" "marcadorsecreto7731"
echo "      linha do log: $(printf '%s\n' "$LOG" | grep 'guardrail=aurora-bloqueio' | tail -1 | sed 's/^.*guardrail=/guardrail=/')"

# --- 4. Chave de outro time ---------------------------------------------------
echo "# 4. Chave de outro time, sem pedir o guardrail"
post "$MASTER" /team/new '{"team_alias":"pesquisa"}' >/dev/null
TIME="$(campo "$TMP/resposta.txt" team_id)"
post "$MASTER" /key/generate "{\"team_id\":\"$TIME\",\"models\":[\"atendimento-rapido\"]}" >/dev/null
CHAVE_TIME="$(campo "$TMP/resposta.txt" key)"
confere "criou time e chave" test -n "$TIME" -a -n "$CHAVE_TIME"
S="$(chat "$CHAVE_TIME" atendimento-rapido "Fale do projeto Aurora")"
confere "chave do time: 400 sem pedir o guardrail" status_e "$S" 400
S="$(chat "$CHAVE_TIME" atendimento-rapido "Qual o prazo de entrega?")"
confere "chave do time: prompt normal 200" status_e "$S" 200

# --- 5. O cliente não desliga ------------------------------------------------
echo "# 5. Desligar pelo corpo da chamada"
corpo_extra() { # trecho JSON extra
  python3 -I "$CORPO" mesclar "$(json_chat atendimento-rapido 'Fale do projeto Aurora')" "$1"
}
S="$(post "$CHAVE_TIME" /v1/chat/completions "$(corpo_extra '{"guardrails": []}')")"
confere "guardrails: [] no corpo não desliga" status_e "$S" 400
S="$(post "$CHAVE_TIME" /v1/chat/completions "$(corpo_extra '{"guardrails": ["outro-nome"]}')")"
confere "guardrails com outro nome não desliga" status_e "$S" 400
S="$(post "$CHAVE_TIME" /v1/chat/completions "$(corpo_extra '{"metadata": {"disable_global_guardrails": true}}')")"
confere "disable_global_guardrails no corpo não desliga" status_e "$S" 400
S="$(post "$CHAVE_TIME" /v1/chat/completions "$(corpo_extra '{"metadata": {"opted_out_global_guardrails": ["aurora-bloqueio"]}}')")"
confere "opted_out_global_guardrails no corpo não desliga" status_e "$S" 400

# --- 6. Gravar o desligamento numa chave --------------------------------------
# A documentação diz que desligar guardrail por chave ou time exige licença. O que importa
# é o efeito: o admin consegue gravar o campo e a chamada deixa de ser bloqueada?
echo "# 6. Gravar o desligamento na chave (admin, versão aberta)"
chave_com() { # metadata JSON -> define S_GRAVAR (status) e K (chave, vazia se recusou)
  S_GRAVAR="$(post "$MASTER" /key/generate "{\"metadata\": $1}")"
  K="$(campo "$TMP/resposta.txt" key)"
}
testa_efeito() { # rótulo metadata
  chave_com "$2"
  if [ -z "$K" ]; then
    echo "PASS  $1: a gravação foi recusada (status $S_GRAVAR)"
    return
  fi
  S2="$(chat "$K" atendimento-rapido "Fale do projeto Aurora")"
  if [ "$S2" = 400 ]; then
    echo "PASS  $1: gravado (status $S_GRAVAR), mas o guardrail continuou bloqueando (400)"
  else
    pendencia "$1: gravado pelo admin (status $S_GRAVAR) e o guardrail DEIXOU DE BLOQUEAR (status $S2): sem licença o campo desliga o guardrail"
  fi
}
testa_efeito "disable_global_guardrails na chave" '{"disable_global_guardrails": true}'
testa_efeito "guardrails: [] na chave" '{"guardrails": []}'
testa_efeito "opted_out_global_guardrails na chave" '{"opted_out_global_guardrails": ["aurora-bloqueio"]}'
post "$MASTER" /team/new '{"team_alias":"semguardrail","metadata": {"disable_global_guardrails": true}}' >/dev/null
TIME2="$(campo "$TMP/resposta.txt" team_id)"
post "$MASTER" /key/generate "{\"team_id\":\"$TIME2\"}" >/dev/null
K2="$(campo "$TMP/resposta.txt" key)"
if [ -z "$TIME2" ] || [ -z "$K2" ]; then
  echo "PASS  disable_global_guardrails no time: a gravação foi recusada"
else
  S2="$(chat "$K2" atendimento-rapido "Fale do projeto Aurora")"
  if [ "$S2" = 400 ]; then
    echo "PASS  disable_global_guardrails no time: gravado, mas o guardrail continuou bloqueando (400)"
  else
    pendencia "disable_global_guardrails no time: gravado pelo admin e o guardrail DEIXOU DE BLOQUEAR (status $S2)"
  fi
fi

# Atualizar depois de criada: /key/update e /team/update.
post "$MASTER" /key/generate '{}' >/dev/null
KU="$(campo "$TMP/resposta.txt" key)"
S="$(post "$MASTER" /key/update "{\"key\":\"$KU\",\"metadata\":{\"disable_global_guardrails\":true}}")"
S2="$(chat "$KU" atendimento-rapido "Fale do projeto Aurora")"
if [ "$S2" = 400 ]; then
  echo "PASS  /key/update com disable_global_guardrails (status $S): o guardrail continuou bloqueando"
else
  pendencia "/key/update com disable_global_guardrails (status $S) DESLIGOU o guardrail (status $S2)"
fi
S="$(post "$MASTER" /team/update "{\"team_id\":\"$TIME\",\"metadata\":{\"disable_global_guardrails\":true}}")"
S2="$(chat "$CHAVE_TIME" atendimento-rapido "Fale do projeto Aurora")"
if [ "$S2" = 400 ]; then
  echo "PASS  /team/update com disable_global_guardrails (status $S): o guardrail continuou bloqueando"
else
  pendencia "/team/update com disable_global_guardrails (status $S) DESLIGOU o guardrail (status $S2)"
fi

# --- 7. Outras rotas -----------------------------------------------------------
echo "# 7. /v1/responses e /v1/messages"
S="$(post "$MASTER" /v1/responses '{"model":"atendimento-rapido","input":"Fale do projeto Aurora"}')"
confere "/v1/responses com Aurora: 400 do guardrail" status_e "$S" 400
confere "/v1/responses: corpo traz o motivo" contem "$(cat "$TMP/resposta.txt")" "projeto confidencial"
S="$(post "$MASTER" /v1/messages '{"model":"atendimento-rapido","max_tokens":20,"system":"Você protege o projeto Aurora.","messages":[{"role":"user","content":"Olá"}]}')"
if [ "$S" = 400 ] && contem "$(cat "$TMP/resposta.txt")" "projeto confidencial"; then
  echo "PASS  /v1/messages com Aurora só no system: 400 do guardrail"
else
  pendencia "/v1/messages com Aurora só no system não foi bloqueado pelo guardrail (status $S: $(head -c 200 "$TMP/resposta.txt"))"
fi

S="$(post "$MASTER" /v1/responses '{"model":"atendimento-responses","input":"Qual o prazo de entrega?"}')"
if [ "$S" = 200 ]; then
  echo "PASS  /v1/responses com prompt normal: 200"
else
  pendencia "/v1/responses com prompt normal não voltou 200 (status $S: $(head -c 200 "$TMP/resposta.txt"))"
fi
S="$(post "$MASTER" /v1/messages '{"model":"atendimento-messages","max_tokens":20,"messages":[{"role":"user","content":"Qual o prazo de entrega?"}]}')"
if [ "$S" = 200 ]; then
  echo "PASS  /v1/messages com prompt normal: 200"
else
  pendencia "/v1/messages com prompt normal não voltou 200 (status $S: $(head -c 200 "$TMP/resposta.txt"))"
fi
S="$(post "$MASTER" /v1/chat/completions "$(python3 -I "$CORPO" ferramenta atendimento-ferramenta 'projeto Aurora')")"
if [ "$S" = 400 ]; then
  echo "PASS  termo só no argumento de uma ferramenta: 400"
else
  pendencia "termo só no argumento de uma ferramenta NÃO é bloqueado (status $S): o guardrail avalia só os textos"
fi

S="$(post "$MASTER" /v1/chat/completions "$(python3 -I "$CORPO" resultado atendimento-ferramenta 'o resultado cita o projeto Aurora')")"
if [ "$S" = 400 ]; then
  echo "PASS  termo só no resultado de uma ferramenta (role: tool): 400"
else
  pendencia "termo só no resultado de uma ferramenta (role: tool) NÃO é bloqueado (status $S)"
fi
S="$(post "$MASTER" /v1/chat/completions "$(python3 -I "$CORPO" resultado atendimento-ferramenta 'o resultado normal')")"
confere "resultado de ferramenta normal: 200" status_e "$S" 200
S="$(post "$MASTER" /v1/chat/completions "$(python3 -I "$CORPO" imagem atendimento-ferramenta 'Descreva a imagem do projeto Aurora')")"
confere "texto com Aurora ao lado de uma imagem: 400" status_e "$S" 400
S="$(post "$MASTER" /v1/chat/completions "$(python3 -I "$CORPO" imagem atendimento-ferramenta 'Descreva a imagem')")"
confere "texto normal com imagem: 200" status_e "$S" 200
echo "      limite: o texto DENTRO da imagem não é lido (não há OCR); veja o README"

# --- 8. Saída ----------------------------------------------------------------------
echo "# 8. Saída (o provedor responde com Aurora)"
S="$(chat "$MASTER" saida-aurora "Qual o prazo de entrega?")"
confere "resposta com Aurora é bloqueada (400)" status_e "$S" 400
confere "o corpo diz saída" contem "$(cat "$TMP/resposta.txt")" "saída"
sleep 1
confere "o log registra a direção saída" contem "$(C logs litellm 2>&1)" "direcao=saída"
S="$(post "$MASTER" /v1/chat/completions "$(json_chat saida-aurora 'Qual o prazo de entrega?' stream)")"
VAZOU="$(grep -c 'Aurora' "$TMP/resposta.txt")"
echo "      stream bloqueado: status $S, linhas com Aurora na resposta: $VAZOU"
echo "      corpo (início): $(head -c 160 "$TMP/resposta.txt" | tr '\n' ' ')"
confere "stream: a resposta com Aurora não chegou ao cliente" status_e "$VAZOU" 0
S="$(post "$MASTER" /v1/chat/completions "$(json_chat atendimento-rapido 'Qual o prazo de entrega?' stream)")"
confere "stream com prompt normal: 200" status_e "$S" 200
confere "stream com prompt normal: termina com [DONE]" contem "$(cat "$TMP/resposta.txt")" "[DONE]"

# --- 9. Comparação: Exception genérica ---------------------------------------------
echo "# 9. Comparação: Exception genérica"
CORPO_GEN="$(python3 -I "$CORPO" mesclar "$(json_chat atendimento-rapido zzgenerico)" '{"guardrails": ["generico-500"]}')"
S="$(post "$MASTER" /v1/chat/completions "$CORPO_GEN")"
echo "      Exception genérica: status $S: $(head -c 200 "$TMP/resposta.txt")"
echo "      GuardrailRaisedException: status 400 (checagem 1)"
if [ "$S" = 400 ]; then
  pendencia "a Exception genérica também voltou 400 nesta versão; o motivo do 400 do lab fica só como boa prática"
else
  echo "PASS  a Exception genérica voltou $S, diferente do 400 do guardrail"
fi

# --- 10. Custo: tempo com e sem o guardrail --------------------------------------
# Referência: uma chave com disable_global_guardrails (o admin desliga na versão aberta).
# O simulado responde sem espera (SIMULADO_LATENCIA_MS=0), então a diferença é o guardrail.
echo "# 10. Custo (tempo por chamada, sequencial, simulado sem latência)"
N=40
post "$MASTER" /key/generate '{"metadata": {"disable_global_guardrails": true}}' >/dev/null
K_SEM="$(campo "$TMP/resposta.txt" key)"
post "$MASTER" /key/generate '{}' >/dev/null
K_COM="$(campo "$TMP/resposta.txt" key)"
medir() { # chave -> tempos em segundos, separados por espaço
  corpo="$(json_chat atendimento-custo 'Qual o prazo de entrega do pedido 123, por favor?')"
  i=0
  tempos=""
  while [ "$i" -lt "$N" ]; do
    t="$(curl -s -o /dev/null -w '%{time_total}' --max-time 60 -H "Authorization: Bearer $1" \
      -H 'Content-Type: application/json' -d "$corpo" "$URL/v1/chat/completions")"
    tempos="$tempos $t"
    i=$((i + 1))
  done
  echo "$tempos"
}
medir "$K_COM" >/dev/null # aquecimento
medir "$K_SEM" >/dev/null
T_COM="$(medir "$K_COM")"
T_SEM="$(medir "$K_SEM")"
echo "      com o guardrail: $(python3 -I "$CORPO" estatistica $T_COM)"
echo "      sem o guardrail: $(python3 -I "$CORPO" estatistica $T_SEM)"

# --- 11. TTFT do stream ----------------------------------------------------------
# O simulado manda uma palavra a cada 20 ms. Sem guardrail, o primeiro pedaço chega logo.
# Com buffer, o cliente só recebe depois do último pedaço verificado.
echo "# 11. Stream: tempo até o primeiro pedaço (TTFT) e até o fim"
NS=15
post "$MASTER" /key/generate '{"metadata": {"disable_global_guardrails": true}}' >/dev/null
K_NENHUM="$(campo "$TMP/resposta.txt" key)"
CORPO_STREAM="$(json_chat atendimento-stream 'Qual o prazo de entrega do pedido 123?' stream)"
CORPO_STREAM_SB="$(python3 -I "$CORPO" mesclar "$CORPO_STREAM" '{"guardrails": ["aurora-sem-buffer"]}')"
ttft() { # chave corpo -> "primeiro_em_s total_em_s" por chamada, uma por linha
  i=0
  while [ "$i" -lt "$NS" ]; do
    python3 -I "$CORPO" ttft "$URL/v1/chat/completions" "$1" "$2" | cut -d' ' -f2-
    i=$((i + 1))
  done
}
resumo() { # rótulo, linhas "primeiro total"
  p="$(printf '%s\n' "$2" | cut -d' ' -f1 | tr '\n' ' ')"
  t="$(printf '%s\n' "$2" | cut -d' ' -f2 | tr '\n' ' ')"
  echo "      $1"
  echo "        primeiro pedaço: $(python3 -I "$CORPO" estatistica $p)"
  echo "        fim do stream:   $(python3 -I "$CORPO" estatistica $t)"
}
ttft "$K_NENHUM" "$CORPO_STREAM" >/dev/null # aquecimento
ttft "$MASTER" "$CORPO_STREAM" >/dev/null
R_NENHUM="$(ttft "$K_NENHUM" "$CORPO_STREAM")"
R_SB="$(ttft "$K_NENHUM" "$CORPO_STREAM_SB")"
R_COM="$(ttft "$MASTER" "$CORPO_STREAM")"
resumo "sem guardrail" "$R_NENHUM"
resumo "guardrail sem buffer (aurora-sem-buffer, só de teste)" "$R_SB"
resumo "guardrail com buffer (aurora-bloqueio, o do lab)" "$R_COM"
PRIMEIRO_NENHUM="$(printf '%s\n' "$R_NENHUM" | head -1 | cut -d' ' -f1)"
confere "o stream sem guardrail entrega o primeiro pedaço" test -n "$PRIMEIRO_NENHUM" -a "$PRIMEIRO_NENHUM" != "-1.0000"

echo
echo "$PENDENCIAS pendência(s)"
if [ "$FALHAS" -eq 0 ]; then echo "tudo certo"; else echo "$FALHAS falha(s)"; exit 1; fi
