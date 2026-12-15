# Base dos scripts de ambiente: sistema, resultados e leitura do .env.
# Carregado por preparar.sh e verificar-ambiente.sh; não rode direto.
# Precisa funcionar no bash 3.2 do macOS.

# Com CDPATH exportada, o cd escreve o caminho na tela e estraga o DIR_LOCAL.
unset CDPATH
DIR_LOCAL="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
ARQUIVO_ENV="$DIR_LOCAL/.env"
ARQUIVO_EXEMPLO="$DIR_LOCAL/.env.example"
VOLUME_BANCO="acme-ai-gateway_pgdata"
PROJETO_LAB="acme-ai-gateway"

FALHAS=0
AVISOS=0
ok()    { printf 'ok     %s\n' "$*"; }
aviso() { AVISOS=$((AVISOS + 1)); printf 'AVISO  %s\n' "$*"; }
falha() { FALHAS=$((FALHAS + 1)); printf 'FALHA  %s\n' "$*"; }
dica()  { printf '       %s\n' "$*"; }

# Campo do /etc/os-release, sem executar o arquivo.
_campo_os() { # campo, arquivo
  # Sem o arquivo, devolve vazio em vez de derrubar quem usa `set -e`.
  { LC_ALL=C sed -n "s/^$1=//p" "$2" 2>/dev/null || true; } | head -1 | LC_ALL=C tr -d "\"'\r"
}

# Define:
#   SISTEMA  macos | debian | rhel | windows | outro
#   SUPORTE  suportado | melhor-esforco | nao-suportado
#   WSL      0 | 1
#   SISTEMA_ID e SISTEMA_NOME, para as mensagens
# As variáveis AMBIENTE_* existem só para os testes simularem outro sistema.
detectar_sistema() {
  local nucleo os_release proc_version ids
  nucleo="${AMBIENTE_UNAME:-$(uname -s)}"
  os_release="${AMBIENTE_OS_RELEASE:-/etc/os-release}"
  proc_version="${AMBIENTE_PROC_VERSION:-/proc/version}"
  SISTEMA=outro SUPORTE=nao-suportado WSL=0 SISTEMA_ID="$nucleo" SISTEMA_NOME="$nucleo"

  case "$nucleo" in
    Darwin)
      SISTEMA=macos SUPORTE=suportado SISTEMA_ID=macos
      SISTEMA_NOME="macOS $(sw_vers -productVersion 2>/dev/null || true)"
      ;;
    Linux)
      SISTEMA_ID="$(_campo_os ID "$os_release")"
      SISTEMA_NOME="$(_campo_os PRETTY_NAME "$os_release")"
      SISTEMA_ID="${SISTEMA_ID:-linux}"
      SISTEMA_NOME="${SISTEMA_NOME:-Linux}"
      case "$SISTEMA_ID" in
        ubuntu | debian) SISTEMA=debian SUPORTE=suportado ;;
        rhel | fedora | centos) SISTEMA=rhel SUPORTE=suportado ;;
        *)
          ids=" $(_campo_os ID_LIKE "$os_release") "
          case "$ids" in
            *" ubuntu "* | *" debian "*) SISTEMA=debian SUPORTE=melhor-esforco ;;
            *" rhel "* | *" fedora "* | *" centos "*) SISTEMA=rhel SUPORTE=melhor-esforco ;;
          esac
          ;;
      esac
      if grep -qi microsoft "$proc_version" 2>/dev/null; then
        WSL=1
        [ "$SUPORTE" = nao-suportado ] || SUPORTE=melhor-esforco
      fi
      ;;
    MINGW* | MSYS* | CYGWIN*)
      SISTEMA=windows SISTEMA_NOME="Windows ($nucleo)"
      ;;
  esac
}

# Mostra o sistema e encerra com status 2 se ele não for suportado.
exigir_sistema() {
  detectar_sistema
  case "$SUPORTE" in
    suportado) ok "sistema: $SISTEMA_NOME" ;;
    melhor-esforco)
      if [ "$WSL" = 1 ]; then
        aviso "sistema: $SISTEMA_NOME no WSL2 (melhor esforço, não testado)"
      else
        aviso "sistema: $SISTEMA_NOME, derivada (melhor esforço, não testado)"
      fi
      ;;
    *)
      falha "sistema não suportado: $SISTEMA_NOME"
      dica "Suportados: macOS, Ubuntu, Debian, RHEL, Fedora e CentOS."
      if [ "$SISTEMA" = windows ]; then
        dica "No Windows, use o terminal de uma distribuição Ubuntu no WSL2"
        dica "(melhor esforço)."
      fi
      exit 2
      ;;
  esac
}

# Valor de uma variável no arquivo .env, sem executar o arquivo.
# Vale a última ocorrência; remove CR, aspas em volta e comentário no fim.
# Valor só com "# texto" é mantido: o Compose também o usa como valor.
ler_env() { # nome, [arquivo]
  local valor
  # LC_ALL=C: um byte fora do UTF-8 não pode fazer um valor parecer vazio.
  valor="$(export LC_ALL=C; { sed -nE "s/^[[:space:]]*(export[[:space:]]+)?$1[[:space:]]*=//p" "${2:-$ARQUIVO_ENV}" 2>/dev/null || true; } |
    tail -1 | tr -d '\r' |
    sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//')"
  # Como o Compose: entre aspas, o # faz parte do valor; sem aspas, " #" abre comentário.
  case "$valor" in
    \"*) valor="${valor#\"}" valor="${valor%%\"*}" ;;
    \'*) valor="${valor#\'}" valor="${valor%%\'*}" ;;
    *) valor="$(printf '%s' "$valor" | LC_ALL=C sed -E 's/[[:space:]]+#.*$//')" ;;
  esac
  printf '%s' "$valor"
}

# Permissão do arquivo em octal (a opção do stat muda entre macOS e Linux).
permissao() {
  if [ "$(uname -s)" = Darwin ]; then
    stat -f '%Lp' "$1"
  else
    stat -c '%a' "$1"
  fi
}
