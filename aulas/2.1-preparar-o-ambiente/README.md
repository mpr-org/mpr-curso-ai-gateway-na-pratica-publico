# Aula 2.1 · Preparar o ambiente

> **Antes de começar:** no repositório do curso, rode `git pull` na `main` para ter a versão mais atualizada.

Estado no fim da aula: máquina conferida e `.env` preenchido. Nenhum contêiner sobe nesta aula.

| Script | Papel |
|---|---|
| `preparar.sh` | cria o `.env` e gera os valores obrigatórios que faltam e a senha do Grafana |
| `verificar-ambiente.sh` | confere o sistema, as ferramentas, o Docker, a máquina, a porta 4000 e o `.env` |

Antes, veja os [requisitos](https://github.com/mpr-org/mpr-curso-ai-gateway-na-pratica-publico/blob/main/README.md#requisitos) e [baixe o laboratório](https://github.com/mpr-org/mpr-curso-ai-gateway-na-pratica-publico/blob/main/README.md#baixar-o-laboratório).

Os comandos desta aula rodam na raiz do repositório. Se você acompanhou o vídeo 0.4, o terminal ficou em `aulas/2.2-subir-o-gateway`. Nesse caso, volte para a raiz:

```bash
cd ../..
```

Na raiz, rode:

```bash
compartilhado/ambiente/preparar.sh
compartilhado/ambiente/verificar-ambiente.sh
```

O `preparar.sh` pode rodar quantas vezes quiser: valor já preenchido não é trocado. Ele mostra só os nomes das variáveis, nunca os valores. No fim, mostra como copiar a chave mestra sem exibi-la na tela.

Com o Docker rodando, se já existir um banco do laboratório e faltar a senha ou a chave de cifra, ele não gera esses valores. Siga as opções que ele mostrar. Com o Docker parado, ele não consegue conferir: inicie o Docker antes.

O `verificar-ambiente.sh` só lê. Cada linha começa com:

- `ok`: tudo certo.
- `AVISO`: dá para seguir, mas leia.
- `FALHA`: corrija e rode de novo.

A aula termina quando aparecer `Ambiente pronto`.

## Erros comuns

Se o `verificar-ambiente.sh` mostrar uma linha `FALHA`, leia as linhas logo abaixo dela. Os dois erros mais comuns estão aqui. Corrija e rode o script de novo, até aparecer `Ambiente pronto`.

### O Docker não responde

A linha é `FALHA  não foi possível falar com o Docker`.

**Linux, sem permissão.** O script avisa `Sem permissão no socket do Docker`, e o erro do próprio Docker traz `permission denied`. Entre no grupo `docker`:

```bash
sudo usermod -aG docker $USER
```

Saia da sessão, entre de novo e repita a verificação. Numa máquina virtual, pode ser preciso reiniciá-la. Para não sair da sessão, rode `newgrp docker`: ele abre um shell que já está no grupo, e só esse shell ganha o acesso.

> **Atenção:** quem está no grupo `docker` tem, na prática, acesso de root. Faça isso só numa máquina sua. Veja o [guia do Docker](https://docs.docker.com/engine/install/linux-postinstall/).

**macOS.** Abra o Docker Desktop, espere ele terminar de iniciar e rode o script de novo.

**WSL2.** Abra o Docker Desktop no Windows. Em **Settings** > **Resources** > **WSL Integration**, ative a sua distribuição e aplique. Veja o [guia do Docker](https://docs.docker.com/desktop/features/wsl/).

### A porta 4000 está ocupada

A linha é `FALHA  porta 4000 em uso por outro contêiner` ou `FALHA  porta 4000 em uso por outro programa`. Já `ok     porta 4000 em uso pelo próprio laboratório` não pede correção.

Se o script mostrar o nome de um contêiner, pare-o:

```bash
docker stop <nome>
```

Se for outro programa, descubra qual e feche-o. No macOS:

```bash
lsof -nP -iTCP:4000 -sTCP:LISTEN
```

No Linux:

```bash
sudo ss -ltnp 'sport = :4000'
```

O laboratório usa outras portas mais adiante: 3000 e 9090 (a partir da aula 3.2), 16686 (a partir da 6.3) e 8501 (a partir da 7.2). O `verificar-ambiente.sh` não confere essas quatro: se uma estiver ocupada, use os mesmos comandos com o número dela.

### Se continuar travado

Leve a saída completa do `verificar-ambiente.sh` para o **Q&A do curso na Udemy**. O script não mostra os valores do `.env`, só os nomes das variáveis.

## Consumo da máquina

Com o laboratório no ar (a partir da [aula 2.2](https://github.com/mpr-org/mpr-curso-ai-gateway-na-pratica-publico/blob/main/aulas/2.2-subir-o-gateway/README.md)), veja o uso de CPU e memória de cada contêiner:

```bash
docker stats --no-stream
```

Para economizar memória, cada serviço só entra na aula que o usa pela primeira vez. O Prometheus e o Grafana sobem a partir da aula 3.2. O Presidio, a partir da 5.2. O Collector e o Jaeger, a partir da 6.3. A [observabilidade](https://github.com/mpr-org/mpr-curso-ai-gateway-na-pratica-publico/blob/main/compartilhado/observabilidade/README.md) fica num perfil do Compose: use `--profile observabilidade` no `up` e no `down`.
