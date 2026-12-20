# Aula 2.6 · Seus provedores: um, dois ou três

> **Antes de começar:** no repositório do curso, rode `git pull` na `main` para ter a versão mais atualizada.
> Se você já editou o `config.yaml` desta pasta e o `git pull` parar com um erro, siga
> [Antes do git pull](#antes-do-git-pull).

Estado no fim da aula: `atendimento-rapido` e `pesquisa-forte` viram **grupos**. Em cada grupo, o
provedor simulado fica ativo como reserva e cada provedor real (OpenAI, Anthropic, DeepSeek) vem num
bloco comentado. Você tira o comentário só do provedor de que tem chave. **Sem nenhuma chave, o
curso inteiro roda no simulado**: a aplicação pede o mesmo nome e recebe resposta.

| Arquivo | O que faz |
|---|---|
| `config.yaml` | os dois grupos: o simulado ativo e um bloco comentado por provedor |
| `override.yaml` | monta o `config.yaml` desta pasta no gateway |
| `compose.yaml` | inclui os blocos compartilhados e o `override.yaml` |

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
criar cada chave; os resumos da OpenAI, da Anthropic e da DeepSeek estão em [Criar a chave](#criar-a-chave).

## Criar a chave

Crie a chave com limite de gasto (na DeepSeek, o limite mensal do projeto, além do saldo pré-pago) e cole no `.env`. Depois siga [Ligar um provedor](#ligar-um-provedor).

**OpenAI (aula 2.7)**, na [plataforma de API](https://platform.openai.com):

- A assinatura do ChatGPT não inclui a API: o uso da API é cobrado à parte
  ([fonte](https://help.openai.com/en/articles/6950777)). O crédito é pré-pago, a partir de US$ 5, e
  a recarga automática vem ligada: desligue-a se não quiser compras automáticas
  ([fonte](https://help.openai.com/en/articles/8264644)).
- Crie um projeto só para o curso. Nas configurações, escolha o projeto e abra **Limits** para
  definir o **Monthly spend limit**. Sozinho, ele só avisa; para bloquear as requisições ao atingir
  o valor, ligue **Enforce a hard limit**. O bloqueio não é instantâneo: o gasto pode passar um
  pouco do valor ([fonte](https://help.openai.com/en/articles/9186755)).
- Dentro do projeto, em **API Keys**, crie a chave. Na aula, ela é criada com a permissão **All**,
  o modelo mais simples: serve só para laboratório, aprendizado e uso temporário, e essa
  configuração não deve ir para produção. Revogue a chave quando terminar o curso.
- Fora do laboratório, use **Restricted** e deixe só **Model capabilities** em **Request** e
  **List models** em **Read**; o resto fica em **None** (conferido na 1.108.21)
  ([chave restrita](https://help.openai.com/en/articles/9186755),
  [nomes das permissões](https://developers.openai.com/api/docs/guides/rbac)).
- No `.env`, na raiz do repositório: `OPENAI_API_KEY=` seguido da chave. O `.env` está no
  `.gitignore`.

**Anthropic (aula 2.8)**, no [Claude Console](https://platform.claude.com):

- A API é cobrada à parte da assinatura do Claude
  ([fonte](https://support.claude.com/en/articles/9876003)). O plano Pro não inclui crédito de API;
  Max, Ultra e Team incluem um crédito mensal, que só vale depois de vincular a assinatura a uma
  organização do Console ([fonte](https://support.claude.com/en/articles/17154008)). O crédito é
  pré-pago, a partir de US$ 5, comprado em **Billing** > **Buy credits**, e vence um ano depois da
  compra
  ([fonte](https://support.claude.com/en/articles/8977456),
  [compra mínima](https://platform.claude.com/docs/en/about-claude/pricing)). Se não quiser compras
  automáticas, não ligue **Set up auto-reload**.
- Crie um workspace só para o curso: em **Workspaces**, **Create workspace**. Depois, em
  **Spend limits**, escolha o workspace e defina o limite mensal dele. O limite do workspace fica
  abaixo do limite da organização
  ([workspaces](https://support.claude.com/en/articles/9796807),
  [limites](https://platform.claude.com/docs/en/api/rate-limits)).
- Em **API keys**, **Create key**: em **Linked account**, o seu usuário; em **Scope**, o workspace
  do curso. A chave só acessa esse workspace e gasta dentro do limite dele. Em **Expires**, dê um
  prazo de validade: ele não muda depois de criada. A chave aparece uma vez só. A Anthropic não tem
  chave com permissões restritas como a da OpenAI: o que limita a chave é o workspace e o prazo
  ([chaves de API](https://platform.claude.com/docs/en/manage-claude/api-keys)).
- No `.env`: `ANTHROPIC_API_KEY=` seguido da chave.
- Os dois modelos, `claude-haiku-5-5` e `claude-opus-5-5`, estão na tabela de preços da 1.108.21:
  o bloco da Anthropic não precisa de `model_info`.

**DeepSeek (aula 2.9)**, na [plataforma da DeepSeek](https://platform.deepseek.com):

- O crédito é pré-pago, comprado em **Top up**, a partir de US$ 2 (US$ 2,12 com imposto, na tela
  de 19/12/2026). Em **Usage**, o alerta de saldo baixo (**Balance alert**) vem desligado. Sem
  saldo, a DeepSeek suspende o serviço
  ([termos da plataforma, item 6](https://cdn.deepseek.com/policies/en-US/deepseek-open-platform-terms-of-service.html))
  e a API responde `402 Insufficient Balance`
  ([códigos de erro](https://api-docs.deepseek.com/quick_start/error_codes)).
- Crie um projeto só para o curso: em **Projects**, **Create project**. Nas configurações do
  projeto (**Project settings**), ligue o **Project monthly spending limit** e defina o valor: é o
  primeiro teto de gasto. A tela do limite avisa "Charges above the limit still apply" (o que passar do
  limite ainda é cobrado); se ele bloqueia as requisições ou só avisa não foi medido. O segundo
  teto é o saldo: recarregue só o que pretende gastar no curso.
- Em **API keys**, **Create new API key**: dê um nome e, em **Select a project**, escolha o projeto
  do curso. A chave aparece uma vez só. A tela não tem permissões restritas nem prazo de validade:
  o que limita a chave é o projeto e o saldo. No `.env`: `DEEPSEEK_API_KEY=` seguido da chave.
- Os dois modelos, `deepseek-flash` e `deepseek-v4-pro`, estão na tabela de preços da 1.108.21,
  com o preço de pico e o de fora do pico: o bloco da DeepSeek não precisa de `model_info`, e o
  gateway escolhe o preço pela hora da requisição.
- No horário de pico o preço dobra: em Brasília, das 22h à 1h de domingo a quinta e das 3h às 7h
  de segunda a sexta. A DeepSeek publica o horário em UTC: das 1h às 4h e das 6h às 10h, de segunda
  a sexta. Nos feriados chineses vale o preço fora do pico o dia todo, mas a tabela do gateway não
  conhece esses feriados: nesses dias, o custo mostrado é o dobro do cobrado
  ([preços](https://api-docs.deepseek.com/quick_start/pricing), consultados em 19/12/2026).
- Os dois modelos raciocinam por padrão, e o raciocínio conta como tokens de saída
  ([modo de raciocínio](https://api-docs.deepseek.com/guides/thinking_mode/)). Com `max_tokens`
  baixo, a resposta pode voltar com `content` vazio: o raciocínio gastou os tokens. A requisição
  deste README não define limite. Na gravação da aula (19/12/2026, fora do pico), o **Logs**
  mostrou para a requisição deste README: `deepseek-flash` US$ 0,000103 (40 tokens de entrada e
  162 de saída, raciocínio incluído); `gpt-6-luna` US$ 0,000045 e 0,000049; `claude-haiku-5-5`
  US$ 0,000166 a 0,000168.
- Opcional: para desligar o raciocínio, acrescente `"thinking": {"type": "disabled"}` ao corpo da
  requisição (ou `"reasoning_effort": "none"`); o gateway repassa o campo à DeepSeek. Medido na
  1.108.21, fora do pico, com só o bloco da DeepSeek ativo: o `deepseek-flash` caiu de
  US$ 0,00011 a 0,00017 para US$ 0,00007 a 0,00012 por requisição, e a resposta ficou mais longa.
  Mesmo assim, ele segue acima do `gpt-6-luna` (US$ 0,00004 a 0,00005).
- A política de privacidade da DeepSeek (atualizada em 10/02/2026, consultada em 19/12/2026) diz
  que os dados pessoais são coletados, processados e guardados na China
  ([política de privacidade](https://cdn.deepseek.com/policies/en-US/deepseek-privacy-policy.html)).
  Não mande dado pessoal real nas requisições do curso; o Módulo 5 mostra como barrar isso no
  gateway. Este curso não dá orientação jurídica.

## Subir

Antes, faça a [aula 2.1](../2.1-preparar-o-ambiente/README.md): é ela que cria o `.env`. A partir
da raiz do repositório:

```bash
cd aulas/2.6-seus-provedores
docker compose up -d --wait
```

Se o `cd` disser que a pasta não existe (`no such file or directory`), o terminal ainda está na
pasta da aula anterior: volte para a raiz com `cd ../..` e repita.

Como veio, sem nenhum bloco ativo, tudo responde pelo simulado.

## Ligar um provedor

1. Confira que a chave do provedor está no `.env` (por exemplo, `OPENAI_API_KEY=` seguido da chave).
2. No `config.yaml`, tire o comentário do bloco desse provedor **nos dois grupos**: apague só o `#` e o espaço
   depois dele, em todas as linhas do bloco (cinco; no bloco da OpenAI em `pesquisa-forte`, nove,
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

A aplicação pede `atendimento-rapido`, e o campo `model` da resposta devolve esse mesmo nome.
Com o bloco da Anthropic ativo, a requisição não muda: ela continua no formato da OpenAI, e o
gateway traduz para a API da Anthropic
([Anthropic no LiteLLM](https://docs.litellm.ai/docs/providers/anthropic)). Quem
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
coisas diferentes. A resposta está em [`aulas/2.6-exercicio-resposta`](../2.6-exercicio-resposta/); tente
antes de abrir.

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

Saída de exemplo, com uma chave vencida da OpenAI e chaves inválidas da Anthropic e da DeepSeek:

```text
AnthropicException - {"type":"error","error":{"type":"authentication_error","message":"invalid x-api-key"}
DeepseekException - Authentication Fails, Your api key: ****abcd is invalid (request_id: 124400bb-48b5-4d9f-8f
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
