# Testa os scripts de ambiente da aula 2.1. Rodado pelo validar-aulas.sh.
# Não sobe contêiner nem toca no seu .env.
set -euo pipefail
bash ../../compartilhado/ambiente/testar-preparar.sh
bash ../../compartilhado/ambiente/testar-verificacao.sh
