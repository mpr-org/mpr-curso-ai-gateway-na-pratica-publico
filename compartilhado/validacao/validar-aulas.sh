#!/usr/bin/env bash
# Sobe cada pasta de aula numa cópia temporária, com segredos descartáveis.
# Uso: validar-aulas.sh [aulas/X.Y-nome ...]   (sem argumento: todas)
# Não toca no .env nem no banco do laboratório.
set -euo pipefail
# Com CDPATH exportada, o cd escreve o caminho na tela e estraga a raiz.
unset CDPATH

# gitleaks, fixado por digest.
GITLEAKS_IMAGE="ghcr.io/gitleaks/gitleaks:v8.30.1@sha256:c00b6bd0aeb3071cbcb79009cb16a60dd9e0a7c60e2be9ab65d25e6bc8abbb7f"
ESPERA=300
COMPOSE_MINIMO=2.27.0

raiz="$(cd "$(dirname "$0")/../.." && pwd)"
tmp="$(mktemp -d)"
projeto=""
pasta_atual=""

derrubar() {
  if [ -n "$projeto" ]; then
    (cd "$pasta_atual" && docker compose -p "$projeto" down -v --remove-orphans) >/dev/null 2>&1 || true
    projeto=""
  fi
}
trap 'derrubar; rm -rf "$tmp"' EXIT
trap 'exit 130' INT TERM

falhas=0
total=0
resultado() { # situação, item
  total=$((total + 1))
  [ "$1" = "ok" ] || falhas=$((falhas + 1))
  printf '%-6s %.70s\n' "$1" "$2"
}

# 0. Versão mínima do Compose.
versao="$(docker compose version --short | sed "s/^v//")"
if printf '%s\n' "$COMPOSE_MINIMO" "$versao" | sort -t. -k1,1n -k2,2n -k3,3n -C; then
  resultado ok "Docker Compose $versao"
else
  resultado FALHA "Docker Compose $versao: use $COMPOSE_MINIMO ou mais novo"
fi

# 1. Imagens fixadas por digest, sem latest.
soltas="$(cd "$raiz" && grep -rnE '^[[:space:]]*(image:|FROM )' \
  --include='*.yaml' --include='*.yml' --include='Dockerfile*' aulas compartilhado |
  grep -vE '@sha256:[0-9a-f]{64}' || true)"
latest="$(cd "$raiz" && grep -rnE '^[[:space:]]*(image:|FROM ).*:latest' aulas compartilhado || true)"
if [ -z "$soltas$latest" ]; then
  resultado ok "imagens fixadas por digest"
else
  resultado FALHA "imagem sem digest ou com latest"
  printf '%s\n' "$soltas" "$latest" | grep . | sort -u | cut -c1-80
fi

# 2. Segredos no histórico do Git (o contêiner só enxerga o .git).
# label=disable: com SELinux, sem isso o contêiner não lê o .git, e o rótulo z
# mudaria o repositório do usuário. Zero commits lidos também é falha.
gitdir="$(cd "$raiz" && cd "$(git rev-parse --git-common-dir)" && pwd)"
if docker run --rm --network none --security-opt label=disable \
  -v "$gitdir:/repo/.git:ro" "$GITLEAKS_IMAGE" \
  git --redact --no-banner --no-color /repo >"$tmp/gitleaks.log" 2>&1 &&
  ! grep -qE '(^| )0 commits scanned' "$tmp/gitleaks.log"; then
  resultado ok "sem segredos no histórico"
else
  resultado FALHA "gitleaks"
  tail -20 "$tmp/gitleaks.log" | cut -c1-80
fi

# 3. Cada pasta sobe sozinha.
mkdir "$tmp/repo"
(cd "$raiz" && tar -cf - aulas compartilhado .env.example) | tar -xf - -C "$tmp/repo"
{
  printf 'LITELLM_MASTER_KEY=sk-%s\n' "$(openssl rand -hex 32)"
  printf 'LITELLM_SALT_KEY=%s\n' "$(openssl rand -hex 32)"
  printf 'POSTGRES_PASSWORD=%s\n' "$(openssl rand -hex 24)"
} >"$tmp/repo/.env"

# Variáveis do seu shell não podem passar por cima do .env descartável.
for var in $(sed -nE 's/^#? *([A-Z_][A-Z0-9_]*)=.*/\1/p' "$raiz/.env.example"); do
  unset "$var"
done

if [ "$#" -eq 0 ]; then
  set -- "$raiz"/aulas/*/
fi

for arg in "$@"; do
  nome="$(basename "$arg")"
  pasta_atual="$tmp/repo/aulas/$nome"
  if [ ! -d "$pasta_atual" ]; then
    resultado FALHA "$nome: pasta não existe"
    continue
  fi
  log="$tmp/$nome.log"
  ok=1
  if [ -f "$pasta_atual/compose.yaml" ]; then
    projeto="validar-$(printf '%s' "$nome" | tr '[:upper:].' '[:lower:]-')"
    # --build: uma imagem própria que sobrou de outra execução não pode valer.
    (cd "$pasta_atual" && docker compose -p "$projeto" up -d --build --wait --wait-timeout "$ESPERA") \
      >"$log" 2>&1 || ok=0
  elif [ ! -f "$pasta_atual/verificar.sh" ]; then
    resultado FALHA "$nome: sem compose.yaml nem verificar.sh"
    continue
  fi
  if [ "$ok" = 1 ] && [ -f "$pasta_atual/verificar.sh" ]; then
    (cd "$pasta_atual" && PROJETO="$projeto" bash verificar.sh) >>"$log" 2>&1 || ok=0
  fi
  if [ "$ok" = 1 ]; then
    resultado ok "$nome"
  else
    resultado FALHA "$nome"
    tail -15 "$log" | cut -c1-80
    if [ -n "$projeto" ]; then
      (cd "$pasta_atual" && docker compose -p "$projeto" logs --no-color --tail 20) | cut -c1-80 || true
    fi
  fi
  derrubar
done

echo "--"
echo "$((total - falhas)) de $total verificações passaram"
[ "$falhas" -eq 0 ]
