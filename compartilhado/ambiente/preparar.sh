#!/usr/bin/env bash
# Cria o .env e gera os segredos obrigatórios que faltam.
# Pode rodar quantas vezes quiser: valor já preenchido nunca é trocado.
# Precisa funcionar no bash 3.2 do macOS.
set +x # os segredos não podem aparecer nem com `bash -x`
set -euo pipefail
umask 077 # arquivos novos nascem só para o seu usuário
export LC_ALL=C # lê o .env byte a byte, mesmo com acento fora do UTF-8

. "$(dirname "${BASH_SOURCE[0]}")/so.sh"

abortar() { # mensagem, [dicas...]
  falha "$1"
  shift
  local texto
  for texto in "$@"; do dica "$texto"; done
  exit 1
}

# --- Conferências antes de gravar qualquer coisa ---

exigir_sistema

# Com sudo, o .env passaria a ser do root e o seu usuário não o leria mais.
if [ "$EUID" = 0 ] && [ "${SUDO_USER:-root}" != root ]; then
  abortar "não rode o preparar.sh com sudo; nada foi alterado" "Rode de novo sem sudo."
fi

if ! command -v openssl >/dev/null 2>&1; then
  extra=""
  case "$SISTEMA" in
    debian) como="sudo apt-get update && sudo apt-get install -y openssl" ;;
    rhel) como="sudo dnf install -y openssl" ;;
    *)
      como="brew install openssl"
      extra="O macOS já traz um em /usr/bin; confira o PATH."
      ;;
  esac
  abortar "openssl não encontrado" "Instale com: $como" ${extra:+"$extra"}
fi

# Gravar através de um link poderia levar os segredos para fora do .gitignore.
if [ -L "$ARQUIVO_ENV" ]; then
  abortar ".env é um link simbólico; nada foi alterado" \
    "Troque o link por um arquivo comum e rode de novo."
fi
if [ -e "$ARQUIVO_ENV" ] && [ ! -f "$ARQUIVO_ENV" ]; then
  abortar ".env existe, mas não é um arquivo; nada foi alterado"
fi

if command -v git >/dev/null 2>&1 &&
  [ "$(git -C "$DIR_LOCAL" rev-parse --is-inside-work-tree 2>/dev/null || true)" = true ] &&
  ! git -C "$DIR_LOCAL" check-ignore -q .env; then
  abortar "o Git não ignora o .env; nada foi gravado" \
    "Confira se o .gitignore tem a linha .env" \
    "e se o arquivo não foi adicionado ao Git."
fi

# --- Leitura (o .env nunca é executado) ---

origem="$ARQUIVO_ENV" criar=0
if [ ! -f "$ARQUIVO_ENV" ]; then origem="$ARQUIVO_EXEMPLO" criar=1; fi
[ -r "$origem" ] || abortar "não consigo ler $origem" \
  "Se ele foi criado com sudo: sudo chown \"\$USER\" .env"

linhas=() total=0
while IFS= read -r linha || [ -n "$linha" ]; do
  linhas[total]="$linha"
  total=$((total + 1))
done <"$origem"

# Arquivo salvo no Windows: as linhas novas também terminam em CR.
cr=""
case "${linhas[0]-}" in *$'\r') cr=$'\r' ;; esac

# Troca a última ocorrência da variável (é a que vale) ou acrescenta no fim.
# Usa só comandos internos do bash: o segredo não aparece na lista de processos.
definir() { # nome, valor
  local i alvo="$total" vezes=0 fim="$cr"
  local padrao="^[[:space:]]*(export[[:space:]]+)?$1[[:space:]]*="
  for ((i = 0; i < total; i++)); do
    if [[ ${linhas[i]} =~ $padrao ]]; then
      alvo=$i
      vezes=$((vezes + 1))
    fi
  done
  if [ "$alvo" = "$total" ]; then
    total=$((total + 1))
  else
    case "${linhas[alvo]}" in *$'\r') fim=$'\r' ;; *) fim="" ;; esac
  fi
  if [ "$vezes" -gt 1 ]; then
    aviso "$1 aparece $vezes vezes no .env; vale a última."
    dica "Apague as repetidas."
  fi
  linhas[alvo]="$1=$2$fim"
}

# --- Banco existente: senha e salt novos não abririam os dados antigos ---

banco_vazias=""
for nome in POSTGRES_PASSWORD LITELLM_SALT_KEY; do
  valor="$(ler_env "$nome" "$origem")"
  [ -n "$valor" ] || banco_vazias="$banco_vazias $nome"
done

bloqueado=0
if [ -n "$banco_vazias" ]; then
  if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
    if docker volume inspect "$VOLUME_BANCO" >/dev/null 2>&1; then bloqueado=1; fi
  else
    aviso "Docker indisponível: não conferi se já existe um banco do laboratório"
    dica "Gero o que falta assim mesmo. Se você já subiu o laboratório antes,"
    dica "valores novos não abrem o banco antigo. Nesse caso, inicie o Docker e"
    dica "recupere os valores antigos no .env ou apague o banco (PERDE OS DADOS),"
    dica "rodando numa pasta de aula:"
    dica "  docker compose down -v"
  fi
fi

# --- Geração do que falta ---

gerados=""
for nome in LITELLM_MASTER_KEY LITELLM_SALT_KEY POSTGRES_PASSWORD GRAFANA_ADMIN_PASSWORD; do
  valor="$(ler_env "$nome" "$origem")"
  [ -z "$valor" ] || continue
  if [ "$bloqueado" = 1 ]; then
    case "$nome" in LITELLM_SALT_KEY | POSTGRES_PASSWORD) continue ;; esac
  fi
  case "$nome" in
    LITELLM_MASTER_KEY) valor="sk-$(openssl rand -hex 32)" ;;
    LITELLM_SALT_KEY) valor="$(openssl rand -hex 32)" ;;
    POSTGRES_PASSWORD | GRAFANA_ADMIN_PASSWORD) valor="$(openssl rand -hex 24)" ;;
  esac
  definir "$nome" "$valor"
  gerados="$gerados $nome"
done
unset valor

# --- Gravação atômica: arquivo temporário e depois mv ---

tmp=""
trap 'if [ -n "$tmp" ]; then rm -f "$tmp"; fi' EXIT
trap 'exit 130' HUP INT TERM

if [ "$criar" = 1 ] || [ -n "$gerados" ]; then
  tmp="$(mktemp "$ARQUIVO_ENV.XXXXXX")" # o .gitignore cobre .env.*
  for ((i = 0; i < total; i++)); do printf '%s\n' "${linhas[i]}"; done >"$tmp"
  mv -f "$tmp" "$ARQUIVO_ENV"
  tmp=""
fi

# --- Resultado (só nomes, nunca valores) ---

if [ "$criar" = 1 ]; then ok ".env criado a partir do .env.example"; fi
if [ -n "$gerados" ]; then
  ok "gerado no .env:"
  for nome in $gerados; do dica "$nome"; done
elif [ "$bloqueado" = 0 ]; then
  ok "nada a gerar: as variáveis obrigatórias já estão preenchidas"
fi

chmod 600 "$ARQUIVO_ENV" 2>/dev/null || true
if [ "$(permissao "$ARQUIVO_ENV")" = 600 ]; then
  ok "permissão do .env: 600 (só o seu usuário lê e grava)"
else
  aviso "não consegui aplicar a permissão 600 no .env"
  if [ "$WSL" = 1 ]; then
    dica "No WSL, clone o repositório na sua pasta do Linux (~), não em /mnt/c."
  else
    dica "Este sistema de arquivos não aceita a permissão;"
    dica "outros usuários podem ler o arquivo."
  fi
fi

if [ "$bloqueado" = 1 ]; then
  # Sem valores provisórios, o próprio `docker compose down` falharia.
  abortar "já existe um banco ($VOLUME_BANCO)" \
    "Vazio no .env:$banco_vazias" \
    "Não gerei esses valores: os novos não abririam o banco antigo. Escolha:" \
    "1. Recupere os valores antigos no .env e rode este script de novo." \
    "2. Apague você mesmo o banco (PERDE OS DADOS). Numa pasta de aula, rode:" \
    "   POSTGRES_PASSWORD=x LITELLM_SALT_KEY=x docker compose down -v" \
    "   Depois, rode este script de novo."
fi

echo
echo "As chaves de provedores são opcionais: edite o .env à mão (aulas 2.7 a 2.9)."
echo
echo "Para copiar a chave mestra (senha do usuário admin) sem mostrá-la na tela,"
echo "na raiz do repositório:"
comando="sed -n 's/^LITELLM_MASTER_KEY=//p' .env | tr -d '\\r\\n' |"
if [ "$SISTEMA" = macos ]; then
  printf '  %s pbcopy\n' "$comando"
elif [ "$WSL" = 1 ]; then
  printf '  %s clip.exe\n' "$comando"
else
  # A linha que termina em | continua na de baixo: dá para colar as duas.
  printf '  %s\n    xclip -selection clipboard\n' "$comando"
  echo "  No Wayland, troque xclip -selection clipboard por wl-copy."
fi
echo
echo "Próximo passo, na raiz do repositório:"
echo "  compartilhado/ambiente/verificar-ambiente.sh"
