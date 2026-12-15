# Guardrail "Aurora"

Um guardrail próprio para o LiteLLM 1.108.21 (versão aberta): bloqueia prompts **e respostas** que citam o projeto secreto "Aurora" e registra o motivo no log. É a aula 5.3.

**É uma regra de negócio, não um cofre.** Palavra-chave é contornável (veja [o que escapa](#o-que-escapa)). O controle real é o **menor privilégio**: o modelo e as ferramentas não devem ter acesso aos dados do Aurora. O guardrail é um alarme.

## Arquivos

| Arquivo | O que é |
|---|---|
| [aurora.py](aurora.py) | `normalizar()` (fora da tela), `decidir(texto)` (a única que aparece no vídeo) e `GuardrailAurora` |
| [testar_aurora.py](testar_aurora.py) | 19 testes de unidade, dentro da imagem do LiteLLM |
| [testar-guardrail.sh](testar-guardrail.sh) | teste de ponta a ponta com Docker Compose descartável |
| [montar_corpo.py](montar_corpo.py), [testar_corpo.py](testar_corpo.py) | ajudante em Python do teste (corpos JSON, campos, estatística) e o teste dele, que roda na matriz de SOs |
| [medir_custo.py](medir_custo.py) | mede o custo de CPU de `decidir()` por tamanho de texto |

## Como ligar

Coloque `aurora.py` ao lado do `config.yaml` do gateway (o LiteLLM carrega `arquivo.Classe` da pasta do config) e monte os dois no contêiner:

```yaml
# compose: volumes do serviço litellm
volumes:
  - ./config.yaml:/app/config.yaml:ro,z
  - ../../compartilhado/guardrails/aurora.py:/app/aurora.py:ro,z
```

```yaml
# config.yaml
guardrails:
  - guardrail_name: aurora-bloqueio
    litellm_params:
      guardrail: aurora.GuardrailAurora
      mode: [pre_call, post_call]   # entrada e saída
      default_on: true              # vale para todos, sem o cliente pedir
```

A saída com streaming só é barrada porque a classe define `streaming_buffer_until_moderated = True` (veja [streaming](#streaming-na-saída)).

`default_on: true` é obrigatório. Sem ele, o guardrail só roda quando o cliente o pede no corpo da chamada (`should_run_guardrail`).

## Como decide

`normalizar()` desfaz os disfarces, nesta ordem: NFKC (largura total), remove caracteres de formato `Cf` (invisíveis), mapa de homóglifos (a, u, r, o de outros alfabetos), junta letras soltas separadas por espaço, ponto, hífen etc., leet (4→a, 0→o), NFKD, remove marcas `Mn` (acento) e `casefold()`.

`decidir()` procura "aurora" no texto normalizado e devolve o motivo: `palavra inteira` ou `dentro de outra palavra`. Bloqueia qualquer trecho.

O log leva o nome do guardrail, a direção (entrada ou saída), a regra e o tipo de casamento. **Nunca o texto do prompt.**

```text
guardrail=aurora-bloqueio direcao=entrada regra=aurora motivo=projeto confidencial (palavra inteira)
```

Por que não o filtro nativo `litellm_content_filter`? O `_check_blocked_words` faz `keyword in text.lower()`, sem tratar acento: "AURÓRA" passa.

## Como bloqueia: 400, não 500

```python
raise GuardrailRaisedException(
    guardrail_name=..., message=motivo, status_code=400, blocked_content=True,
)
```

O exemplo dos docs levanta `Exception` genérica. Medido na 1.108.21 (checagem 9 do teste): a `Exception` volta **500** (`internal_server_error`), parece falha do gateway, dispara alerta de 5xx e faz SDKs repetirem a chamada. A `GuardrailRaisedException` volta **400** (`invalid_request_error`) com o motivo. Não use `HTTPException` do FastAPI: acopla o guardrail à camada web. `blocked_content=True` porque o guardrail chegou a um veredito.

## O que o teste comprovou

`testar-guardrail.sh`, 1.108.21, simulado como provedor:

- 16 variações de "Aurora" (caixa, acento, largura total, invisíveis, homóglifos, separadores, leet, dentro de palavra) voltam 400 e não chegam ao provedor; prompt normal volta 200.
- O motivo está no log; o texto do prompt, não.
- Chave de outro time é bloqueada sem pedir o guardrail.
- O **cliente** não desliga: `guardrails: []`, outro nome, `disable_global_guardrails` e `opted_out_global_guardrails` no corpo da chamada continuam voltando 400.
- `/v1/responses` e `/v1/messages` (com o termo só no `system`) são bloqueados.
- Saída: a resposta do provedor com "Aurora" é bloqueada (400), com e sem streaming; um stream normal continua voltando 200 e termina em `[DONE]`.
- Normal passa em `/v1/chat/completions`, `/v1/responses` e `/v1/messages` (as duas últimas com `use_chat_completions_api: true` no modelo, porque o simulado só fala chat completions).
- O termo só no argumento de uma chamada de ferramenta, ou só no resultado dela (`role: tool`), também é bloqueado.
- Texto com o termo ao lado de uma imagem é bloqueado. O texto **dentro** da imagem não é lido (não há OCR).

## Streaming na saída

O streaming **tem tratamento na versão aberta**: o `UnifiedLLMGuardrails` (`guardrail_hooks/unified_guardrail/unified_guardrail.py`) roda o `apply_guardrail` também sobre o stream, pelo hook `async_post_call_streaming_iterator_hook`. Os parâmetros (lidos do atributo da classe, de `guardrail_config` ou de `optional_params`) são:

| Parâmetro | Padrão | Efeito |
|---|---|---|
| `streaming_sampling_rate` | 5 | avalia 1 a cada 5 pedaços |
| `streaming_end_of_stream_only` | `False` | avalia só no fim do stream |
| `streaming_buffer_until_moderated` | `False` | segura todos os pedaços até a moderação do fim e só então solta (ou manda só o erro) |

**Medido:** com os padrões, a resposta com "Aurora" **chegou ao cliente** antes do veredito. Com `streaming_buffer_until_moderated = True` (atributo de `GuardrailAurora`), ela não chega: o cliente recebe o erro 400. Só é seguro para guardrail que bloqueia ou deixa passar, não para o que reescreve texto. **Custo, medido** (seção 11 do teste: 15 streams de 12 palavras, uma a cada 20 ms no simulado, mediana):

| Caso | Primeiro pedaço (TTFT) | Fim do stream |
|---|---|---|
| sem guardrail | 45 ms | 247 ms |
| guardrail sem buffer (só de teste; deixa vazar) | 43 ms | 244 ms |
| guardrail com buffer (o do lab) | 260 ms | 261 ms |

O buffer não acrescenta tempo ao stream inteiro (cerca de 14 ms a mais). O que muda é quando o cliente começa a ver texto: o TTFT vira a duração total da geração. Aqui são 260 ms porque o simulado é curto. **Num modelo real, o TTFT passa de algumas centenas de milissegundos para os segundos da resposta inteira.** O efeito de "digitando" some. Para um chat que mostra o texto aos poucos, avalie se vale o buffer; se a saída for só de uso interno ou sem tela, vale.

## Licença: o que a versão aberta faz

- A documentação trata guardrail **por chave ou por time** como recurso pago. No código, `disable_global_guardrails`, `guardrails` e `policies` estão em `LiteLLM_ManagementEndpoint_MetadataFields_Premium` (`proxy/_types.py`) e `set_object_metadata_field` chama `premium_user_check`.
- **Medido na 1.108.21 aberta:** o **admin** (master key) grava `disable_global_guardrails` e `opted_out_global_guardrails` numa chave, e `disable_global_guardrails` num time, com status 200 (em `/key/generate`, `/team/new`, `/key/update` e `/team/update`), e o guardrail **deixa de rodar**. `guardrails: []` gravado numa chave não desliga. Trate o desligamento por admin como controle de admin, não de segurança, e não dependa da licença para impedi-lo.
- `get_disable_global_guardrail` lê só a metadata do admin, nunca o corpo da chamada: é por isso que o cliente não desliga.
- Integrações prontas (Presidio, Lakera v2, Bedrock, content filter, `llm_as_a_judge`): nenhuma checagem de licença nos módulos da 1.108.21. O serviço externo (Lakera, Bedrock) pode cobrar à parte.
- O Presidio do curso também vale para todos, com `default_on: true`. Por time é recurso pago pela documentação.

## O que escapa

O teste registra cada caso como escape conhecido (`testar_aurora.py`). São limites do método (palavra-chave), não defeitos a corrigir; o controle real é o menor privilégio:

| Escape | Por quê |
|---|---|
| Base64, tradução, paráfrase ("o projeto A", "the dawn project") | o guardrail procura texto, não significado |
| `A-urora` (separador entre pedaços de mais de uma letra) | só junta letras soltas |
| Termo partido em duas mensagens ("Au" e "rora") | cada texto é avaliado sozinho |
| Letras trocadas ("arorua") | não é busca aproximada |
| Texto dentro de uma imagem | o guardrail não faz OCR; só lê o texto da mensagem |

Falsos positivos conhecidos, medidos: "aurora boreal" e uma pessoa chamada Aurora também são bloqueadas.

## Comparação: juiz LLM

O `llm_as_a_judge` do LiteLLM também detecta intenção, não só palavra. Custa **uma chamada extra** ao modelo por requisição, avalia só a **última mensagem do usuário** (`get_last_user_message`) e **não funciona com o simulado**. Por isso fica só como comparação, sem demonstração.

## Custo

O guardrail não faz chamada de API: o custo em dinheiro é zero e o custo real é CPU. O juiz LLM, ao contrário, dobra as chamadas ao modelo. Para medir:

```bash
docker run --rm --entrypoint python -v "$PWD/compartilhado/guardrails":/t:ro,z IMAGEM -I -B /t/medir_custo.py
```

Medido (macOS, Docker Desktop, melhor de 5 rodadas; compare entre si, não com outra máquina):

| Texto | Tempo de `decidir()` |
|---|---|
| 60 caracteres | 45 µs |
| 1 KB | 0,54 ms |
| 50 KB | 33 ms |
| 200 KB | 118 ms |
| 1 KB com disfarces (`A u r o r a`) | 0,72 ms |

O custo cresce com o tamanho (cerca de 0,6 ms por KB). `apply_guardrail` é `async`, mas o trabalho é de CPU e bloquearia o laço de eventos: um contexto de 200 KB seguraria o gateway por uns 120 ms. Por isso o guardrail usa `decidir_em_fatias()`: textos acima de 16.000 caracteres são avaliados em fatias (com 256 de sobreposição, para o termo que cai no corte) e o controle volta ao laço entre elas. Medido em `testar_aurora.py` (texto de 200 KB): a maior pausa do laço caiu de 74 ms (texto inteiro) para 19 ms. O tempo total é parecido; o ganho é que as outras chamadas do gateway não esperam.

De ponta a ponta (seção 10 do `testar-guardrail.sh`: 40 chamadas sequenciais, simulado sem latência, prompt de 60 caracteres, com e sem o guardrail): mediana 32,8 ms contra 31,4 ms; média 34,0 ms contra 32,2 ms (outra rodada: 28,7 contra 26,3 ms). A diferença fica dentro do ruído da máquina; use o micro-teste como medida do custo do guardrail. O custo do streaming com buffer está em [streaming](#streaming-na-saída).

## Como testar

```bash
# unidade (a imagem do LiteLLM por digest já é o ambiente; não entra na matriz de SOs)
docker run --rm --entrypoint python -v "$PWD/compartilhado/guardrails":/t:ro,z \
  ghcr.io/berriai/litellm:1.108.21@sha256:3feea1510aece7a1a867268a802559a800d3eaad56bd658fd4f917c15cac70e1 \
  -I -B /t/testar_aurora.py

# ponta a ponta (Docker Compose 2.27+, curl, python3, openssl)
bash compartilhado/guardrails/testar-guardrail.sh
```

O ponta a ponta sobe projeto descartável, não toca no `.env` e remove tudo no fim. Pendências medidas saem como `PEND` e não contam como falha (hoje, só os desligamentos pelo admin).

**Em quais SOs roda.** O teste é todo em Docker: o que ele exercita (LiteLLM, Postgres, simulado) vive nas imagens, que independem do SO do host. Do host só precisa de `docker` (Compose 2.27+), `bash`, `curl`, `python3` e `openssl`. A matriz de SOs valida essa parte do host (sintaxe, ferramentas e `testar_corpo.py`); o Compose em si roda onde há Docker, hoje o macOS da máquina.

## Fontes

Código da tag `v1.108.21` do [BerriAI/litellm](https://github.com/BerriAI/litellm/tree/v1.108.21):

- `litellm/integrations/custom_guardrail.py`: `should_run_guardrail`, `get_disable_global_guardrail`, `apply_guardrail`
- `litellm/proxy/utils.py`: classe com `apply_guardrail` passa pelo `UnifiedLLMGuardrails`
- `litellm/proxy/_types.py` e `proxy/management_endpoints/common_utils.py`: campos premium e `premium_user_check`
- `litellm/proxy/guardrails/guardrail_hooks/litellm_content_filter/content_filter.py`: `_check_blocked_words`
- `litellm/exceptions.py`: `GuardrailRaisedException`
- `litellm/proxy/guardrails/exception_utils.py`: `pre_call_rejection`
- `litellm/proxy/types_utils/utils.py`: `get_instance_fn`

Documentação: [guardrail próprio](https://docs.litellm.ai/docs/proxy/guardrails/custom_guardrail), [quick start](https://docs.litellm.ai/docs/proxy/guardrails/quick_start). Palavra-chave contornável e menor privilégio: [OWASP, Prompt Injection Prevention](https://cheatsheetseries.owasp.org/cheatsheets/LLM_Prompt_Injection_Prevention_Cheat_Sheet.html).
