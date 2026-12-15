#!/usr/bin/env bash
# Roda os scripts e o Python do laboratório em contêineres de várias distros:
#   bash testar-matriz-os.sh [ubuntu ubuntu26 debian fedora rhel centos alpine]
# O macOS local é coberto pelo próprio validar-aulas.sh. Precisa do Docker.
# Cada distro instala o que falta (python3, curl, bash) e roda os testes
# com o repositório montado só para leitura.
set -uo pipefail
export LC_ALL=C
unset CDPATH

AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LOCAL_DIR="$(cd "$AQUI/../.." && pwd -P)"

imagem_de() {
  case "$1" in
    ubuntu) echo "ubuntu:24.04@sha256:562111b88caa79c71391c0c4d3c2114a7d5c35915c20561fd893cb1e07929e6b" ;;
    ubuntu26) echo "ubuntu:26.04@sha256:d66b366dac61b575bee2aef07e9c26e8070096fbe84a3d4d3eb0da069b5d76db" ;;
    debian) echo "debian:13@sha256:3cda3ca472ce45507a5109c6a3907093e24d9ae67d55954c9a07a45665dafba2" ;;
    fedora) echo "fedora:42@sha256:99e203b80b1c3d8f7e161ec10a68fd02b081ef83a3963553e513c82846b97814" ;;
    rhel) echo "registry.access.redhat.com/ubi9/ubi-minimal@sha256:5b61e076a4f213441175e0b7b48f4c0ddd574760d78fddb098c426e0417d1fe3" ;;
    centos) echo "quay.io/centos/centos:stream9@sha256:11518b98d8191980149b4dbcfa32a58d220e2aae07837cc8e4186be19cb0c0d2" ;;
    alpine) echo "alpine:3.22@sha256:49340b346798875b5592e5d420241f2f9cfba5f47e62ebb1446a1b34734e898f" ;;
    *) return 1 ;;
  esac
}

# Roda dentro do contêiner (sh puro: o Alpine e o UBI não têm bash de início).
DENTRO='
set -eu
if command -v apt-get >/dev/null 2>&1; then
  apt-get update -qq >/dev/null && apt-get install -y -qq python3 curl bash openssl >/dev/null
elif command -v dnf >/dev/null 2>&1; then
  dnf install -y -q python3 bash openssl >/dev/null 2>&1; command -v curl >/dev/null 2>&1 || dnf install -y -q curl-minimal >/dev/null 2>&1 || dnf install -y -q curl >/dev/null
elif command -v microdnf >/dev/null 2>&1; then
  microdnf install -y python3 bash openssl >/dev/null 2>&1; command -v curl >/dev/null 2>&1 || microdnf install -y curl-minimal >/dev/null 2>&1 || true
elif command -v apk >/dev/null 2>&1; then
  apk add -q python3 curl bash openssl >/dev/null
fi
export PYTHONDONTWRITEBYTECODE=1
echo "so: $(. /etc/os-release; echo "$PRETTY_NAME") | $(python3 --version 2>&1) | bash $(bash -c "echo \$BASH_VERSION")"
python3 -c "import sys; [compile(open(f).read(), f, \"exec\") for f in sys.argv[1:]]" /repo/compartilhado/simulado/servidor.py
echo "ok  python compila"
for f in $(find /repo -name "*.sh"); do bash -n "$f"; done
echo "ok  bash -n em todos os .sh"
sh /repo/compartilhado/simulado/testar-simulado.sh --local
python3 -I /repo/compartilhado/presidio/testar_cpf.py
python3 -I -c "import sys; [compile(open(f).read(), f, \"exec\") for f in sys.argv[1:]]" /repo/compartilhado/presidio/cpf.py /repo/compartilhado/presidio/gerar_cpf.py /repo/compartilhado/presidio/reconhecedor_cpf.py /repo/compartilhado/presidio/app_br.py
echo "ok  python do presidio compila e testar_cpf.py passa"
# Ferramentas de host usadas por presidio/testar-presidio.sh (o Docker Compose não roda aqui).
for t in bash curl python3 openssl tr sed head grep mktemp printf sleep; do
  command -v "$t" >/dev/null 2>&1 || { echo "falta a ferramenta de host: $t"; exit 1; }
done
echo "ok  ferramentas de host do testar-presidio.sh presentes"
bash -n /repo/compartilhado/presidio/testar-presidio.sh
python3 -I /repo/compartilhado/presidio/gerar_cpf.py 3 >/dev/null
python3 -I /repo/compartilhado/presidio/gerar_cpf.py 1 --sem-pontuacao >/dev/null
echo "ok  bash -n do testar-presidio.sh e gerar_cpf.py rodam"
# Guardrail Aurora: aurora.py roda só na imagem do LiteLLM (por digest) e o Docker Compose do
# testar-guardrail.sh não roda aqui. No host valem o shell, as ferramentas e o ajudante em Python.
for t in bash curl python3 openssl sed head grep mktemp printf sleep tr; do
  command -v "$t" >/dev/null 2>&1 || { echo "falta a ferramenta de host: $t"; exit 1; }
done
bash -n /repo/compartilhado/guardrails/testar-guardrail.sh
python3 -I /repo/compartilhado/guardrails/testar_corpo.py
echo "ok  testar-guardrail.sh: sintaxe, ferramentas de host e montar_corpo.py"
# Observabilidade: o testar-observabilidade.sh usa Docker Compose e não roda aqui. No host valem o
# shell, as ferramentas, o conferir_paineis.py e os testes sem rede dos Python.
for t in bash curl python3 openssl sed head grep awk tr cat date mktemp printf sleep; do
  command -v "$t" >/dev/null 2>&1 || { echo "falta a ferramenta de host: $t"; exit 1; }
done
bash -n /repo/compartilhado/observabilidade/testar-observabilidade.sh
python3 -I -c "import sys; [compile(open(f, encoding=\"utf-8\").read(), f, \"exec\") for f in sys.argv[1:]]" /repo/compartilhado/observabilidade/*.py
python3 -I /repo/compartilhado/observabilidade/testar_conferir.py
echo "ok  testar-observabilidade.sh: sintaxe, ferramentas de host e testar_conferir.py"
# Aplicação e agente da Acme: o Python deles roda só em imagens por digest e o testar-acme.sh usa
# Docker Compose. No host valem o shell, as ferramentas e a compilação dos .py.
for t in bash openssl sed grep mktemp tail cut sleep cp; do
  command -v "$t" >/dev/null 2>&1 || { echo "falta a ferramenta de host: $t"; exit 1; }
done
bash -n /repo/compartilhado/acme/testar-acme.sh
python3 -I -c "import sys; [compile(open(f, encoding=\"utf-8\").read(), f, \"exec\") for f in sys.argv[1:]]" /repo/compartilhado/acme/criar_times.py /repo/compartilhado/acme/atendimento/app.py /repo/compartilhado/acme/agente/agente.py /repo/compartilhado/acme/ferramentas/servidor.py
echo "ok  testar-acme.sh: sintaxe, ferramentas de host e python compila"
bash /repo/compartilhado/ambiente/testar-preparar.sh
bash /repo/compartilhado/ambiente/testar-verificacao.sh
'

testar() {
  local nome="$1" imagem saida
  imagem="$(imagem_de "$nome")" || { echo "FALHA  distro desconhecida: $nome"; return 2; }
  saida="$(mktemp)"
  # label=disable: com SELinux, lê o repositório sem mudar o rótulo dele.
  if docker run --rm --security-opt label=disable -v "$LOCAL_DIR:/repo:ro" "$imagem" sh -c "$DENTRO" >"$saida" 2>&1; then
    echo "PASS  $nome ($(grep '^so:' "$saida" | head -1))"
    rm -f "$saida"
  else
    echo "FALHA $nome (saída em $saida)"
    tail -15 "$saida"
    return 1
  fi
}

DISTROS=("$@")
[ ${#DISTROS[@]} -gt 0 ] || DISTROS=(ubuntu ubuntu26 debian fedora rhel centos alpine)

docker info >/dev/null 2>&1 || { echo "O Docker precisa estar rodando."; exit 2; }
falhas=0
pids=()
for d in "${DISTROS[@]}"; do
  testar "$d" &
  pids+=($!)
done
for p in "${pids[@]}"; do wait "$p" || falhas=$((falhas + 1)); done
[ "$falhas" -eq 0 ] && echo "matriz de SOs: tudo certo" || { echo "matriz de SOs: $falhas distro(s) com falha"; exit 1; }
