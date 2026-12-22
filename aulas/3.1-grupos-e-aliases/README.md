# Aula 3.1 · Grupos e aliases de modelos

> **Antes de começar:** no repositório do curso, rode `git pull` na `main` para ter a versão mais atualizada.
> Se você já editou o `config.yaml` desta pasta e o `git pull` parar com um erro, siga
> [Antes do git pull](../2.6-seus-provedores/README.md#antes-do-git-pull), a partir desta pasta.

Estado no fim da aula: `atendimento-rapido` ganha um **segundo destino**, o `simulado-b`, no mesmo
nível do simulado. A aplicação pede o mesmo nome, e o gateway escolhe o destino a cada requisição.
Um **alias** leva um nome antigo ao grupo, sem mudar a aplicação.

| Arquivo | O que faz |
|---|---|
| `config.yaml` | os grupos da 2.6, o `simulado-b` em `atendimento-rapido` e o alias em `router_settings` |
| `override.yaml` | monta o `config.yaml` desta pasta no gateway |
| `compose.yaml` | inclui os blocos compartilhados (agora com o `simulado-b`) e o `override.yaml` |

São três níveis:

| Nível | Exemplo | Quem decide |
|---|---|---|
| nome que a aplicação pede | `atendimento-rapido` | a aplicação, uma vez |
| grupo | as entradas com `model_name: atendimento-rapido` | o `config.yaml` |
| destino | `simulado`, `simulado-b` ou o modelo real de cada provedor | o gateway, a cada requisição |

Dê ao grupo o nome do **uso** (`atendimento-rapido`), não o do modelo. O modelo por trás muda; o
nome que a aplicação pede fica.

**Os blocos de provedor vêm comentados de novo**, como na 2.6. Deixe assim até
[Modelo barato e modelo forte](#modelo-barato-e-modelo-forte): com um provedor ativo (`order: 1`),
ele responde tudo, os dois simulados ficam de reserva e o sorteio e a troca entre eles não aparecem.

## Subir

Antes, faça a [aula 2.1](../2.1-preparar-o-ambiente/README.md): é ela que cria o `.env`. A partir
da raiz do repositório:

```bash
cd aulas/3.1-grupos-e-aliases
docker compose up -d --wait
```

Se o `cd` disser que a pasta não existe (`no such file or directory`), o terminal ainda está na
pasta da aula anterior: volte para a raiz com `cd ../..` e repita.

Leia a master key do `.env` para uma variável do terminal, sem mostrá-la na tela:

```bash
LITELLM_MASTER_KEY="$(sed -n 's/^LITELLM_MASTER_KEY=//p' ../../.env | tr -d '\r\n')"
```

## Dois destinos no mesmo grupo

No `config.yaml`, `atendimento-rapido` tem duas entradas com `order: 2`: o simulado e o
`simulado-b`. Mesmo nome e mesmo `order`: o gateway sorteia entre as duas a cada requisição
(`simple-shuffle`). Seis requisições, mostrando só quem atendeu:

```bash
for i in 1 2 3 4 5 6; do
  curl -s -o /dev/null -D - http://localhost:4000/v1/chat/completions \
    -H "Authorization: Bearer $LITELLM_MASTER_KEY" \
    -H "Content-Type: application/json" \
    -d '{"model": "atendimento-rapido",
      "messages": [{"role": "user", "content": "Qual o prazo do pedido 123?"}]}' |
    grep -i '^llm_provider-x-simulado-nome'
done
```

Aparecem `simulado` e `simulado-b`, misturados. A aplicação pediu sempre o mesmo nome. Se as seis
caírem no mesmo, rode o loop de novo: o sorteio é feito a cada requisição.

## Trocar o destino sem mudar a aplicação

No `config.yaml`, em `atendimento-rapido`, comente a primeira entrada, a do simulado (as nove
linhas, de `- model_name` até `output_cost_per_token`). No VS Code: selecione as linhas e use
**Toggle Line Comment** (`Cmd+/` no macOS, `Ctrl+/` no Linux e no Windows). Salve e recrie o
gateway, que só lê o `config.yaml` quando sobe:

```bash
docker compose up -d --force-recreate --wait litellm
```

Rode o loop de [Dois destinos no mesmo grupo](#dois-destinos-no-mesmo-grupo) de novo: agora todas
as respostas vêm do `simulado-b`. A requisição não mudou.

Com modelo de verdade é igual: comente o bloco do modelo que sai e tire o comentário do bloco do
que entra.

Antes de seguir, desfaça a troca: tire o comentário das nove linhas, salve e recrie o gateway de
novo:

```bash
docker compose up -d --force-recreate --wait litellm
```

## Alias: um nome antigo que leva ao grupo

A aplicação antiga do Atendimento foi escrita antes dos grupos e pede `chat-suporte`. O alias
em `router_settings` a leva a `atendimento-rapido` sem mudar o código:

```yaml
router_settings:
  model_group_alias:
    chat-suporte:
      model: atendimento-rapido
      hidden: true
```

Escreva sempre o `hidden`, com `true` ou `false`: na versão 1.108.21, ele não tem valor padrão
([definição do alias no código](https://github.com/BerriAI/litellm/blob/v1.108.21/litellm/types/router.py#L1139-L1141)).

A requisição pelo nome antigo, mostrando só o status e quem atendeu:

```bash
curl -s -o /dev/null -D - http://localhost:4000/v1/chat/completions \
  -H "Authorization: Bearer $LITELLM_MASTER_KEY" \
  -H "Content-Type: application/json" \
  -d '{"model": "chat-suporte",
    "messages": [{"role": "user", "content": "Qual o prazo do pedido 123?"}]}' |
  grep -i -e '^HTTP' -e '^llm_provider-x-simulado-nome'
```

Status `200`, e quem atendeu foi um dos simulados do grupo. A resposta não diz o nome do grupo: o
campo `model` e o cabeçalho `x-litellm-model-group` devolvem o nome pedido, `chat-suporte`. A prova
de que caiu em `atendimento-rapido` é o destino que atendeu.

O `hidden: true` tira o alias da lista de modelos, para nenhuma aplicação nova adotar o nome antigo:

```bash
curl -s http://localhost:4000/v1/models -H "Authorization: Bearer $LITELLM_MASTER_KEY"
```

A lista mostra `atendimento-rapido` e `pesquisa-forte`, sem `chat-suporte`.

## Modelo barato e modelo forte

Os dois grupos apontam para dois modelos do mesmo provedor: o barato em `atendimento-rapido`, o
forte, de ponta, em `pesquisa-forte`.

Se você tem a chave de um provedor no `.env`, ligue esse provedor agora:

1. No `config.yaml`, tire o comentário do bloco desse provedor **nos dois grupos**, como em
   [Ligar um provedor](../2.6-seus-provedores/README.md#ligar-um-provedor), na 2.6. A linha do
   título, por exemplo `# OpenAI (OPENAI_API_KEY)`, continua comentada.
2. Salve e recrie o gateway:

   ```bash
   docker compose up -d --force-recreate --wait litellm
   ```

Sem chave, pule os dois passos: tudo segue no simulado.

A mesma pergunta nos dois grupos, a de um cliente irritado que quer cancelar o pedido:

```bash
for modelo in atendimento-rapido pesquisa-forte; do
  curl -s http://localhost:4000/v1/chat/completions \
    -H "Authorization: Bearer $LITELLM_MASTER_KEY" \
    -H "Content-Type: application/json" \
    -d "{\"model\": \"$modelo\",
      \"messages\": [{\"role\": \"user\", \"content\": \"Em até três linhas, responda a um cliente irritado: o pedido 123 atrasou e ele quer cancelar.\"}]}"
  echo
done
```

Em **Logs** na Admin UI (<http://localhost:4000/ui/>, entre como na
[aula 2.2](../2.2-subir-o-gateway/README.md#entrar-na-admin-ui)), a coluna **Cost** mostra o custo
de cada requisição. Com a chave de um provedor, os dois grupos usam modelos diferentes do mesmo
provedor: muda o custo e muda a resposta. No simulado, `pesquisa-forte` custa o dobro de
`atendimento-rapido`, pelo preço inventado no `model_info`, e a resposta é o mesmo texto fixo.
Preço por 1 milhão de tokens de cada modelo: [Custo estimado de API](../../README.md#custo-estimado-de-api).

Custo maior não prova resposta melhor. Neste teste, o grupo forte custou de 15 a 24 vezes mais
por requisição e, na nossa leitura, a resposta não ficou notavelmente melhor. Se vale pagar mais
depende do que você pergunta e de como pergunta. Antes de mandar uma pergunta para o modelo forte,
compare as respostas dos dois grupos com as suas próprias perguntas e leia o resultado: quem decide
é uma pessoa avaliando, não o preço.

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

**Todas as respostas vêm do mesmo simulado.** Três causas:

- um bloco de provedor está ativo: ele tem `order: 1` e responde tudo; os simulados só atendem quando
  ele falha;
- o gateway não foi recriado depois de editar o `config.yaml`: rode
  `docker compose up -d --force-recreate --wait litellm`;
- o sorteio repetiu o mesmo destino: rode o loop de novo.

**Liguei o provedor e a resposta continua vindo do simulado.** A chave está vazia, é inválida ou
expirou: o simulado responde no lugar, sem erro para a aplicação. Veja
[Erros comuns da aula 2.6](../2.6-seus-provedores/README.md#erros-comuns).

**`container acme-ai-gateway-litellm-1 exited (1)`** depois de recriar: erro de indentação no
`config.yaml`. Veja [Erros comuns da aula 2.3](../2.3-anatomia-do-config/README.md#erros-comuns).

Comportamento conferido no LiteLLM 1.108.21: o sorteio entre os destinos do mesmo `order`, o alias
com `hidden: true` fora da lista de modelos e a recriação necessária depois de editar o
`config.yaml`.

Referências: [roteamento no LiteLLM](https://docs.litellm.ai/docs/routing) (grupos e
`simple-shuffle`), [definição do alias na versão 1.108.21](https://github.com/BerriAI/litellm/blob/v1.108.21/litellm/types/router.py#L1139-L1141)
(`model` e `hidden`) e [docker compose up](https://docs.docker.com/reference/cli/docker/compose/up/).
