# Aula 2.6 · Resposta do exercício

> **Antes de começar:** no repositório do curso, rode `git pull` na `main` para ter a versão mais atualizada.

Tente o [exercício da aula 2.6](../2.6-seus-provedores/README.md#exercício-um-terceiro-modelo) antes
de abrir esta pasta.

O `config.yaml` daqui é o da aula 2.6 com um terceiro grupo, `resumo-padrao`, no mesmo padrão dos
dois que existem: o simulado ativo como reserva (`order: 2`) e um bloco comentado por provedor
(`order: 1`), com o modelo mais barato de cada um. Funciona sem nenhuma chave; para usar o seu
provedor, tire o comentário do bloco dele em cada grupo, como na aula.

| Arquivo | O que faz |
|---|---|
| `config.yaml` | os três grupos |
| `override.yaml` | monta o `config.yaml` desta pasta no gateway |
| `compose.yaml` | inclui os blocos compartilhados e o `override.yaml` |

## Subir e conferir

A partir da raiz do repositório:

```bash
cd aulas/2.6-exercicio-resposta
docker compose up -d --wait
LITELLM_MASTER_KEY="$(sed -n 's/^LITELLM_MASTER_KEY=//p' ../../.env | tr -d '\r\n')"
curl -s http://localhost:4000/v1/models -H "Authorization: Bearer $LITELLM_MASTER_KEY"
```

Se o `cd` disser que a pasta não existe (`no such file or directory`), o terminal ainda está na
pasta de outra aula: volte para a raiz com `cd ../..` e repita.

A lista mostra `atendimento-rapido`, `pesquisa-forte` e `resumo-padrao`. Para pedir o nome novo:

```bash
curl -s http://localhost:4000/v1/chat/completions \
  -H "Authorization: Bearer $LITELLM_MASTER_KEY" \
  -H "Content-Type: application/json" \
  -d '{"model": "resumo-padrao",
    "messages": [{"role": "user", "content": "Resuma o pedido 123 em uma frase."}]}'
```

Para conferir os outros critérios (quem respondeu e o custo no menu **Logs**), use o loop e a Admin UI
da [aula 2.6](../2.6-seus-provedores/README.md#quem-respondeu), trocando o nome do modelo.

Para voltar ao laboratório da aula, suba de novo a pasta dela. O Compose recria o gateway, porque o
arquivo montado é outro:

```bash
cd ../2.6-seus-provedores
docker compose up -d --wait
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
