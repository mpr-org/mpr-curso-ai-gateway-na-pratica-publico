#!/usr/bin/env bash
# Confere se a máquina está pronta para o laboratório.
# Só lê: não usa a rede externa, não cria nada no Docker e nunca mostra valores do .env.
# Uso: compartilhado/ambiente/verificar-ambiente.sh
# Saída: 0 sem falhas, 1 com alguma FALHA, 2 em sistema não suportado.
# Precisa funcionar no bash 3.2 do macOS.
set +x # um `bash -x` mostraria os segredos
set -u
export LC_ALL=C

# shellcheck source=so.sh
. "$(dirname "$0")/so.sh"

COMPOSE_MINIMO=2.27.0
# Antes da 28, porta publicada em 127.0.0.1 pode ser acessada pela rede local.
ENGINE_MINIMO=28
PORTA=4000
# Mínimos da máquina (ver README; medidas na observabilidade).
CPUS_MINIMO=4
# 8 GB configurados no Docker aparecem como cerca de 7,6 GiB: o corte é 7 GiB.
MEMORIA_MINIMA=$((7 * 1024 * 1024 * 1024))
DISCO_MINIMO_KB=$((20 * 1000 * 1000 * 1000 / 1024))
PREPARAR=compartilhado/ambiente/preparar.sh

DOCKER_OK=0

dica_wsl() {
  [ "$WSL" = 1 ] || return 0
  dica "No WSL2: no Docker Desktop, ative a distribuição em"
  dica "Settings > Resources > WSL Integration."
  dica "https://docs.docker.com/desktop/features/wsl/"
}

dica_instalar_docker() {
  if [ "$SISTEMA" = macos ]; then
    dica "Instale o Docker Desktop:"
    dica "https://docs.docker.com/desktop/setup/install/mac-install/"
  elif [ "$WSL" = 1 ]; then
    dica_wsl
  else
    dica "Instale o Docker Engine: https://docs.docker.com/engine/install/"
  fi
}

dica_daemon() { # mensagem de erro do docker info
  if [ "$SISTEMA" = macos ]; then
    dica "Abra o Docker Desktop, espere ele terminar de iniciar e rode de novo."
    return
  fi
  case "$1" in
    *"permission denied while trying to connect"*)
      dica "Sem permissão no socket do Docker. Entre no grupo docker,"
      dica "saia da sessão e entre de novo:"
      dica "  sudo usermod -aG docker \$USER"
      dica "Atenção: quem está no grupo docker tem, na prática, acesso de root."
      dica "https://docs.docker.com/engine/install/linux-postinstall/"
      ;;
    *)
      dica "Se o serviço estiver parado: sudo systemctl start docker"
      ;;
  esac
  dica_wsl
}

dica_compose() {
  case "$SISTEMA" in
    macos) dica "Atualize o Docker Desktop, que já traz o Compose." ;;
    debian)
      dica "sudo apt-get update && sudo apt-get install docker-compose-plugin"
      dica "Se você usa o pacote docker.io da distribuição,"
      dica "o plugin é o docker-compose-v2."
      ;;
    rhel) dica "sudo dnf install docker-compose-plugin" ;;
  esac
  if [ "$SISTEMA" != macos ]; then
    dica "O pacote vem do repositório do Docker:"
    dica "https://docs.docker.com/compose/install/linux/"
    dica_wsl
  fi
}

conferir_ferramentas() {
  local ferramenta erro versao
  for ferramenta in git openssl; do
    if command -v "$ferramenta" >/dev/null 2>&1; then
      ok "$ferramenta"
    else
      falha "$ferramenta não encontrado"
      case "$SISTEMA" in
        macos) [ "$ferramenta" = git ] && dica "xcode-select --install" ;;
        debian) dica "sudo apt-get update && sudo apt-get install $ferramenta" ;;
        rhel) dica "sudo dnf install $ferramenta" ;;
      esac
    fi
  done

  if ! command -v docker >/dev/null 2>&1; then
    falha "docker não encontrado"
    dica_instalar_docker
    return
  fi
  if docker --version 2>&1 | grep -qi podman; then
    falha "o comando docker é o Podman, que o curso não suporta"
    dica "Remova o podman-docker e instale o Docker Engine:"
    dica "https://docs.docker.com/engine/install/"
    return
  fi
  ok "docker (linha de comando)"

  if erro="$(docker info --format '{{.ServerVersion}}' 2>&1)" &&
    printf '%s' "$erro" | grep -qE '^[0-9]+\.'; then
    DOCKER_OK=1
    # O 2>&1 pode trazer avisos da CLI antes da versão.
    versao="$(printf '%s\n' "$erro" | grep -E -m1 '^[0-9]+\.')"
    ok "Docker em execução (versão $versao)"
    if [ "${versao%%.*}" -lt "$ENGINE_MINIMO" ]; then
      aviso "Docker Engine $versao: use $ENGINE_MINIMO.0.0 ou mais novo"
      dica "Em versões antigas, outras máquinas da mesma rede local (L2) podem"
      dica "acessar portas publicadas só em 127.0.0.1, como as do laboratório."
      dica "https://docs.docker.com/engine/network/port-publishing/"
      dica "Para atualizar: https://docs.docker.com/engine/install/"
    fi
    # CVE-2025-54388: nessas versões, um reload do firewalld desfaz o bloqueio.
    case "$versao" in
      28.2.* | 28.3.[012] | 28.3.[012][!0-9]*)
        aviso "Docker Engine $versao: use 28.3.3 ou mais novo"
        dica "Depois de um reload do firewalld, a rede local pode acessar portas"
        dica "publicadas só em 127.0.0.1, como as do laboratório."
        dica "https://github.com/moby/moby/security/advisories/GHSA-x4rx-4gw3-53p4"
        ;;
    esac
  else
    falha "não foi possível falar com o Docker"
    dica_daemon "$erro"
  fi

  if versao="$(docker compose version --short 2>/dev/null)" && [ -n "$versao" ]; then
    versao="${versao#v}"
    # Sem `sort -C`, que o busybox (Alpine) não tem: o menor dos dois é o mínimo?
    menor="$(printf '%s\n' "$COMPOSE_MINIMO" "$versao" | sort -t. -k1,1n -k2,2n -k3,3n | head -1)"
    if [ "$menor" = "$COMPOSE_MINIMO" ] || [ "$versao" = "$COMPOSE_MINIMO" ]; then
      ok "Docker Compose $versao"
    else
      falha "Docker Compose $versao: use $COMPOSE_MINIMO ou mais novo"
      dica_compose
    fi
  else
    falha "plugin 'docker compose' não encontrado"
    dica_compose
  fi
}

dica_recursos() {
  if [ "$SISTEMA" = macos ] || [ "$WSL" = 1 ]; then
    if [ "$WSL" = 1 ]; then
      dica "No WSL2, a memória e os núcleos são definidos no Windows,"
      dica "no arquivo .wslconfig."
    else
      dica "Ajuste no Docker Desktop, em:"
      dica "Settings > Resources (ou VM resources) > Advanced."
    fi
  fi
}

conferir_maquina() {
  local dados cpus memoria gib raiz alvo livre imagens="" outro
  if [ "$DOCKER_OK" = 1 ]; then
    dados="$(docker info --format '{{.NCPU}} {{.MemTotal}}' 2>/dev/null)"
    cpus="${dados%% *}"
    memoria="${dados##* }"
    case "$cpus$memoria" in
      '' | *[!0-9]*) aviso "não foi possível ler núcleos e memória do Docker" ;;
      *)
        if [ "$cpus" -ge "$CPUS_MINIMO" ]; then
          ok "núcleos para o Docker: $cpus"
        else
          aviso "núcleos para o Docker: $cpus (sugerido: $CPUS_MINIMO)"
          dica_recursos
        fi
        gib=$((memoria * 10 / 1073741824))
        gib="$((gib / 10)),$((gib % 10)) GiB"
        if [ "$memoria" -ge "$MEMORIA_MINIMA" ]; then
          ok "memória para o Docker: $gib"
        else
          aviso "memória para o Docker: $gib (sugerido: 8 GB)"
          dica_recursos
        fi
        ;;
    esac
  else
    dica "Núcleos e memória não conferidos: o Docker não respondeu."
  fi

  # No macOS o disco do Docker é um arquivo no disco da máquina.
  if [ "$SISTEMA" = macos ]; then
    alvo="${HOME:-$DIR_LOCAL}"
  else
    alvo="$DIR_LOCAL"
    if [ "$DOCKER_OK" = 1 ]; then
      raiz="$(docker info --format '{{.DockerRootDir}}' 2>/dev/null)"
      # O df não precisa ler a pasta. O -d só confirma que ela existe nesta
      # máquina: no Docker Desktop, ela fica dentro da VM.
      if [ -n "$raiz" ] && [ -d "$raiz" ]; then
        alvo="$raiz"
      fi
      # Com o image store do containerd (padrão nas instalações novas do
      # Engine 29), as imagens ficam fora do DockerRootDir. Só o caminho
      # padrão é medido: um "root" trocado no containerd não é detectado.
      # AMBIENTE_CONTAINERD só existe para os testes.
      if docker info --format '{{.DriverStatus}}' 2>/dev/null |
        grep -q io.containerd.snapshotter; then
        imagens="${AMBIENTE_CONTAINERD:-/var/lib/containerd}"
      fi
    fi
  fi
  livre="$(df -Pk "$alvo" 2>/dev/null | awk 'NR == 2 { print $4 }')"
  case "$livre" in
    '' | *[!0-9]*) aviso "não foi possível ler o espaço livre em disco" ;;
    *)
      # Vale o menor espaço entre volumes e imagens.
      if [ -n "${imagens:-}" ] && [ -d "$imagens" ]; then
        outro="$(df -Pk "$imagens" 2>/dev/null | awk 'NR == 2 { print $4 }')"
        case "$outro" in
          '' | *[!0-9]*) ;;
          *) [ "$outro" -ge "$livre" ] || livre="$outro" ;;
        esac
      fi
      if [ "$livre" -ge "$DISCO_MINIMO_KB" ]; then
        ok "disco livre: $((livre * 1024 / 1000000000)) GB"
      else
        aviso "disco livre: $((livre * 1024 / 1000000000)) GB (sugerido: 20 GB)"
      fi
      ;;
  esac
  if [ "$SISTEMA" = macos ]; then
    dica "O Docker Desktop tem um limite de disco próprio, não medido aqui."
    dica "Veja o uso com: docker system df"
  fi
}

porta_responde() {
  # AMBIENTE_PORTA_OCUPADA (0 ou 1) só existe para os testes.
  if [ -n "${AMBIENTE_PORTA_OCUPADA:-}" ]; then
    [ "$AMBIENTE_PORTA_OCUPADA" = 1 ]
  else
    # Recurso do próprio bash: dispensa lsof e ss.
    (exec 3<>"/dev/tcp/127.0.0.1/$PORTA") 2>/dev/null
  fi
}

conferir_porta() {
  local donos="" outros
  if [ "$DOCKER_OK" = 1 ]; then
    donos="$(docker ps --filter "publish=$PORTA" \
      --format '{{.Label "com.docker.compose.project"}}|{{.Names}}' 2>/dev/null)"
  fi
  if [ -n "$donos" ]; then
    outros="$(printf '%s\n' "$donos" | grep -v "^$PROJETO_LAB|" | cut -d'|' -f2 | tr '\n' ' ')"
    if [ -z "$outros" ]; then
      ok "porta $PORTA em uso pelo próprio laboratório"
    else
      falha "porta $PORTA em uso por outro contêiner: $outros"
      dica "Pare esse contêiner: docker stop <nome>"
    fi
  elif porta_responde; then
    falha "porta $PORTA em uso por outro programa"
    if [ "$SISTEMA" = macos ]; then
      dica "Para ver qual: lsof -nP -iTCP:$PORTA -sTCP:LISTEN"
    else
      dica "Para ver qual: sudo ss -ltnp 'sport = :$PORTA'"
    fi
  else
    ok "porta $PORTA livre"
  fi
}

# Valor que parece um exemplo copiado sem trocar.
parece_exemplo() {
  case "$1" in
    '#'* | *'<'* | *'>'* | *'$('* | *...* | *[Tt]roque* | *[Pp]reencha* | *[Cc]hange[Mm]e* | *xxxx* | *XXXX*) return 0 ;;
  esac
  return 1
}

# Confere uma variável obrigatória sem nunca mostrar o valor.
conferir_obrigatoria() { # nome
  local valor
  valor="$(ler_env "$1")"
  if [ -z "$valor" ]; then
    falha "$1 vazia ou ausente"
  elif parece_exemplo "$valor"; then
    falha "$1 ainda tem um valor de exemplo"
  else
    case "$1" in
      LITELLM_MASTER_KEY)
        case "$valor" in
          sk-*)
            if [ "${#valor}" -ge 35 ]; then
              ok "$1 preenchida"
            else
              aviso "$1 curta: use sk- seguido de 'openssl rand -hex 32'"
            fi
            ;;
          *) falha "$1 precisa começar com sk-" ;;
        esac
        ;;
      POSTGRES_PASSWORD)
        case "$valor" in
          *[!A-Za-z0-9._~-]*)
            falha "$1 tem caracteres que quebram a URL do banco"
            dica "Gere com: openssl rand -hex 24"
            dica "Se o banco já existe, apague-o na pasta da aula (APAGA OS DADOS):"
            dica "  docker compose down -v"
            ;;
          *) ok "$1 preenchida" ;;
        esac
        ;;
      *) ok "$1 preenchida" ;;
    esac
  fi
}

conferir_env() {
  local nome modo repetidas
  if [ ! -f "$ARQUIVO_ENV" ]; then
    falha ".env não existe"
    dica "Crie com: $PREPARAR"
    return
  fi
  ok ".env existe"
  if [ ! -r "$ARQUIVO_ENV" ]; then
    falha "seu usuário não consegue ler o .env"
    dica "Se ele foi criado com sudo: sudo chown \"\$USER\" .env"
    return
  fi

  if command -v git >/dev/null 2>&1 &&
    [ "$(git -C "$DIR_LOCAL" rev-parse --is-inside-work-tree 2>/dev/null)" = true ]; then
    if git -C "$DIR_LOCAL" check-ignore -q .env; then
      ok ".env fora do Git"
    else
      falha ".env não está ignorado pelo Git"
      dica "Confira o .gitignore. Se o arquivo já foi adicionado, rode:"
      dica "  git rm --cached .env"
    fi
  fi

  modo="$(permissao "$ARQUIVO_ENV")"
  if [ "$modo" = 600 ]; then
    ok "permissão do .env: 600"
  else
    aviso "permissão do .env: $modo (use: chmod 600 .env)"
  fi

  if grep -q "$(printf '\r')" "$ARQUIVO_ENV"; then
    aviso ".env tem fim de linha do Windows (CRLF)"
    dica "Salve o arquivo com fim de linha LF no seu editor."
  fi

  repetidas="$(sed -nE 's/^[[:space:]]*(export[[:space:]]+)?([A-Za-z_][A-Za-z0-9_]*)[[:space:]]*=.*/\2/p' "$ARQUIVO_ENV" |
    sort | uniq -d | tr '\n' ' ')"
  if [ -n "$repetidas" ]; then
    aviso "variável repetida no .env (vale a última):"
    for nome in $repetidas; do dica "$nome"; done
  fi

  for nome in LITELLM_MASTER_KEY LITELLM_SALT_KEY POSTGRES_PASSWORD; do
    conferir_obrigatoria "$nome"
  done

  for nome in OPENAI_API_KEY ANTHROPIC_API_KEY DEEPSEEK_API_KEY; do
    if [ -n "$(ler_env "$nome")" ]; then
      ok "$nome: preenchida"
    else
      ok "$nome: vazia (opcional)"
    fi
  done
}

# No Compose, a variável do shell vence a do .env.
conferir_shell() {
  local nome definidas=""
  for nome in $(sed -nE 's/^#? *([A-Z_][A-Z0-9_]*)=.*/\1/p' "$ARQUIVO_EXEMPLO"); do
    if printenv "$nome" >/dev/null 2>&1; then
      definidas="$definidas $nome"
    fi
  done
  if [ -z "$definidas" ]; then
    ok "nenhuma variável do shell passa por cima do .env"
  else
    aviso "variáveis do seu shell passam por cima do .env"
    dica "Neste terminal, rode:"
    for nome in $definidas; do dica "unset $nome"; done
  fi
}

exigir_sistema
if [ "$WSL" = 1 ]; then
  case "$DIR_LOCAL" in
    /mnt/*)
      aviso "o repositório está num disco do Windows (/mnt): o chmod 600 não vale ali"
      dica "Clone dentro do Linux, por exemplo na sua pasta pessoal (~)."
      ;;
  esac
fi
conferir_ferramentas
conferir_maquina
conferir_porta
conferir_env
conferir_shell

echo "--"
if [ "$FALHAS" -gt 0 ]; then
  echo "Ambiente com problemas: $FALHAS falha(s) e $AVISOS aviso(s)."
  exit 1
fi
echo "Ambiente pronto: nenhuma falha e $AVISOS aviso(s)."
