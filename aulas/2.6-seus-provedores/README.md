# Aula 2.6 · Seus provedores: um, dois ou três

Estado no fim da aula: `atendimento-rapido` e `pesquisa-forte` viram **grupos**. Em cada grupo, o
provedor simulado fica ativo como reserva e cada provedor real (OpenAI, Anthropic, DeepSeek) vem num
bloco comentado. Você tira o comentário só do provedor de que tem chave. **Sem nenhuma chave, o
curso inteiro roda no simulado**: a aplicação pede o mesmo nome e recebe resposta.

| Arquivo | O que faz |
|---|---|
| `config.yaml` | os dois grupos: o simulado ativo e um bloco comentado por provedor |
| `override.yaml` | monta o `config.yaml` desta pasta no gateway |
| `compose.yaml` | inclui os blocos compartilhados e o `override.yaml` |

## Os grupos

Entradas com o mesmo `model_name` formam um grupo. O `order` decide a prioridade dentro dele: o
gateway escolhe entre as entradas de menor `order` e só passa para a seguinte quando elas falham.

| Grupo | OpenAI | Anthropic | DeepSeek | Reserva (`order: 2`) |
|---|---|---|---|---|
| `atendimento-rapido` (o mais barato) | `gpt-6-luna` | `claude-haiku-5-5` | `deepseek-flash` | simulado |
| `pesquisa-forte` (o forte, de ponta) | `gpt-6.3-astra` | `claude-opus-5-5` | `deepseek-v4-pro` | simulado |

Os provedores reais usam `order: 1`. Com uma chave, esse provedor responde tudo; com duas ou três,
o gateway sorteia entre elas (`simple-shuffle`). Se o provedor falhar, o simulado responde no lugar.

Preço por 1 milhão de tokens de cada modelo: veja [Custo estimado de API](../../README.md#custo-estimado-de-api).
O gateway calcula o custo com a tabela de preços dele. O `gpt-6.3-astra` é mais novo que a versão
1.108.21 e não está nessa tabela: por isso o bloco dele traz o preço em `model_info`.
As chaves ficam no `.env` (`OPENAI_API_KEY`, `ANTHROPIC_API_KEY`, `DEEPSEEK_API_KEY`); o
`config.yaml` só diz de qual variável ler (`os.environ/...`). As aulas 2.7 a 2.9 mostram como
criar cada chave.

## Subir

Antes, faça a [aula 2.1](../2.1-preparar-o-ambiente/README.md): é ela que cria o `.env`. A partir
da raiz do repositório:

```bash
cd aulas/2.6-seus-provedores
docker compose up -d --wait
```

Como veio, sem nenhum bloco ativo, tudo responde pelo simulado.

## Ligar um provedor

1. Confira que a chave do provedor está no `.env` (por exemplo, `OPENAI_API_KEY=` seguido da chave).
2. No `config.yaml`, tire o comentário do bloco desse provedor **nos dois grupos**: apague só o `#` e o espaço
   depois dele, em todas as linhas do bloco (cinco; no bloco da OpenAI em `pesquisa-forte`, oito,
   porque ele traz o preço); os dois espaços antes do `#` ficam. No VS Code, selecione as linhas e use o comando **Toggle Line Comment** (`Cmd+/` no macOS, `Ctrl+/`
   no Linux e no Windows). A linha do título, `# OpenAI (OPENAI_API_KEY)`,
   continua comentada.

O bloco da OpenAI em `atendimento-rapido` fica assim:

```yaml
  # OpenAI (OPENAI_API_KEY)
  - model_name: atendimento-rapido
    litellm_params:
      model: openai/gpt-6-luna
      api_key: os.environ/OPENAI_API_KEY
      order: 1
```

O gateway lê o arquivo só ao iniciar. Recrie o gateway:

```bash
docker compose up -d --force-recreate --wait litellm
```

O `docker compose up -d` sozinho não basta: o arquivo montado mudou, mas a definição do serviço não,
e o Compose não recria o contêiner. O `--wait` segura o terminal até o gateway ficar pronto, uns
30 segundos. Sem ele, o comando volta em poucos segundos e uma requisição feita nesse intervalo não
mostra nada na tela.

## Requisição

Leia a master key do `.env` para uma variável do terminal, sem mostrá-la na tela:

```bash
LITELLM_MASTER_KEY="$(sed -n 's/^LITELLM_MASTER_KEY=//p' ../../.env | tr -d '\r\n')"
```

A mesma requisição da aula 2.4:

```bash
curl -s http://localhost:4000/v1/chat/completions \
  -H "Authorization: Bearer $LITELLM_MASTER_KEY" \
  -H "Content-Type: application/json" \
  -d '{"model": "atendimento-rapido",
    "messages": [{"role": "user", "content": "Qual o prazo do pedido 123?"}]}'
```

A aplicação pede `atendimento-rapido`, e o campo `model` da resposta devolve esse mesmo nome. Quem
respondeu de fato aparece no cabeçalho `x-litellm-model-name`.

## Quem respondeu

Seis requisições, mostrando só o modelo que respondeu cada uma:

```bash
for i in 1 2 3 4 5 6; do
  curl -s -o /dev/null -D - http://localhost:4000/v1/chat/completions \
    -H "Authorization: Bearer $LITELLM_MASTER_KEY" \
    -H "Content-Type: application/json" \
    -d '{"model": "atendimento-rapido",
      "messages": [{"role": "user", "content": "Qual o prazo do pedido 123?"}]}' |
    grep -i '^x-litellm-model-name'
done
```

| Blocos ativos | O que aparece |
|---|---|
| nenhum | `openai/simulado` em todas |
| um provedor | só ele, por exemplo `openai/gpt-6-luna` |
| dois ou três | os ativos, sorteados a cada requisição |

Com dois provedores, seis requisições quase sempre mostram os dois. Se as seis caírem no mesmo,
rode o loop de novo: o sorteio é feito a cada requisição.

## Ver na Admin UI

Abra <http://localhost:4000/ui/>, entre como na [aula 2.2](../2.2-subir-o-gateway/README.md#entrar-na-admin-ui).
Em **Models + Endpoints**, cada grupo aparece com as suas entradas. Em **Logs**, a coluna **Model** mostra o
logotipo do provedor e o modelo que respondeu cada requisição (o nome longo aparece cortado: passe o
mouse para ver inteiro), e a coluna **Cost**, o custo.

## Exercício: um terceiro modelo

O gateway da Acme atende dois nomes de modelo: `atendimento-rapido` e `pesquisa-forte`. Publique um
terceiro nome, `resumo-padrao`, que qualquer aplicação possa pedir do mesmo jeito que pede os outros
dois.

Regras:

- Parta desta pasta. Mude só o `config.yaml`, sem escrever nenhuma chave nele.
- O nome novo segue o mesmo padrão dos dois que já existem.
- Tem que funcionar sem nenhuma chave de provedor. Se você tem chave, tem que funcionar também com o
  seu provedor.

Pronto quando:

- a lista de modelos mostra os três nomes:

  ```bash
  curl -s http://localhost:4000/v1/models -H "Authorization: Bearer $LITELLM_MASTER_KEY"
  ```

- uma requisição pedindo `resumo-padrao` volta com resposta, sem erro;
- o menu **Logs** registra essa requisição, com o modelo que respondeu e o custo;
- `atendimento-rapido` e `pesquisa-forte` continuam respondendo como antes.

Se travar, reveja a [aula 2.3](../2.3-anatomia-do-config/README.md): nome pedido e modelo real são
coisas diferentes. A resposta está em [`2.6-exercicio-resposta`](../2.6-exercicio-resposta/); tente
antes de abrir.

## Antes do git pull

O `config.yaml` desta pasta é o único arquivo do repositório que você edita, e as aulas 2.7 a 2.9
usam o mesmo arquivo. Se a `main` mudar esse arquivo, o `git pull` para com
`error: Your local changes to the following files would be overwritten by merge`. Guarde a sua
edição, atualize e aplique a edição de novo:

```bash
git stash
git pull
git stash pop
```

Se o `git stash pop` mostrar `CONFLICT`, a `main` mudou justamente o trecho que você editou. Volte o
arquivo para a versão nova e tire o comentário do seu bloco de novo, à mão. A partir desta pasta:

```bash
git restore --staged --worktree config.yaml
git stash drop
```

Referências: [git stash](https://git-scm.com/docs/git-stash) e [git restore](https://git-scm.com/docs/git-restore).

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

**Tirei o comentário e a resposta continua vindo do simulado.** Três causas, da mais comum para a
menos comum:

- o gateway não foi recriado: rode `docker compose up -d --force-recreate --wait litellm`;
- a chave está vazia no `.env`: sem chave, a requisição ao provedor falha e o simulado responde no
  lugar, **sem erro para a aplicação**;
- a chave é inválida ou expirou: mesmo comportamento, sem erro.

Nos dois últimos casos, a resposta também demora um pouco mais: o gateway tenta o provedor antes
de passar para o simulado.

Para ver o motivo, peça ao gateway que teste as entradas de um grupo. Ele faz uma requisição de
verdade a cada provedor ativo no grupo (com chave válida, ela é cobrada) e mostra o erro de cada um:

```bash
curl -s "http://localhost:4000/health?model=atendimento-rapido" -H "Authorization: Bearer $LITELLM_MASTER_KEY" |
  sed 's/\\"/"/g' | grep -o '[A-Za-z]*Exception - [^\\]*' | cut -c1-110 | sort -u
```

Saída de exemplo, com uma chave vencida da OpenAI e uma chave inválida da Anthropic:

```text
AnthropicException - {"type":"error","error":{"type":"authentication_error","message":"invalid x-api-key"}
OpenAIException - Your API key has expired. Create a new API key to continue.
```

Sem saída: nenhuma entrada falhou.

**`container acme-ai-gateway-litellm-1 exited (1)`** depois de recriar: erro de indentação no
`config.yaml`. Confira se as linhas do bloco ficaram alinhadas com as do simulado e veja
[Erros comuns da aula 2.3](../2.3-anatomia-do-config/README.md#erros-comuns).

Comportamento conferido no LiteLLM 1.108.21: a escolha pelo menor `order` e a passagem para a
reserva quando o provedor falha, a recriação necessária depois de editar o `config.yaml` e os
cabeçalhos da resposta.

Referências: [roteamento no LiteLLM](https://docs.litellm.ai/docs/routing) (grupos, `order` e
`simple-shuffle`), [verificação de saúde](https://docs.litellm.ai/docs/proxy/health), [configuração do proxy](https://docs.litellm.ai/docs/proxy/configs) e
[docker compose up](https://docs.docker.com/reference/cli/docker/compose/up/).
