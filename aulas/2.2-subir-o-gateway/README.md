# Aula 2.2 · Subir o gateway

Estado no fim da aula, com três contêineres:

| Serviço | Papel |
|---|---|
| `litellm` | o gateway |
| `postgres` | onde o gateway guarda chaves e gasto |
| `simulado` | provedor de mentira, para testar de graça |

O gateway ainda não tem nenhum modelo configurado. Isso vem na aula seguinte.

Antes, preencha o `.env` (veja o [README principal](../../README.md#configuração)). Depois, nesta pasta:

```bash
docker compose up -d --wait
docker compose ps --format 'table {{.Service}}\t{{.Status}}\t{{.Ports}}'
```

O `--format` deixa só as colunas que importam aqui: os três serviços `healthy` e a porta do gateway
presa em `127.0.0.1`.

Abra <http://localhost:4000/ui/> e entre com o usuário `admin` e, como senha, o valor de
`LITELLM_MASTER_KEY`. Para copiar a chave sem mostrá-la na tela (no Linux e no WSL2, troque o
`pbcopy` como no [README principal](../../README.md#configuração)):

```bash
sed -n 's/^LITELLM_MASTER_KEY=//p' ../../.env | tr -d '\r\n' | pbcopy
```

O comportamento do provedor simulado muda por variáveis no `.env`. Veja o [guia do simulado](../../compartilhado/simulado/README.md).
