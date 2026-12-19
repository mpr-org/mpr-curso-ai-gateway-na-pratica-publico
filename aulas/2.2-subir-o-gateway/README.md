# Aula 2.2 · Subir o gateway

> **Antes de começar:** no repositório do curso, rode `git pull` na `main` para ter a versão mais atualizada.

Estado no fim da aula, com três contêineres:

| Serviço | Papel |
|---|---|
| `litellm` | o gateway |
| `postgres` | onde o gateway guarda chaves e gasto |
| `simulado` | provedor de mentira, para testar de graça |

O gateway ainda não tem nenhum modelo configurado. Isso vem na aula seguinte.

Antes, faça a [aula 2.1](../2.1-preparar-o-ambiente/README.md): é ela que cria o `.env`.

## Subir

A partir da raiz do repositório, entre na pasta da aula:

```bash
cd aulas/2.2-subir-o-gateway
```

Suba os três contêineres. O `--wait` segura o terminal até todos estarem saudáveis, o que leva de
um a dois minutos. Na primeira vez, o Docker ainda baixa as imagens (mais de 1 GB).

```bash
docker compose up -d --wait
```

Confira o estado:

```bash
docker compose ps --format 'table {{.Service}}\t{{.Status}}\t{{.Ports}}'
```

O `--format` deixa só as colunas que importam aqui. Os três serviços aparecem `healthy`, e só o
gateway tem porta publicada, presa em `127.0.0.1`. O `5432/tcp` do Postgres é a porta dele dentro
da rede do Docker: sem um `->`, ela não está publicada na sua máquina.

## Entrar na Admin UI

Abra <http://localhost:4000/ui/>. O usuário é `admin` e a senha é o valor de `LITELLM_MASTER_KEY`.
Copie a chave sem mostrá-la na tela, com o comando do seu sistema.

macOS:

```bash
sed -n 's/^LITELLM_MASTER_KEY=//p' ../../.env | tr -d '\r\n' | pbcopy
```

Linux (no Wayland, troque `xclip -selection clipboard` por `wl-copy`):

```bash
sed -n 's/^LITELLM_MASTER_KEY=//p' ../../.env | tr -d '\r\n' | xclip -selection clipboard
```

WSL2:

```bash
sed -n 's/^LITELLM_MASTER_KEY=//p' ../../.env | tr -d '\r\n' | clip.exe
```

## Parar

Para tudo e mantém o banco:

```bash
docker compose down
```

Para tudo e apaga o banco:

```bash
docker compose down -v
```

## Erros comuns

**`.env: no such file or directory`** ou **`required variable POSTGRES_PASSWORD is missing a value`**.
O `.env` não existe ou está sem os valores. Volte para a raiz e rode o script da aula 2.1:

```bash
cd ../..
compartilhado/ambiente/preparar.sh
```

**`container acme-ai-gateway-litellm-1 exited`** e, em `docker compose logs litellm`,
**`password authentication failed for user "litellm"`**. O banco foi criado com outra
`POSTGRES_PASSWORD`. Recupere a senha antiga no `.env` ou apague o banco e suba de novo
(**perde os dados do laboratório**):

```bash
docker compose down -v
docker compose up -d --wait
```

**Porta 4000 ocupada.** Veja [como liberar](../2.1-preparar-o-ambiente/README.md#a-porta-4000-está-ocupada).

## Provedor simulado

O comportamento dele muda por variáveis no `.env`. Veja o [guia do simulado](../../compartilhado/simulado/README.md).
