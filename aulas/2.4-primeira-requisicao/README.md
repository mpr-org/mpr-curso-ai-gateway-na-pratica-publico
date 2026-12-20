# Aula 2.4 · Primeira requisição

> **Antes de começar:** no repositório do curso, rode `git pull` na `main` para ter a versão mais atualizada.

A mesma pergunta chega ao gateway de dois jeitos: com `curl` e com o SDK oficial da OpenAI. Os dois
pedem `atendimento-rapido`, o nome que a aula 2.3 criou, e quem responde é o provedor simulado.
A aula funciona sem nenhuma chave de provedor.

| Arquivo | O que faz |
|---|---|
| `primeira_requisicao.py` | a requisição com o SDK da OpenAI, apontado para o gateway |
| `compose.yaml` | o laboratório da aula 2.3, sem mudança |

## Subir

Antes, faça a [aula 2.1](../2.1-preparar-o-ambiente/README.md): é ela que cria o `.env`. A partir
da raiz do repositório:

```bash
cd aulas/2.4-primeira-requisicao
docker compose up -d --wait
```

Se o `cd` disser que a pasta não existe (`no such file or directory`), o terminal ainda está na
pasta da aula anterior: volte para a raiz com `cd ../..` e repita.

Se o laboratório da aula 2.3 estiver no ar, nada muda: o estado é o mesmo.

## Requisição com curl

Leia a master key do `.env` para uma variável do terminal, sem mostrá-la na tela:

```bash
LITELLM_MASTER_KEY="$(sed -n 's/^LITELLM_MASTER_KEY=//p' ../../.env | tr -d '\r\n')"
```

Faça a requisição ao gateway no formato da OpenAI:

```bash
curl -s http://localhost:4000/v1/chat/completions \
  -H "Authorization: Bearer $LITELLM_MASTER_KEY" \
  -H "Content-Type: application/json" \
  -d '{"model": "atendimento-rapido",
    "messages": [{"role": "user", "content": "Qual o prazo do pedido 123?"}]}'
```

A resposta é um JSON no formato da OpenAI, com o texto do simulado em `choices` e os tokens em
`usage`. O custo calculado pelo gateway volta no cabeçalho `x-litellm-response-cost`; para vê-lo,
troque `-s` por `-si`.

## Requisição com o SDK da OpenAI

O script roda dentro do contêiner do gateway, que já traz o SDK da OpenAI: você não instala
Python. A chave ele lê do ambiente do próprio contêiner, que já recebe a `LITELLM_MASTER_KEY` do
`.env`; a variável do seu terminal não entra lá. Veja o script:

```bash
cat primeira_requisicao.py
```

Rode dentro do contêiner. O `<` manda o script pela entrada padrão, e o `-T` desliga o terminal
interativo do `exec`; sem ele, o Docker recusa a entrada redirecionada.

```bash
docker compose exec -T litellm python - < primeira_requisicao.py
```

Para trocar uma aplicação que já usa o SDK da OpenAI, mudam duas linhas:

```python
cliente = OpenAI(
    base_url="http://localhost:4000/v1",       # 1. o endereço do gateway
    api_key=os.environ["LITELLM_MASTER_KEY"],  # 2. a chave do gateway
)
```

O resto do código fica igual. O `model` passa a ser um nome do `config.yaml`, e a aplicação não
sabe qual provedor responde por ele.

Nesta aula a chave é a master key, a chave de administrador do gateway. A aplicação de verdade
recebe uma chave virtual, só dela, a partir da aula 4.1.

## Ver na Admin UI

Abra <http://localhost:4000/ui/>, entre como na [aula 2.2](../2.2-subir-o-gateway/README.md#entrar-na-admin-ui)
e vá em **Logs**. As requisições aparecem com o modelo, os tokens e o custo. O custo vem do preço
inventado no `config.yaml` da aula 2.3.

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

**`401`** com **``Malformed API Key passed in. Ensure Key has `Bearer ` prefix.``**: a requisição
saiu sem chave, porque a variável `LITELLM_MASTER_KEY` está vazia neste terminal (cada terminal novo
começa sem ela). Rode de novo o comando que lê o `.env`, na pasta da aula.

**`401`** com **`Invalid API key provided.`**: a chave não é a do `.env` que o gateway leu. Leia o
`.env` de novo; se você mudou a master key, recrie o gateway com `docker compose up -d --force-recreate --wait litellm`
(o `--wait` segura o terminal uns 30 segundos, até o gateway ficar pronto).

**`400`** com **`Invalid model name passed in model=...`**: o nome do modelo não está no
`config.yaml`. Confira a grafia: `atendimento-rapido` ou `pesquisa-forte`.

Mensagens conferidas no LiteLLM 1.108.21.

Referências: [requisições ao proxy com o SDK da OpenAI e com curl](https://docs.litellm.ai/docs/proxy/user_keys)
e [cabeçalhos de resposta](https://docs.litellm.ai/docs/proxy/response_headers).
