#!/usr/bin/env bash
# Testa o preparar.sh numa cópia temporária: bash testar-preparar.sh
# Não toca no seu .env e não usa o Docker de verdade.
set -uo pipefail
export LC_ALL=C
unset CDPATH

AQUI="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RAIZ="$(mktemp -d)"
RAIZ="$(cd "$RAIZ" && pwd -P)"
trap 'rm -rf "$RAIZ"' EXIT

FALHAS=0
confere() { # descrição, comando...
  local descricao="$1"
  shift
  if "$@" >/dev/null 2>&1; then
    echo "ok     $descricao"
  else
    echo "FALHA  $descricao"
    FALHAS=$((FALHAS + 1))
  fi
}
nao() { ! "$@"; }
mesmo_conteudo() { [ "$(cat "$1")" = "$(cat "$2")" ]; } # sem cmp: o diffutils pode faltar

# --- PATH controlado ---
# Cada ferramenta é um atalho que registra os argumentos recebidos, para
# conferir que nenhum segredo passa pela linha de comando.
CHAMADAS="$RAIZ/chamadas.log"
atalho() { # pasta, ferramenta
  local real
  real="$(command -v "$2")" || return 0
  mkdir -p "$1"
  printf '#!/bin/sh\necho "%s $*" >>"%s"\nexec "%s" "$@"\n' "$2" "$CHAMADAS" "$real" >"$1/$2"
  chmod +x "$1/$2"
}
for f in uname sw_vers head tail tr sed grep dirname mktemp mv rm chmod stat cat; do
  atalho "$RAIZ/bin" "$f"
done
ln -s "$BASH" "$RAIZ/bin/bash"
atalho "$RAIZ/openssl" openssl
atalho "$RAIZ/git" git

# Docker falso: DOCKER_INFO e DOCKER_VOLUME são os status de saída.
mkdir -p "$RAIZ/docker"
cat >"$RAIZ/docker/docker" <<FIM
#!/bin/sh
echo "\$*" >>"$RAIZ/docker.log"
case "\$1 \$2" in
  "info ") exit "\${DOCKER_INFO:-0}" ;;
  "volume inspect") exit "\${DOCKER_VOLUME:-1}" ;;
esac
exit 99
FIM
chmod +x "$RAIZ/docker/docker"
CAMINHO="$RAIZ/docker:$RAIZ/openssl:$RAIZ/bin"

# --- Cópia do laboratório, uma por cenário ---
N=0
novo() {
  N=$((N + 1))
  LAB="$RAIZ/lab$N"
  ENVF="$LAB/.env"
  mkdir -p "$LAB/compartilhado"
  cp -R "$AQUI" "$LAB/compartilhado/ambiente"
  cp "$AQUI/../../.env.example" "$LAB/.env.example"
  : >"$RAIZ/docker.log"
}
# Sem AMBIENTE_* no cenário, simula um Ubuntu: o teste não depende do sistema
# onde roda (Alpine e outros não suportados reprovariam o preparar.sh).
printf 'ID=ubuntu\nPRETTY_NAME="Ubuntu (teste)"\n' >"$RAIZ/os-release-padrao"
rodar() { # [VAR=valor...]; deixa SAIDA e STATUS
  SAIDA="$(cd "$RAIZ" && env -i PATH="$CAMINHO" HOME="$RAIZ" GIT_CONFIG_NOSYSTEM=1 \
    GIT_CEILING_DIRECTORIES="$RAIZ" AMBIENTE_UNAME=Linux \
    AMBIENTE_OS_RELEASE="$RAIZ/os-release-padrao" AMBIENTE_PROC_VERSION=/dev/null "$@" \
    "$BASH" "$LAB/compartilhado/ambiente/preparar.sh" 2>&1)"
  STATUS=$?
  printf '%s\n' "$SAIDA" >>"$RAIZ/todas-as-saidas"
  vazou && { echo "FALHA  segredo na saída do cenário $N"; FALHAS=$((FALHAS + 1)); }
}
valor() { sed -n "s/^$1=//p" "$ENVF" | tail -1 | tr -d '\r'; }
# Verdadeiro se algum segredo do .env aparecer na saída ou num argumento.
vazou() {
  local nome v
  [ -f "$ENVF" ] || return 1
  for nome in LITELLM_MASTER_KEY LITELLM_SALT_KEY POSTGRES_PASSWORD GRAFANA_ADMIN_PASSWORD; do
    v="$(valor "$nome")"
    v="${v#sk-}"
    [ ${#v} -ge 12 ] || continue
    case "$SAIDA" in *"$v"*) return 0 ;; esac
    grep -qF -- "$v" "$CHAMADAS" 2>/dev/null && return 0
  done
  return 1
}
contem() { case "$SAIDA" in *"$1"*) return 0 ;; *) return 1 ;; esac; }
comando_de_copiar() {
  printf '%s\n' "$SAIDA" | awk '/^  sed -n / { n = 1 } n { print; if ($0 !~ /[|]$/) exit }'
}
sintaxe_ok() { [ -n "$1" ] && "$BASH" -n -c "$1"; }
# Cola o comando na raiz da cópia, com a ferramenta de copiar de mentira.
copia_a_chave() { # ferramenta
  mkdir -p "$RAIZ/copiar"
  printf '#!/bin/sh\ncat >"%s"\n' "$RAIZ/copiado" >"$RAIZ/copiar/$1"
  chmod +x "$RAIZ/copiar/$1"
  rm -f "$RAIZ/copiado"
  (cd "$LAB" && PATH="$RAIZ/copiar:$CAMINHO" "$BASH" -c "$(comando_de_copiar)") || return 1
  [ "$(cat "$RAIZ/copiado")" = "$(valor LITELLM_MASTER_KEY)" ]
}
# Conta caracteres, não bytes: tira os bytes de continuação do UTF-8.
largas() { LC_ALL=C tr -d '\200-\277' <"$1" | LC_ALL=C awk 'length > 80'; }
estreito() { [ -s "$1" ] && [ -z "$(largas "$1")" ]; }
formato() { valor "$1" | grep -Eq "^$2\$"; }
modo() { ls -l "$1" | cut -c1-10; }
igual() { [ "$1" = "$2" ]; }
sem_temporario() { [ "$(cd "$LAB" && echo .env.*)" = .env.example ]; }
HEX64='[0-9a-f]{64}'
HEX48='[0-9a-f]{48}'

echo "# .env ausente"
novo
rodar
confere "termina com sucesso" igual "$STATUS" 0
confere "chave mestra: sk- e 64 hexadecimais" formato LITELLM_MASTER_KEY "sk-$HEX64"
confere "salt: 64 hexadecimais" formato LITELLM_SALT_KEY "$HEX64"
confere "senha do banco: 48 hexadecimais" formato POSTGRES_PASSWORD "$HEX48"
confere "senha do Grafana: 48 hexadecimais" formato GRAFANA_ADMIN_PASSWORD "$HEX48"
confere "permissão 600" igual "$(modo "$ENVF")" "-rw-------"
confere "as outras linhas são as do exemplo" igual \
  "$(grep -Ev '^(LITELLM_MASTER_KEY|LITELLM_SALT_KEY|POSTGRES_PASSWORD|GRAFANA_ADMIN_PASSWORD)=' "$ENVF")" \
  "$(grep -Ev '^(LITELLM_MASTER_KEY|LITELLM_SALT_KEY|POSTGRES_PASSWORD|GRAFANA_ADMIN_PASSWORD)=' "$LAB/.env.example")"
confere "chaves de provedor ficam vazias" grep -qx 'OPENAI_API_KEY=' "$ENVF"
confere "mostra o próximo passo" contem "compartilhado/ambiente/verificar-ambiente.sh"
confere "ensina a copiar sem mostrar" contem "tr -d '\r\n' |"
confere "comando de copiar: sintaxe válida no Linux" sintaxe_ok "$(comando_de_copiar)"
confere "comando de copiar: funciona colado na raiz (xclip)" copia_a_chave xclip
confere "comando de copiar: usa .env relativo" nao contem "$ENVF"
confere "Wayland em linha própria" contem $'\n  No Wayland, troque xclip -selection clipboard por wl-copy.'
confere "lista o que gerou, um nome por linha" contem \
  $'gerado no .env:\n       LITELLM_MASTER_KEY\n       LITELLM_SALT_KEY\n       POSTGRES_PASSWORD\n       GRAFANA_ADMIN_PASSWORD'
printf '%s\n' "$SAIDA" >"$RAIZ/feliz"
confere "caminho feliz em até 80 colunas (Linux)" estreito "$RAIZ/feliz"
novo
rodar AMBIENTE_UNAME=Darwin
confere "macOS: comando igual ao do README" contem \
  "  sed -n 's/^LITELLM_MASTER_KEY=//p' .env | tr -d '\r\n' | pbcopy"
confere "macOS: diz para rodar na raiz" contem $'na raiz do repositório:\n  sed -n'
confere "macOS: o comando copia a chave" copia_a_chave pbcopy
printf '%s\n' "$SAIDA" >"$RAIZ/feliz"
confere "caminho feliz em até 80 colunas (macOS)" estreito "$RAIZ/feliz"
novo
rodar
confere "não sobra arquivo temporário" sem_temporario

echo "# segunda execução e permissão 644"
cp "$ENVF" "$RAIZ/antes"
chmod 644 "$ENVF"
rodar
confere "termina com sucesso" igual "$STATUS" 0
confere "conteúdo não muda" mesmo_conteudo "$RAIZ/antes" "$ENVF"
confere "corrige 644 para 600" igual "$(modo "$ENVF")" "-rw-------"
confere "avisa que não há o que gerar" contem "nada a gerar"

echo "# preenche só o que falta, sem sobrescrever"
novo
printf '# meu\nLITELLM_MASTER_KEY="sk-ficticia"\nOUTRA=a b # c\nLITELLM_SALT_KEY=""' >"$ENVF"
rodar
confere "termina com sucesso" igual "$STATUS" 0
confere "mantém o valor existente" grep -qx 'LITELLM_MASTER_KEY="sk-ficticia"' "$ENVF"
confere "preenche valor vazio entre aspas, sem quebra de linha final" formato LITELLM_SALT_KEY "$HEX64"
confere "acrescenta variável que não existia" formato POSTGRES_PASSWORD "$HEX48"
confere "preserva as demais linhas" igual "$(sed -n '1p;3p' "$ENVF")" "$(printf '# meu\nOUTRA=a b # c')"
confere "não cria linhas a mais" igual "$(grep -c '' "$ENVF")" 6

echo "# CRLF"
novo
printf 'LITELLM_MASTER_KEY=\r\nLITELLM_SALT_KEY=salt-ficticio\r\nX=1\r\n' >"$ENVF"
rodar
confere "termina com sucesso" igual "$STATUS" 0
confere "todas as linhas continuam com CRLF" igual "$(grep -c $'\r$' "$ENVF")" "$(grep -c '' "$ENVF")"
confere "preenche a linha vazia" formato LITELLM_MASTER_KEY "sk-$HEX64"
confere "mantém o salt" grep -qx $'LITELLM_SALT_KEY=salt-ficticio\r' "$ENVF"

echo "# linhas repetidas"
novo
printf 'LITELLM_MASTER_KEY=\nLITELLM_MASTER_KEY=sk-vale-a-ultima\nPOSTGRES_PASSWORD=antiga\nPOSTGRES_PASSWORD=\n' >"$ENVF"
rodar
confere "última preenchida: não mexe na chave" igual "$(grep -c '^LITELLM_MASTER_KEY=' "$ENVF")/$(valor LITELLM_MASTER_KEY)" "2/sk-vale-a-ultima"
confere "última vazia: preenche a última" formato POSTGRES_PASSWORD "$HEX48"
confere "linha anterior continua" grep -qx 'POSTGRES_PASSWORD=antiga' "$ENVF"
confere "avisa sobre a repetição" contem "POSTGRES_PASSWORD aparece 2 vezes"

echo "# acento fora do UTF-8 não faz o valor parecer vazio"
novo
printf '# configura\347\343o\nLITELLM_MASTER_KEY=sk-ficticia\nLITELLM_SALT_KEY=s\nPOSTGRES_PASSWORD=p\nGRAFANA_ADMIN_PASSWORD=g\n' >"$ENVF"
cp "$ENVF" "$RAIZ/antes"
rodar LANG=en_US.UTF-8
confere "nada muda" mesmo_conteudo "$RAIZ/antes" "$ENVF"

echo "# o .env nunca é executado"
novo
printf 'X=$(touch %s/executou)\ntouch %s/executou\n' "$RAIZ" "$RAIZ" >"$ENVF"
rodar
confere "nenhum comando do arquivo rodou" nao test -e "$RAIZ/executou"

echo "# bash -x não revela segredos"
novo
SAIDA="$(env -i PATH="$CAMINHO" AMBIENTE_UNAME=Linux AMBIENTE_OS_RELEASE="$RAIZ/os-release-padrao" "$BASH" -x "$LAB/compartilhado/ambiente/preparar.sh" 2>&1)"
confere "gerou os valores" formato POSTGRES_PASSWORD "$HEX48"
confere "saída sem segredos" nao vazou

echo "# execução direta, de outra pasta"
novo
confere "é executável" test -x "$AQUI/preparar.sh"
confere "roda por caminho relativo" bash -c \
  'cd "$1" && env -i PATH="$2" AMBIENTE_UNAME=Linux AMBIENTE_OS_RELEASE="$3" ./compartilhado/ambiente/preparar.sh' - "$LAB" "$CAMINHO" "$RAIZ/os-release-padrao"
novo
confere "CDPATH exportada: cria o .env na raiz" bash -c \
  'cd "$1" && env -i CDPATH=. PATH="$2" AMBIENTE_UNAME=Linux AMBIENTE_OS_RELEASE="$3" "$BASH" compartilhado/ambiente/preparar.sh && test -f .env' - "$LAB" "$CAMINHO" "$RAIZ/os-release-padrao"

echo "# link simbólico"
novo
: >"$RAIZ/alvo"
ln -s "$RAIZ/alvo" "$ENVF"
rodar
confere "recusa" igual "$STATUS" 1
confere "mantém o link" test -L "$ENVF"
confere "não grava no destino" nao test -s "$RAIZ/alvo"

echo "# banco existente"
novo
rodar DOCKER_VOLUME=0
confere "falha" igual "$STATUS" 1
confere "ainda gera a chave mestra" formato LITELLM_MASTER_KEY "sk-$HEX64"
confere "não gera o salt" igual "$(valor LITELLM_SALT_KEY)" ""
confere "não gera a senha" igual "$(valor POSTGRES_PASSWORD)" ""
confere "a senha do Grafana não depende do banco: gera" formato GRAFANA_ADMIN_PASSWORD "$HEX48"
confere "explica como apagar" contem "docker compose down -v"
confere "só consulta o Docker" igual "$(cat "$RAIZ/docker.log")" \
  "$(printf 'info\nvolume inspect acme-ai-gateway_pgdata')"
printf 'LITELLM_SALT_KEY=salt-ficticio\nPOSTGRES_PASSWORD=\n' >"$ENVF"
rodar DOCKER_VOLUME=0
confere "falta só a senha: também bloqueia" igual "$STATUS/$(valor POSTGRES_PASSWORD)" "1/"
printf 'LITELLM_SALT_KEY=s\nPOSTGRES_PASSWORD=p\n' >"$ENVF"
: >"$RAIZ/docker.log"
rodar DOCKER_VOLUME=0
confere "valores preenchidos: segue sem consultar o Docker" igual "$STATUS/$(cat "$RAIZ/docker.log")" "0/"

echo "# Docker parado ou ausente"
novo
rodar DOCKER_INFO=1 DOCKER_VOLUME=0
confere "daemon parado: gera e avisa" igual "$STATUS" 0
confere "daemon parado: não consulta volume" igual "$(cat "$RAIZ/docker.log")" info
confere "daemon parado: aviso" contem "Docker indisponível"
confere "daemon parado: diz o que fazer com banco antigo" contem "Se você já subiu o laboratório antes"
confere "daemon parado: avisa que apagar perde os dados" contem "PERDE OS DADOS"
confere "daemon parado: comando para apagar" contem "docker compose down -v"
novo
CAMINHO="$RAIZ/openssl:$RAIZ/bin"
rodar
confere "sem docker e sem git: funciona" igual "$STATUS" 0
confere "sem docker e sem git: gera tudo" formato POSTGRES_PASSWORD "$HEX48"

echo "# openssl ausente ou com defeito"
for caso in "ubuntu apt-get" "fedora dnf"; do
  novo
  CAMINHO="$RAIZ/bin"
  printf 'ID=%s\n' "${caso% *}" >"$RAIZ/os-release"
  rodar AMBIENTE_UNAME=Linux AMBIENTE_OS_RELEASE="$RAIZ/os-release" AMBIENTE_PROC_VERSION=/dev/null
  confere "${caso% *}: falha e indica ${caso#* }" contem "${caso#* }"
  confere "${caso% *}: não cria o .env" igual "$STATUS/$(test -e "$ENVF" && echo existe)" "1/"
done
novo
rodar AMBIENTE_UNAME=Darwin
confere "macOS: indica o brew" contem "brew install openssl"
novo
mkdir -p "$RAIZ/openssl-ruim"
printf '#!/bin/sh\nexit 1\n' >"$RAIZ/openssl-ruim/openssl"
chmod +x "$RAIZ/openssl-ruim/openssl"
CAMINHO="$RAIZ/openssl-ruim:$RAIZ/bin"
rodar
confere "openssl falhando: nada é gravado" nao test -e "$ENVF"

echo "# sistema não suportado"
novo
CAMINHO="$RAIZ/bin"
rodar AMBIENTE_UNAME=FreeBSD
confere "o sistema é conferido antes do openssl" igual "$STATUS" 2
confere "não cria o .env" nao test -e "$ENVF"
CAMINHO="$RAIZ/docker:$RAIZ/openssl:$RAIZ/bin"

echo "# falha na gravação"
novo
printf 'X=1\n' >"$ENVF"
mkdir -p "$RAIZ/mv-ruim"
printf '#!/bin/sh\nexit 1\n' >"$RAIZ/mv-ruim/mv"
chmod +x "$RAIZ/mv-ruim/mv"
CAMINHO="$RAIZ/mv-ruim:$CAMINHO"
rodar
confere "falha" nao igual "$STATUS" 0
confere "original intacto" igual "$(cat "$ENVF")" "X=1"
confere "remove o temporário" sem_temporario
CAMINHO="$RAIZ/docker:$RAIZ/openssl:$RAIZ/bin"

echo "# permissão que não pega (WSL em /mnt/c)"
novo
mkdir -p "$RAIZ/stat-ruim"
printf '#!/bin/sh\necho 777\n' >"$RAIZ/stat-ruim/stat"
chmod +x "$RAIZ/stat-ruim/stat"
printf 'ID=ubuntu\n' >"$RAIZ/os-release"
printf 'microsoft\n' >"$RAIZ/proc-version"
CAMINHO="$RAIZ/stat-ruim:$CAMINHO"
rodar AMBIENTE_UNAME=Linux AMBIENTE_OS_RELEASE="$RAIZ/os-release" AMBIENTE_PROC_VERSION="$RAIZ/proc-version"
confere "avisa sobre a permissão" contem "não consegui aplicar a permissão 600"
confere "orienta sobre o /mnt/c" contem "/mnt/c"
confere "indica o clip.exe" contem "clip.exe"
rodar AMBIENTE_UNAME=Linux AMBIENTE_OS_RELEASE="$RAIZ/os-release"
confere "fora do WSL: explica a permissão" contem "outros usuários"
CAMINHO="$RAIZ/docker:$RAIZ/openssl:$RAIZ/bin"

if [ -x "$RAIZ/git/git" ]; then
  echo "# Git"
  CAMINHO="$RAIZ/git:$CAMINHO"
  novo
  git init -q "$LAB"
  rodar
  confere ".env não ignorado: aborta sem gravar" igual "$STATUS/$(test -e "$ENVF" && echo existe)" "1/"
  printf '.env\n.env.*\n!.env.example\n' >"$LAB/.gitignore"
  rodar
  confere ".env ignorado: funciona" igual "$STATUS" 0
  git -C "$LAB" add -f .env
  rodar
  confere ".env versionado: aborta" igual "$STATUS" 1
else
  echo "AVISO  git ausente: testes do Git pulados"
fi

echo "# largura"
confere "nenhuma mensagem acima de 80 colunas" estreito "$RAIZ/todas-as-saidas"
largas "$RAIZ/todas-as-saidas" | sort -u | sed 's/^/         | /'

echo
if [ "$FALHAS" -gt 0 ]; then
  echo "$FALHAS falha(s)"
  exit 1
fi
echo "todos os testes passaram"
