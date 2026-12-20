# Aula 2.3 · Anatomia do config.yaml

> **Antes de começar:** no repositório do curso, rode `git pull` na `main` para ter a versão mais atualizada.

Estado no fim da aula: o gateway lê o primeiro `config.yaml` da Acme. Os dois nomes de modelo,
`atendimento-rapido` e `pesquisa-forte`, vão para o provedor simulado. A aula funciona sem nenhuma
chave de provedor.

| Arquivo | O que faz |
|---|---|
| `config.yaml` | a configuração do gateway, em quatro blocos |
| `config.yaml.example` | o mapa completo, só para ler: as cinco seções com as opções mais usadas e as opcionais comentadas, com exemplos fictícios |
| `override.yaml` | monta o `config.yaml` no gateway |
| `compose.yaml` | inclui os blocos compartilhados e o `override.yaml` |

## Os blocos

O `config.yaml` tem quatro blocos. O LiteLLM lê cinco seções principais; a quinta, `environment_variables`, não entra nesta aula.

| Bloco | O que decide | Neste arquivo |
|---|---|---|
| `model_list` | os nomes que a aplicação pede e o modelo que responde por cada um | os dois nomes da Acme, no simulado |
| `router_settings` | como escolher entre os destinos de um mesmo nome | a estratégia padrão, `simple-shuffle` |
| `litellm_settings` | o comportamento de cada requisição | `drop_params`: tira o parâmetro que o provedor não aceita |
| `general_settings` | o próprio gateway | a master key, lida do ambiente |
| `environment_variables` | variáveis de ambiente definidas no próprio arquivo | não usada nesta aula: os segredos ficam no `.env` |

O nome que a aplicação pede (`model_name`) não é o nome do modelo no provedor (`model`). A
aplicação só conhece `atendimento-rapido`; quem responde por ele é decidido aqui.

O preço em `model_info` é inventado: serve só para o custo aparecer na Admin UI.

`os.environ/LITELLM_MASTER_KEY` manda o gateway ler o valor da variável de ambiente. O segredo
fica no `.env`, nunca no `config.yaml`.

Há ainda seções opcionais, que o curso usa só quando precisa: `include`, `guardrails`, `mcp_servers`, `vector_store_registry`, `credential_list`, `callback_settings`, `policies` e `policy_attachments`. O `config.yaml.example`, nesta pasta, mostra cada uma preenchida com
valores fictícios; ele não sobe sozinho e não é lido pelo gateway.

Nomes das seções e das opções conferidos no LiteLLM 1.108.21. Referência:
[configuração do proxy](https://docs.litellm.ai/docs/proxy/configs) e
[todas as opções](https://docs.litellm.ai/docs/proxy/config_settings).

## Subir

Antes, faça a [aula 2.1](../2.1-preparar-o-ambiente/README.md): é ela que cria o `.env`. A partir
da raiz do repositório:

```bash
cd aulas/2.3-anatomia-do-config
docker compose up -d --wait
```

Se o `cd` disser que a pasta não existe (`no such file or directory`), o terminal ainda está na
pasta da aula anterior: volte para a raiz com `cd ../..` e repita.

Se o laboratório da aula 2.2 estiver no ar, o Compose recria só o gateway, agora lendo o
`config.yaml`. O banco continua o mesmo.

## Ver os modelos

Abra <http://localhost:4000/ui/>, entre como na [aula 2.2](../2.2-subir-o-gateway/README.md#entrar-na-admin-ui)
e vá em **Models + Endpoints**. Aparecem `atendimento-rapido` e `pesquisa-forte`. A primeira requisição fica
para a aula seguinte.

## Mudou o config.yaml?

O gateway lê o arquivo só ao iniciar. Depois de editar, recrie o gateway:

```bash
docker compose up -d --force-recreate --wait litellm
```

O `--wait` segura o terminal até o gateway ficar pronto, uns 30 segundos. Sem ele, o comando volta em
poucos segundos e uma requisição feita nesse intervalo não mostra nada na tela.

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

**`container acme-ai-gateway-litellm-1 exited (1)`** e, em `docker compose logs litellm`,
**`yaml.parser.ParserError`**. O `config.yaml` tem um erro de indentação: um espaço a mais ou a
menos muda o bloco. O erro diz a linha (`line 7`); confira os espaços nela e na anterior (dois
por nível, sem tabulação) e recrie o gateway.
