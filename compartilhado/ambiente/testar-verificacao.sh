#!/usr/bin/env bash
# Testa o verificar-ambiente.sh numa cópia temporária, com docker, git, openssl e
# df de mentira. Não precisa de Docker e não toca no .env.
# Uso: bash compartilhado/ambiente/testar-verificacao.sh
set -u
unset CDPATH

origem="$(cd "$(dirname "$0")/../.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

mkdir -p "$tmp/compartilhado" "$tmp/bin" "$tmp/casos"
cp -R "$origem/compartilhado/ambiente" "$tmp/compartilhado/"
cp "$origem/.env.example" "$tmp/"
script="$tmp/compartilhado/ambiente/verificar-ambiente.sh"
env_teste="$tmp/.env"

# PATH fechado: só o necessário, para o docker de verdade nunca ser chamado.
for cmd in bash env dirname uname sed head tail tr grep stat awk sort uniq cut cat printenv; do
  ln -s "$(command -v "$cmd")" "$tmp/bin/$cmd"
done

cat >"$tmp/bin/docker" <<'EOF'
#!/usr/bin/env bash
case "$*" in
  --version) echo "${F_CLI:-Docker version 29.0.0}" ;;
  "compose version --short")
    [ "${F_COMPOSE-2.30.0}" != "" ] || exit 1
    echo "${F_COMPOSE-2.30.0}" ;;
  info*)
    if [ -n "${F_ERRO:-}" ]; then echo "$F_ERRO" >&2; exit 1; fi
    case "$*" in
      *ServerVersion*) echo "${F_ENGINE:-29.0.0}" ;;
      *NCPU*) echo "${F_CPUS:-8} ${F_MEM:-8160000000}" ;;
      *SecurityOptions*) echo "${F_SEGURANCA:-[\"name=seccomp,profile=builtin\"]}" ;;
      *DockerRootDir*) echo "${F_RAIZ:-/nao/existe}" ;;
      *DriverStatus*) echo "${F_DRIVER:-[[Backing Filesystem extfs]]}" ;;
    esac ;;
  ps*) [ -z "${F_PS:-}" ] || echo "$F_PS" ;;
  *) echo "comando inesperado: docker $*" >&2; exit 99 ;;
esac
EOF
cat >"$tmp/bin/git" <<'EOF'
#!/usr/bin/env bash
case "$*" in
  *rev-parse*) echo true ;;
  *check-ignore*) exit "${F_NAO_IGNORADO:-0}" ;;
esac
EOF
cat >"$tmp/bin/df" <<'EOF'
#!/usr/bin/env bash
echo "Filesystem 1024-blocks Used Available Capacity Mounted"
livre="${F_LIVRE:-100000000}"
# O último argumento é o caminho medido.
[ "${!#}" != "${F_RAIZ:-}" ] || livre="${F_LIVRE_RAIZ:-$livre}"
[ "${!#}" != "${AMBIENTE_CONTAINERD:-}" ] || livre="${F_LIVRE_CTD:-$livre}"
echo "disco 999999999 1 $livre 1% /"
EOF
printf '#!/usr/bin/env bash\nexit 0\n' >"$tmp/bin/openssl"
chmod +x "$tmp/bin/docker" "$tmp/bin/git" "$tmp/bin/df" "$tmp/bin/openssl"

for so in ubuntu debian rhel fedora centos alpine; do
  printf 'ID=%s\nPRETTY_NAME="%s de teste"\n' "$so" "$so" >"$tmp/casos/$so"
done
printf 'ID="rocky"\nID_LIKE="rhel centos fedora"\nPRETTY_NAME="Rocky de teste"\n' >"$tmp/casos/rocky"
echo "Linux version 6.0.0-generic" >"$tmp/casos/linux"
echo "Linux version 5.15.0-microsoft-standard-WSL2" >"$tmp/casos/wsl"

# Valores sintéticos com uma marca que nunca pode aparecer na saída.
MARCA=NAOMOSTRAR
chave="sk-$MARCA$MARCA$MARCA$MARCA"
salt="$MARCA$MARCA$MARCA$MARCA"
senha="$MARCA$MARCA"

env_bom() {
  rm -f "$env_teste"
  {
    echo "LITELLM_MASTER_KEY=$chave"
    echo "LITELLM_SALT_KEY=$salt"
    echo "POSTGRES_PASSWORD=$senha"
    echo "OPENAI_API_KEY=$MARCA-openai"
    echo "ANTHROPIC_API_KEY="
  } >"$env_teste"
  chmod 600 "$env_teste"
}

falhas=0
total=0
resultado() { # situação, nome
  total=$((total + 1))
  [ "$1" = ok ] || falhas=$((falhas + 1))
  printf '%-6s %s\n' "$1" "$2"
}

# Roda o verificador com ambiente limpo.
# Uso: rodar uname distro proc [VAR=valor ...]
rodar() {
  local nucleo="$1" distro="$2" proc="$3"
  shift 3
  saida="$(env -i PATH="$tmp/bin" HOME="$tmp" \
    AMBIENTE_UNAME="$nucleo" AMBIENTE_OS_RELEASE="$tmp/casos/$distro" \
    AMBIENTE_PROC_VERSION="$tmp/casos/$proc" AMBIENTE_PORTA_OCUPADA=0 \
    "$@" "$tmp/bin/bash" "$script" 2>&1)"
  status=$?
  printf '%s\n' "$saida" >>"$tmp/todas-as-saidas"
}
mac() { rodar Darwin ubuntu linux "$@"; }
ubuntu() { rodar Linux ubuntu linux "$@"; }
fedora() { rodar Linux fedora linux "$@"; }
wsl() { rodar Linux ubuntu wsl "$@"; }

# Uso: esperar nome status trecho [trecho ...]; trecho com "!" na frente não pode aparecer.
esperar() {
  local nome="$1" codigo="$2" trecho erro=""
  shift 2
  [ "$status" = "$codigo" ] || erro="status $status, esperado $codigo"
  for trecho in "$@"; do
    case "$trecho" in
      !*) case "$saida" in *"${trecho#!}"*) erro="$erro; apareceu '${trecho#!}'" ;; esac ;;
      *) case "$saida" in *"$trecho"*) ;; *) erro="$erro; faltou '$trecho'" ;; esac ;;
    esac
  done
  if [ -z "$erro" ]; then
    resultado ok "$nome"
  else
    resultado FALHA "$nome: $erro"
    printf '%s\n' "$saida" | sed 's/^/         | /'
  fi
}

env_bom

# Sistemas
mac
esperar "macOS" 0 "ok     sistema: macOS" "nenhuma falha e 0 aviso(s)" "!AVISO" \
  "OPENAI_API_KEY: preenchida" "ANTHROPIC_API_KEY: vazia" "DEEPSEEK_API_KEY: vazia"

# Caminho relativo a partir da raiz, com e sem CDPATH exportada.
absoluto="$script" pasta="$PWD"
cd "$tmp" && script=compartilhado/ambiente/verificar-ambiente.sh
mac
esperar "chamada relativa a partir da raiz" 0 "ok     .env existe"
mac CDPATH=.
esperar "CDPATH exportada" 0 "ok     .env existe"
script="$absoluto"
cd "$pasta" || exit
for so in ubuntu debian rhel fedora centos; do
  rodar Linux "$so" linux
  esperar "$so" 0 "ok     sistema: $so de teste" "nenhuma falha"
done
rodar Linux rocky linux
esperar "rocky, derivada" 0 "AVISO  sistema: Rocky de teste, derivada" "nenhuma falha"
rodar Linux alpine linux
esperar "alpine não suportado" 2 "FALHA  sistema não suportado" "!docker"
wsl
esperar "WSL2" 0 "no WSL2" "nenhuma falha"
rodar MINGW64_NT-10.0 ubuntu linux
esperar "MINGW" 2 "sistema não suportado: Windows" "WSL2" "!docker"

# Ferramentas
for cmd in git openssl docker; do
  mv "$tmp/bin/$cmd" "$tmp/guardado"
  ubuntu
  esperar "sem $cmd" 1 "FALHA  $cmd não encontrado"
  mv "$tmp/guardado" "$tmp/bin/$cmd"
done
mac F_ERRO="Cannot connect to the Docker daemon"
esperar "macOS com Docker fechado" 1 "não foi possível falar" "Abra o Docker Desktop" "!systemctl"
ubuntu F_ERRO="permission denied while trying to connect to the Docker daemon socket"
esperar "Linux sem permissão no socket" 1 "usermod -aG docker" "acesso de root" "!systemctl"
ubuntu F_ERRO="Cannot connect to the Docker daemon"
esperar "Linux com serviço parado" 1 "sudo systemctl start docker" "!usermod"
wsl F_ERRO="Cannot connect to the Docker daemon"
esperar "WSL2 sem Docker" 1 "WSL Integration"
ubuntu F_COMPOSE=
esperar "sem plugin compose no Ubuntu" 1 "plugin 'docker compose' não encontrado" "apt-get install docker-compose-plugin"
fedora F_COMPOSE=
esperar "sem plugin compose no Fedora" 1 "dnf install docker-compose-plugin"
ubuntu F_COMPOSE=2.26.1
esperar "Compose antigo" 1 "Docker Compose 2.26.1: use 2.27.0"
ubuntu F_COMPOSE=v2.27.0
esperar "Compose mínimo com v" 0 "ok     Docker Compose 2.27.0"
ubuntu F_COMPOSE=5.7.0
esperar "Compose 5" 0 "ok     Docker Compose 5.7.0"
fedora F_CLI="podman version 5.0.0"
esperar "Podman" 1 "é o Podman" "!Docker em execução"
fedora F_SEGURANCA='["name=selinux"]'
esperar "SELinux no Fedora: os volumes já têm o rótulo z" 0 "!SELinux" "0 aviso(s)"

# Versão do Docker Engine
ubuntu F_ENGINE=27.5.1
esperar "Engine 27" 0 "AVISO  Docker Engine 27.5.1: use 28.0.0 ou mais novo" \
  "rede local" "https://docs.docker.com/engine/network/port-publishing/" "1 aviso(s)"
ubuntu F_ENGINE=28.0.0
esperar "Engine 28" 0 "ok     Docker em execução (versão 28.0.0)" "!AVISO"
ubuntu F_ENGINE=27.5.1
esperar "Engine 27: mostra como atualizar" 0 "https://docs.docker.com/engine/install/"
# 28.2.0 a 28.3.2: um reload do firewalld reabre portas de localhost (CVE-2025-54388).
for v in 28.2.0 28.3.2 28.2.2+dfsg1; do
  fedora F_ENGINE="$v"
  esperar "Engine $v: firewalld" 0 "AVISO  Docker Engine $v: use 28.3.3 ou mais novo" \
    "firewalld" "GHSA-x4rx-4gw3-53p4" "1 aviso(s)"
done
for v in 28.1.1 28.3.3 29.0.0; do
  fedora F_ENGINE="$v"
  esperar "Engine $v: sem aviso" 0 "nenhuma falha e 0 aviso(s)" "!GHSA"
done

# Disco no Linux: mede o DockerRootDir mesmo sem permissão de leitura.
mkdir "$tmp/raiz-docker"
# Como root (contêineres da matriz), o chmod não tira a leitura e este caso
# não pega a regressão; quem pega é a execução como usuário comum.
chmod 000 "$tmp/raiz-docker"
ubuntu F_RAIZ="$tmp/raiz-docker" F_LIVRE_RAIZ=5000000
esperar "DockerRootDir sem leitura" 0 "AVISO  disco livre: 5 GB"
chmod 700 "$tmp/raiz-docker"
ubuntu F_RAIZ=/nao/existe F_LIVRE_RAIZ=5000000
esperar "DockerRootDir inexistente" 0 "ok     disco livre: 102 GB"

# Com o image store do containerd, as imagens ficam fora do DockerRootDir:
# vale o menor espaço entre as duas pastas.
mkdir "$tmp/containerd"
ctd='[[driver-type io.containerd.snapshotter.v1]]'
ubuntu F_RAIZ="$tmp/raiz-docker" AMBIENTE_CONTAINERD="$tmp/containerd" \
  F_DRIVER="$ctd" F_LIVRE_CTD=5000000
esperar "imagens no containerd, disco pequeno" 0 "AVISO  disco livre: 5 GB"
ubuntu F_RAIZ="$tmp/raiz-docker" AMBIENTE_CONTAINERD="$tmp/containerd" \
  F_DRIVER="$ctd" F_LIVRE_RAIZ=5000000
esperar "containerd folgado, volumes em disco pequeno" 0 "AVISO  disco livre: 5 GB"
ubuntu F_RAIZ="$tmp/raiz-docker" AMBIENTE_CONTAINERD="$tmp/containerd" \
  F_LIVRE_CTD=5000000
esperar "image store clássico ignora o containerd" 0 "ok     disco livre: 102 GB"

# Comandos do Compose: dizem onde rodar e o que apagam
env_bom
printf 'POSTGRES_PASSWORD=%s@\n' "$senha" >>"$env_teste"
mac
esperar "down -v avisa e diz a pasta" 1 "na pasta da aula" "APAGA OS DADOS" "docker compose down -v"
env_bom

# Mensagens que só aparecem em outras combinações (entram na conferência de largura)
mv "$tmp/bin/docker" "$tmp/guardado"
mac
esperar "macOS sem docker" 1 "mac-install"
wsl
esperar "WSL2 sem docker" 1 "WSL Integration"
mv "$tmp/guardado" "$tmp/bin/docker"
mac F_COMPOSE=
esperar "macOS sem plugin compose" 1 "Atualize o Docker Desktop"
wsl F_CPUS=2
esperar "WSL2 com poucos núcleos" 0 ".wslconfig"
mac F_CPUS=2
esperar "macOS com poucos núcleos" 0 "Settings > Resources"

# Máquina
mac F_CPUS=2 F_MEM=6200000000 F_LIVRE=5000000
esperar "máquina abaixo do sugerido" 0 "AVISO  núcleos" "AVISO  memória" "AVISO  disco livre" "3 aviso(s)"

# Porta
ubuntu F_PS="acme-ai-gateway|acme-ai-gateway-litellm-1" AMBIENTE_PORTA_OCUPADA=1
esperar "porta do próprio laboratório" 0 "ok     porta 4000 em uso pelo próprio"
ubuntu F_PS="outro|outro-web-1" AMBIENTE_PORTA_OCUPADA=1
esperar "porta de outro contêiner" 1 "outro contêiner: outro-web-1"
ubuntu AMBIENTE_PORTA_OCUPADA=1
esperar "porta de outro programa" 1 "em uso por outro programa"

# .env
rm -f "$env_teste"
mac
esperar "sem .env" 1 "FALHA  .env não existe" "preparar.sh"
env_bom
mac F_NAO_IGNORADO=1
esperar ".env não ignorado" 1 "FALHA  .env não está ignorado"
chmod 644 "$env_teste"
mac
esperar "permissão 644" 0 "AVISO  permissão do .env: 644"
env_bom
printf 'OPENAI_API_KEY=%s\r\n' "$MARCA" >>"$env_teste"
mac
esperar "CRLF e variável repetida" 0 "(CRLF)" "variável repetida no .env (vale a última):" \
  "       OPENAI_API_KEY"
env_bom
printf 'LITELLM_MASTER_KEY=%s\nPOSTGRES_PASSWORD=%s@/:\nLITELLM_SALT_KEY=\n' "$salt" "$senha" >>"$env_teste"
mac
esperar "formatos inválidos" 1 "precisa começar com sk-" "quebram a URL" "LITELLM_SALT_KEY vazia"
env_bom
printf 'LITELLM_MASTER_KEY=sk-%s\n' "$MARCA" >>"$env_teste"
mac
esperar "chave mestra curta" 0 "AVISO  LITELLM_MASTER_KEY curta"
env_bom
printf 'LITELLM_SALT_KEY=<%s>\nPOSTGRES_PASSWORD=troque-%s\n' "$MARCA" "$MARCA" >>"$env_teste"
mac
esperar "valores de exemplo" 1 "LITELLM_SALT_KEY ainda tem um valor de exemplo" \
  "POSTGRES_PASSWORD ainda tem um valor de exemplo"

# Shell
env_bom
mac OPENAI_API_KEY="$MARCA" SIMULADO_TAXA_500=1
esperar "variáveis do shell" 0 "passam por cima do .env" \
  "       unset OPENAI_API_KEY" "       unset SIMULADO_TAXA_500"

# Largura: até 80 colunas. Conta caracteres, não bytes: tira os bytes de
# continuação do UTF-8 antes de medir (vale em qualquer awk, inclusive busybox).
largas() { LC_ALL=C tr -d '\200-\277' <"$1" | LC_ALL=C awk 'length > 80'; }
env_bom
for sistema in mac ubuntu wsl; do
  : >"$tmp/feliz"
  "$sistema"
  printf '%s\n' "$saida" >"$tmp/feliz"
  if [ "$status" = 0 ] && [ -z "$(largas "$tmp/feliz")" ]; then
    resultado ok "caminho feliz em até 80 colunas ($sistema)"
  else
    resultado FALHA "caminho feliz acima de 80 colunas ($sistema)"
    largas "$tmp/feliz" | sed 's/^/         | /'
  fi
done
if [ -z "$(largas "$tmp/todas-as-saidas")" ]; then
  resultado ok "nenhuma mensagem acima de 80 colunas"
else
  resultado FALHA "mensagens acima de 80 colunas"
  largas "$tmp/todas-as-saidas" | sort -u | sed 's/^/         | /'
fi

# Segredos e somente leitura
if grep -q "$MARCA" "$tmp/todas-as-saidas"; then
  resultado FALHA "valor do .env apareceu na saída"
else
  resultado ok "nenhum valor aparece na saída"
fi
antes="$(cat "$env_teste"; ls -lR "$tmp/compartilhado" "$tmp"/.env*)"
mac
if [ "$antes" = "$(cat "$env_teste"; ls -lR "$tmp/compartilhado" "$tmp"/.env*)" ]; then
  resultado ok "o verificador não altera arquivos"
else
  resultado FALHA "o verificador alterou arquivos"
fi

echo "--"
echo "$((total - falhas)) de $total testes passaram"
[ "$falhas" -eq 0 ]
