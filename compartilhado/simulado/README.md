# Provedor simulado

Um servidor pequeno ([servidor.py](servidor.py)), escrito em Python só com a biblioteca padrão, que responde como a API da OpenAI em `/v1/chat/completions`, com e sem streaming. Com ele você exercita o gateway sem chave, sem custo e com falhas provocadas quando quiser.

Sem ferramentas no pedido, a resposta é sempre a mesma. Com ferramentas, ele segue um [roteiro fixo](#chamada-de-ferramentas). A contagem de tokens é aproximada (uma palavra, um token). Ele **não mede qualidade de resposta**.

## Arquitetura

```text
cliente ──► LiteLLM (gateway) ──┬──► http://simulado:8000/v1
                                └──► http://simulado-b:8000/v1   (quando o bloco está no compose)
```

Dentro da rede do compose, o endereço é `http://simulado:8000/v1`. Nenhuma porta é publicada: ele não aceita conexão de fora do Docker. Ele também não confere chave.

| Peça | Arquivo | Papel |
|---|---|---|
| Servidor | [servidor.py](servidor.py) | rotas, falhas e respostas |
| Serviço `simulado` | [simulado.yaml](../compose/simulado.yaml) | contêiner do provedor principal |
| Serviço `simulado-b` | [simulado-b.yaml](../compose/simulado-b.yaml) | segundo provedor, para ter para onde fugir quando o primeiro cair |
| Variáveis | [.env.example](../../.env.example) | exemplos para copiar no `.env` |
| Teste | [testar-simulado.sh](testar-simulado.sh) | confere o comportamento do servidor |

### O contêiner

- Imagem `python:3.13-alpine`, fixada por digest.
- O `servidor.py` entra por um volume somente leitura. Não há imagem própria nem build.
- Roda com usuário sem privilégio (`65534`) e sistema de arquivos somente leitura.
- O healthcheck chama `/health` a cada 5 segundos.

## Rotas

| Rota | Resposta |
|---|---|
| `POST /v1/chat/completions` | chat, com ou sem streaming. É a única rota com latência e falhas |
| `GET /v1/models` | lista com um modelo, cujo `id` é o nome do simulado |
| `GET /health` | `{"status": "ok", "nome": "..."}`. Usada pelo healthcheck e fora do log |
| outro caminho com `GET` ou `POST` | 404 |

## Como uma chamada de chat é atendida

1. **Valida o pedido.** Se o corpo não for um JSON com `messages` utilizável (e, se houver `tools`, funções utilizáveis), responde 400.
2. **Registra o texto recebido**, se `SIMULADO_REGISTRAR_TEXTO=1`.
3. **Espera a latência** (`SIMULADO_LATENCIA_MS`, padrão 200 ms).
4. **Sorteia um timeout** (`SIMULADO_TIMEOUT_TAXA`). Se cair, espera mais `SIMULADO_TIMEOUT_MS` e continua.
5. **Sorteia um erro.** Com `SIMULADO_INDISPONIVEL=1`, sempre 503. Senão, um único sorteio decide entre 429, 500 e sucesso.
6. **Responde**, em JSON ou em streaming, conforme o campo `stream` do pedido.

Duas consequências dessa ordem:

- As taxas de erro se somam. Com `SIMULADO_TAXA_429=0.2` e `SIMULADO_TAXA_500=0.3`, cerca de metade das chamadas falha.
- O sorteio de timeout é separado. Depois da espera, a chamada ainda pode terminar em sucesso ou erro. Os erros, inclusive o 503, também só saem depois da latência.

## Respostas

### Sem streaming

Sem ferramentas no pedido, o texto é sempre `Resposta fixa do provedor <nome>. Nenhum modelo real foi chamado.`

```json
{
  "id": "chatcmpl-<aleatório>",
  "created": 1700000000,
  "model": "simulado",
  "object": "chat.completion",
  "choices": [
    {
      "index": 0,
      "message": {
        "role": "assistant",
        "content": "Resposta fixa do provedor simulado. Nenhum modelo real foi chamado."
      },
      "finish_reason": "stop"
    }
  ],
  "usage": { "prompt_tokens": 4, "completion_tokens": 10, "total_tokens": 14 }
}
```

O campo `model` repete o que veio no pedido. Os valores de `created` e `prompt_tokens` são ilustrativos.

### Com streaming

A resposta vem como eventos SSE (`text/event-stream`), com objetos `chat.completion.chunk`, nesta ordem:

1. um pedaço com `role: assistant` e conteúdo vazio;
2. um pedaço por palavra, a cada 20 ms;
3. um pedaço vazio com `finish_reason: stop`;
4. um pedaço com `usage` e `choices` vazio, só se o pedido trouxer `stream_options.include_usage` ou se `SIMULADO_USAGE_SEMPRE=1`;
5. `data: [DONE]`.

### Chamada de ferramentas

Com `tools` no pedido, o simulado faz o papel de um modelo que usa ferramentas ([tool calling](https://developers.openai.com/api/docs/guides/function-calling)), com um roteiro fixo:

| Última mensagem do pedido | Resposta |
|---|---|
| do usuário | `tool_calls` pedindo a **primeira** ferramenta da lista, com `finish_reason: tool_calls` |
| resultado de ferramenta (`role: tool`) | texto `Resposta do provedor <nome> a partir da ferramenta: <resultado>`, com `finish_reason: stop` |

Os argumentos preenchem só os campos obrigatórios do schema: campo de texto recebe o texto do usuário; com `enum`, o primeiro valor; número, `0`; booleano, `false`; lista e objeto, vazios. Com `tool_choice: none`, ele não pede ferramenta. Outros valores de `tool_choice` são ignorados.

Nenhum modelo decide nada: serve para exercitar o caminho do agente no gateway sem chave e sempre do mesmo jeito.

Com streaming, vem um pedaço com o nome da ferramenta, depois os argumentos aos pedaços e o `finish_reason`.

### Contagem de tokens

Uma palavra vale um token, somando o texto de todas as mensagens do pedido. Em conteúdo dividido em partes, só o texto conta. Na saída conta o texto gerado (ou os argumentos da chamada de ferramenta): a resposta fixa tem sempre 10 tokens.

Não é a contagem de um modelo real, mas é previsível: dá para conferir na mão o uso e o custo que o gateway registrar.

### Erros

| Status | `type` | Mensagem |
|---|---|---|
| 400 | `invalid_request_error` | pedido inválido |
| 404 | `not_found_error` | rota não existe |
| 429 | `rate_limit_error` | limite de uso excedido (simulado) |
| 500 | `server_error` | erro interno (simulado) |
| 503 | `server_error` | provedor indisponível (simulado) |

O corpo segue o formato `{"error": {"message": ..., "type": ..., "code": ...}}`. Um pedido com streaming que cai em erro recebe esse JSON, sem abrir o fluxo.

## Comportamento

Defina no `.env`. Sem a variável (ou com ela vazia), vale o padrão.

| Variável | Padrão | Efeito |
|---|---|---|
| `SIMULADO_LATENCIA_MS` | 200 | espera antes de responder o chat |
| `SIMULADO_TAXA_500` | 0 | fração de erros 500, de 0 a 1 |
| `SIMULADO_TAXA_429` | 0 | fração de erros 429, de 0 a 1 |
| `SIMULADO_INDISPONIVEL` | 0 | `1` responde 503 a toda chamada de chat |
| `SIMULADO_PORTA` | 8000 | porta em que escuta (só para testes fora do Docker) |
| `SIMULADO_REGISTRAR_TEXTO` | 0 | `1` escreve no log o texto recebido |
| `SIMULADO_TIMEOUT_TAXA` | 0 | fração de chamadas, de 0 a 1, que demoram `SIMULADO_TIMEOUT_MS` antes de responder |
| `SIMULADO_TIMEOUT_MS` | 60000 | quanto essas chamadas esperam, em ms (use mais que o timeout do cliente) |
| `SIMULADO_USAGE_SEMPRE` | 0 | `1` manda o uso de tokens em todo streaming, mesmo sem `include_usage` |

Um valor numérico inválido ou fora do intervalo impede o servidor de subir, e o log diz qual variável corrigir.

Com `SIMULADO_INDISPONIVEL=1`, o `/health` e o `/v1/models` do simulado continuam respondendo 200, e o contêiner segue saudável.

O segundo simulado (`simulado-b`), usado nas aulas de fallback, tem as mesmas variáveis com o prefixo `SIMULADO_B_`. A porta não é configurável pelo compose em nenhum dos dois.

Depois de mudar o `.env`, rode na pasta da aula:

```bash
docker compose up -d --wait
docker compose logs simulado | tail -5
```

O Compose recria só o contêiner que mudou, sem rebuild. A primeira linha do log mostra os valores em uso.

## Cenários de teste

| Cenário | Configuração | O que o simulado faz |
|---|---|---|
| Caminho normal | padrões | responde 200 depois de 200 ms |
| Provedor lento | `SIMULADO_LATENCIA_MS=3000` | toda chamada de chat demora 3 s |
| Limite de uso | `SIMULADO_TAXA_429=0.3` | cerca de 30% das chamadas recebem 429 |
| Instabilidade | `SIMULADO_TAXA_500=0.3` | cerca de 30% das chamadas recebem 500 |
| Indisponível, mas no ar | `SIMULADO_INDISPONIVEL=1` | todo chat recebe 503 |
| Queda de verdade | `docker compose stop simulado` | a conexão falha |
| Timeout | `SIMULADO_TIMEOUT_TAXA=0.2` | cerca de 20% das chamadas esperam mais 60 s |
| Reserva disponível | falha no `simulado`, `simulado-b` nos padrões | serve de destino para um fallback configurado no gateway |
| Dado que saiu do gateway | `SIMULADO_REGISTRAR_TEXTO=1` | escreve no log o texto como chegou |
| Uso em streaming | `SIMULADO_USAGE_SEMPRE=1` | manda `usage` em todo streaming |

Para simular uma queda de verdade, pare o contêiner e depois ligue de novo:

```bash
docker compose stop simulado
docker compose start simulado
```

## Logs

- A primeira linha mostra os valores em uso.
- Cada chamada gera uma linha com o nome do simulado, a rota e o status. O healthcheck não aparece.

Se o cliente desistir antes da resposta (timeout menor que a latência), o log pode mostrar `simulado: o cliente desistiu antes da resposta` depois de uma linha com `200` (o status é registrado antes do envio, então o `200` não garante que a resposta chegou, e sem streaming o aviso às vezes nem aparece).

## Quem atendeu

Toda resposta do simulado traz o cabeçalho `x-simulado-nome`, com o nome do provedor (`SIMULADO_NOME`). Numa chamada de chat, o gateway repassa esse cabeçalho com o prefixo `llm_provider-`. Serve para ver qual simulado respondeu, por exemplo num fallback.

Com o modelo `atendimento-rapido` do [exemplo de config.yaml](#no-configyaml-do-gateway) configurado, rode na pasta da aula:

```bash
LITELLM_MASTER_KEY="$(sed -n 's/^LITELLM_MASTER_KEY=//p' ../../.env | tr -d '\r\n')"
curl -si http://localhost:4000/v1/chat/completions \
  -H "Authorization: Bearer $LITELLM_MASTER_KEY" \
  -H "Content-Type: application/json" \
  -d '{"model": "atendimento-rapido", "messages": [{"role": "user", "content": "ola"}]}' \
  | grep -i x-simulado
```

A saída esperada é `llm_provider-x-simulado-nome: simulado`.

O `GET /v1/models` do gateway não serve para isso: ele não traz o cabeçalho.

O nome também aparece no texto da resposta. No compose, ele é fixo: `simulado` e `simulado-b`.

## Ver o que o provedor recebeu

Com `SIMULADO_REGISTRAR_TEXTO=1`, o log mostra o texto de cada mensagem como chegou, o que permite conferir se um dado foi mascarado antes de sair do gateway:

```bash
docker compose logs simulado | grep recebeu
```

Use só dados fictícios: o texto fica gravado no log do contêiner. Desligue depois (`0`).

## No config.yaml do gateway

O LiteLLM trata o simulado como um provedor compatível com a OpenAI ([documentação](https://docs.litellm.ai/docs/providers/openai_compatible)):

```yaml
model_list:
  - model_name: atendimento-rapido
    litellm_params:
      model: openai/simulado
      api_base: http://simulado:8000/v1
      api_key: sem-chave
```

| Campo | Para que serve |
|---|---|
| `model_name` | nome que o cliente pede ao gateway |
| `model` | o prefixo `openai/` manda o LiteLLM falar o protocolo da OpenAI |
| `api_base` | endereço do simulado na rede do compose |
| `api_key` | qualquer texto: o simulado não confere |

## Como testar

O [testar-simulado.sh](testar-simulado.sh) sobe contêineres descartáveis com a mesma imagem (por digest) e o mesmo `servidor.py` do compose, em `127.0.0.1` numa porta aleatória. Não toca no `.env` e remove os contêineres no fim.

| Caso | O que confere |
|---|---|
| 1. JSON normal | status, texto, tokens, cabeçalho com o nome e 400 em pedido inválido |
| 2. Streaming | `[DONE]`, `finish_reason` e `usage` com e sem `include_usage` |
| 3. Uso sempre | `usage` no streaming sem `include_usage` |
| 4. Erros | 503, 500 e 429, com corpo de erro |
| 5. Latência | a resposta demora o configurado |
| 6. Timeout | a chamada sorteada espera e depois responde |
| 7. Recriação | outra variável muda o comportamento com a mesma imagem |
| 8. Valores inválidos | o servidor não sobe e a mensagem cita a variável |
| 9. Cliente que desiste | o log não mostra traceback e o servidor continua respondendo |
| 10. Ferramentas | pede a primeira ferramenta, com e sem streaming; cita o resultado; respeita `tool_choice: none`; 400 sem mensagem |

```bash
sh compartilhado/simulado/testar-simulado.sh
```

Precisa de `docker` e `curl`. Sem o Docker, `--local` roda o mesmo teste com o `python3` da máquina, numa porta alta própria:

```bash
sh compartilhado/simulado/testar-simulado.sh --local
```

## O que ele não faz

- Não chama modelo nenhum nem mede qualidade de resposta.
- Não escolhe ferramenta: pede sempre a primeira, uma por vez.
- Não conta tokens como um modelo real.
- Não confere chave.
- Não manda os cabeçalhos de limite do provedor (`x-ratelimit-remaining-*`).
- Não oferece outras rotas da API da OpenAI além das listadas em [Rotas](#rotas).
- Não garante que um provedor real se comporte do mesmo jeito.

## Que padrão ele segue

O simulado é um **fake**, um tipo de *test double*: uma implementação de verdade, mas simplificada, no lugar do provedor real ([Fowler](https://martinfowler.com/bliki/TestDouble.html), [xUnit Patterns](http://xunitpatterns.com/Fake%20Object.html)). Como roda num servidor separado, também é **virtualização de serviço** ([definição](https://en.wikipedia.org/wiki/Service_virtualization)). As taxas de 429/500, o 503 total, a latência e o timeout são **injeção de falhas**, a técnica do [chaos engineering](https://principlesofchaos.org/). Ele **não** é teste de contrato ([Pact](https://docs.pact.io/)): não confere o contrato com o provedor real nem a qualidade da resposta.

## Aviso: flags de mock do LiteLLM não funcionam no proxy

`mock_testing_fallbacks`, `mock_testing_context_fallbacks` e `mock_testing_content_policy_fallbacks` são descartados pelo proxy desde a v1.85.0 e não têm efeito na 1.108.21, a versão do curso. Só valem em chamadas diretas ao `litellm.Router`, no SDK. A documentação manda testar o fallback provocando um erro real do provedor, que é o que o simulado faz ([reliability](https://docs.litellm.ai/docs/proxy/reliability), [notas da 1.85.0](https://docs.litellm.ai/release_notes/v1.85.0/v1-85-0)). Guias de terceiros ainda ensinam esses flags pelo proxy: não siga.

Não confirmado na 1.108.21: `mock_timeout` e `mock_response` pelo proxy.

## Por que não uma ferramenta pronta

Pesquisa feita em 01/12/2026. Nenhuma alternativa gratuita reúne o que o curso usa: nome distinguível por instância (`x-simulado-nome`), contagem de tokens previsível (uma palavra, um token), 503 total, timeout por taxa e controle por variável de ambiente sem rebuild, sem dependências nem cadastro.

| Alternativa | Licença | Por que não substitui |
|---|---|---|
| [aimock](https://github.com/copilotkit/llmock) | MIT | A mais próxima: streaming, 429/500 por taxa e latência. Não confirmei o 503 nem o nome por instância; a contagem de tokens não é previsível |
| [llmposter](https://github.com/skilldoai/llmposter) | AGPL-3.0 | Licença incompatível com um repositório MIT |
| [WireMock](https://wiremock.org/docs/simulating-faults/), [MockServer](https://mock-server.com/mock_server/ai_protocol_mocking.html) | Apache-2.0 | Exigem JVM; streaming fraco no WireMock; falha aleatória pede extensão |
| Ollama, llama.cpp, LocalAI, vLLM | MIT / Apache-2.0 (não reconferido) | Respostas não determinísticas, sem injeção de falha, imagens grandes |
| [mockllm](https://github.com/StacklokLabs/mockllm) | Apache-2.0 | Projeto arquivado em 10/11/2026 |
| `fake-openai-endpoint` do LiteLLM ([load test](https://docs.litellm.ai/docs/load_test)) | sem licença clara no repo de exemplo | Depende de serviço externo; sem 500 nem 503 |
