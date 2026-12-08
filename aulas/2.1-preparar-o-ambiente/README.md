# Aula 2.1 · Preparar o ambiente

Estado no fim da aula: máquina conferida e `.env` preenchido. Nenhum contêiner sobe nesta aula.

| Script | Papel |
|---|---|
| `preparar.sh` | cria o `.env` e gera os valores obrigatórios que faltam e a senha do Grafana |
| `verificar-ambiente.sh` | confere o sistema, as ferramentas, o Docker, a máquina, a porta 4000 e o `.env` |

Antes, veja os [requisitos](../../README.md#requisitos). Depois, nesta pasta:

```bash
../../compartilhado/ambiente/preparar.sh
../../compartilhado/ambiente/verificar-ambiente.sh
```

O `preparar.sh` pode rodar quantas vezes quiser: valor já preenchido não é trocado. Ele mostra só os nomes das variáveis, nunca os valores. No fim, mostra como copiar a chave mestra sem exibi-la na tela.

Se já existir um banco do laboratório e faltar a senha ou a chave de cifra, ele não gera esses valores. Siga as opções que ele mostrar.

O `verificar-ambiente.sh` só lê. Cada linha começa com:

- `ok`: tudo certo.
- `AVISO`: dá para seguir, mas leia.
- `FALHA`: corrija e rode de novo.

A aula termina quando aparecer `Ambiente pronto`.

## Erros comuns

### Docker sem permissão (Linux)

O erro do Docker traz `permission denied`. Entre no grupo `docker`:

```bash
sudo usermod -aG docker $USER
```

Saia da sessão, entre de novo e repita a verificação.

> **Atenção:** quem está no grupo `docker` tem, na prática, acesso de root. Faça isso só numa máquina sua. Veja o [guia do Docker](https://docs.docker.com/engine/install/linux-postinstall/).

### Porta 4000 ocupada

Se o script mostrar o nome de um contêiner, pare-o:

```bash
docker stop <nome>
```

Se for outro programa, descubra qual e feche-o:

```bash
lsof -nP -iTCP:4000 -sTCP:LISTEN   # macOS
sudo ss -ltnp 'sport = :4000'      # Linux
```

A observabilidade usa também as portas 3000 e 9090 (a partir da aula 3.2) e 16686 (a partir da 6.3). O `verificar-ambiente.sh` não confere essas três: se uma estiver ocupada, use os mesmos comandos com o número dela.

## Consumo da máquina

Com o laboratório no ar (a partir da [aula 2.2](../2.2-subir-o-gateway/README.md)), veja o uso de CPU e memória de cada contêiner:

```bash
docker stats --no-stream
```

Para economizar memória, cada serviço só entra na aula que o usa pela primeira vez. O Prometheus e o Grafana sobem a partir da aula 3.2. O Presidio, a partir da 5.2. O Collector e o Jaeger, a partir da 6.3. A [observabilidade](../../compartilhado/observabilidade/README.md) fica num perfil do Compose: use `--profile observabilidade` no `up` e no `down`.
