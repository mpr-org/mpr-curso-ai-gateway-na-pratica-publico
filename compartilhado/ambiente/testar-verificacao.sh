#!/usr/bin/env bash
# Testa o verificar-ambiente.sh numa cópia temporária, com docker, git, openssl e
# df de mentira. Não precisa de Docker e não toca no .env.
# Uso: bash compartilhado/ambiente/testar-verificacao.sh
set -u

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
      *ServerVersion*) echo 29.0.0 ;;
      *NCPU*) echo "${F_CPUS:-8} ${F_MEM:-8160000000}" ;;
      *SecurityOptions*) echo "${F_SEGURANCA:-[\"name=seccomp,profile=builtin\"]}" ;;
      *DockerRootDir*) echo /nao/existe ;;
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
echo "disco 999999999 1 ${F_LIVRE:-100000000} 1% /"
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
esperar "SELinux no Fedora" 0 "AVISO  SELinux ativo"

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
esperar "CRLF e variável repetida" 0 "(CRLF)" "vale a última): OPENAI_API_KEY"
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
esperar "variáveis do shell" 0 "por cima do .env: OPENAI_API_KEY SIMULADO_TAXA_500"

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
