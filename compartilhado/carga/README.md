# Gerador de carga

Um script ([carga.js](carga.js)) que manda pedidos para `/v1/chat/completions` do gateway e resume o que o cliente viu. Roda no [k6](https://k6.io/), na imagem `grafana/k6:2.4.0` fixada por digest no [carga.yaml](../compose/carga.yaml). Não precisa instalar nada.

Por padrão a taxa é constante, com o executor [constant-arrival-rate](https://grafana.com/docs/k6/latest/using-k6/scenarios/executors/constant-arrival-rate/). É a **carga aberta**: o k6 continua disparando `TAXA` pedidos por segundo mesmo que o gateway fique lento. Há também [rampa de taxa e concorrência fixa](#modos-de-carga).

## Como usar

Com o laboratório no ar, rode na pasta da aula. Antes da aula 4.1, que cria as chaves virtuais, a chave é a master key, lida do `.env` sem aparecer na tela:

```bash
export CHAVE="$(sed -n 's/^LITELLM_MASTER_KEY=//p' ../../.env | tr -d '\r\n')"
docker compose run --rm -T -e CHAVE -e TAXA=5 -e DURACAO=60s carga
```

- `-e CHAVE`, sem valor, repassa a variável do seu shell. A chave não aparece no comando do Docker.
- A partir da 4.1, use a chave virtual do time. Para não deixar o valor no histórico do shell, use `read -rs CHAVE && export CHAVE` e cole a chave.
- `-T` faz o Compose não colorir a saída nem usar códigos ANSI.
- O serviço `carga` não sobe no `up`. Só roda com o `run`.
- O modelo pedido precisa existir no gateway, e a chave precisa ter acesso a ele.

A forma curta acima vale nas pastas de aula cujo `compose.yaml` inclui o bloco; a primeira é a [3.2](../../aulas/3.2-estrategias-de-roteamento/README.md#ver-no-grafana). Numa pasta que não inclui, com o laboratório já no ar:

```bash
COMPOSE_IGNORE_ORPHANS=true docker compose -p acme-ai-gateway \
  -f ../../compartilhado/compose/carga.yaml run --rm -T -e CHAVE carga
```

O `-p acme-ai-gateway` coloca o k6 na mesma rede do laboratório. O `COMPOSE_IGNORE_ORPHANS` cala o aviso sobre os outros contêineres do projeto. As outras variáveis entram do mesmo jeito, com `-e`, antes do nome `carga`.

No `compose.yaml` de uma aula, o bloco entra numa entrada própria do `include`, sem `project_directory` (ele tem caminho relativo):

```yaml
include:
  # ...as entradas que a aula já tem
  - path: ../../compartilhado/compose/carga.yaml
```

## Variáveis

Passe com `-e NOME=valor`. Variável vazia vale o padrão.

| Variável | Padrão | Efeito |
|---|---|---|
| `CHAVE` | obrigatória | antes da aula 4.1, a master key do `.env`; a partir dela, a chave virtual do time |
| `MODELO` | `atendimento-rapido` | modelo pedido (time Pesquisa: `pesquisa-forte`) |
| `TAXA` | `2` | pedidos por segundo, inteiro a partir de 1 |
| `TAXA_FINAL` | vazia | liga a rampa: a taxa vai de `TAXA` até este valor ao longo da `DURACAO` |
| `VUS` | vazia | liga a concorrência fixa: este número de pedidos simultâneos, até 1000. Não use junto com `TAXA` ou `TAXA_FINAL` |
| `DURACAO` | `30s` | tempo de envio, como `30s`, `2m` ou `1m30s`; mínimo de 1s |
| `TIMEOUT` | `30s` | quanto o cliente espera cada resposta; mesmo formato |
| `MAX_TOKENS` | `20` | `max_tokens` de cada pedido, inteiro a partir de 1 |
| `STREAM` | `0` | `1` pede a resposta em streaming, com o uso de tokens no fim (`stream_options.include_usage`). Necessário para o gateway medir o tempo até o primeiro token (TTFT). A latência do resumo continua sendo a da resposta inteira |
| `URL` | `http://litellm:4000` | endereço do gateway dentro da rede do compose |
| `TESTID` | o nome do modelo | marca a rodada no painel do k6 |
| `K6_OUT` | vazia | `experimental-prometheus-rw` manda a visão do cliente ao Prometheus ([remote write](https://grafana.com/docs/k6/latest/results-output/real-time/prometheus-remote-write/)). Só com o perfil de [observabilidade](../observabilidade/README.md) no ar. O k6 2.4.0 avisa que essa saída está obsoleta e será removida no k6 v3. No fim da carga, as séries são marcadas como encerradas (`K6_PROMETHEUS_RW_STALE_MARKERS`, já ligado no bloco): no Prometheus, veja-as num intervalo de tempo, não na consulta instantânea |

## Modos de carga

| Modo | Como ligar | Modelo | Para quê |
|---|---|---|---|
| taxa constante | `TAXA` (padrão) | aberto | demonstrar falha, limite e painéis |
| rampa | `TAXA` e `TAXA_FINAL` | aberto | achar a partir de que taxa aparecem erros |
| concorrência fixa | `VUS` | fechado | repetir uma medida com N pedidos simultâneos |

No modelo [aberto](https://grafana.com/docs/k6/latest/using-k6/scenarios/concepts/open-vs-closed/), os pedidos saem no ritmo pedido, responda o gateway ou não. No fechado, um novo pedido só sai depois da resposta: se o gateway fica lento, a carga diminui.

```bash
docker compose run --rm -T -e CHAVE -e TAXA=2 -e TAXA_FINAL=40 -e DURACAO=60s carga
docker compose run --rm -T -e CHAVE -e VUS=50 -e DURACAO=60s carga
```

A rampa usa o executor [ramping-arrival-rate](https://grafana.com/docs/k6/latest/using-k6/scenarios/executors/ramping-arrival-rate/), e a concorrência fixa, o [constant-vus](https://grafana.com/docs/k6/latest/using-k6/scenarios/executors/constant-vus/).

- Na rampa, o resumo mostra a média de req/s e, se houve erro, quando saiu o primeiro pedido que falhou e a taxa naquele momento. É um indício, não o limite exato: um erro isolado conta.
- Na concorrência fixa, o ritmo aparece em `respostas/s` e não há `nao enviadas`.

## Exemplo de saída

```text
carga: atendimento-rapido, 5 req/s por 10s, chave sk-...
Resultado: 51 enviadas em 10,2 s (5,0 req/s; pedido 5), 0 nao enviadas
  sucesso            51 100,0%  ######################################
Latencia (ms)          p50     p95     p99     max
  sucessos             216     225     410     510
  todas                216     225     410     510
Nenhum erro visto pelo cliente.
```

A saída é em ASCII, por isso não tem acentos.

Cada pedido da carga também passa por um [check](https://grafana.com/docs/k6/latest/using-k6/checks/) do k6 chamado `status 200`. Ele não aparece neste resumo nem muda o código de saída: serve para os painéis "Checks" do painel do k6, com `K6_OUT=experimental-prometheus-rw`. Todo pedido sem 200, inclusive o `429` esperado numa aula de limite, conta como check que falhou.

## Como ler

| Linha | O que quer dizer |
|---|---|
| `carga:` | modelo, taxa, duração e a chave mascarada |
| `enviadas em ... s` | quantos pedidos saíram, em quanto tempo, a taxa real e a pedida |
| `nao enviadas` | o `dropped_iterations` do k6: não havia VU (usuário virtual) livre para disparar. Em números grandes, vai para a linha de baixo |
| `sucesso` | respostas 200 |
| `429`, `500`, `503`... | respostas com esse código. Só aparecem se houve alguma |
| `outros` | códigos fora da lista do script |
| `sem resposta` | estouro do `TIMEOUT` ou falha de conexão |
| `interrompidas` | pedidos ainda sem resposta quando a carga foi cortada (Ctrl-C) |
| `Latencia (ms)` | medida no cliente, com tudo incluído (rede, gateway e provedor). `sucessos` conta só os 200; `todas` inclui também os erros e os sem resposta |
| `Erros vistos entre` | do primeiro ao último erro que o cliente recebeu, em segundos desde o início da carga |

A janela de `Erros vistos entre` **não é uma queda contínua**. Pode haver muitos sucessos no meio dela.

Um erro por timeout só é visto quando o `TIMEOUT` vence. Com `TIMEOUT=10s`, a janela começa e termina cerca de 10 s depois dos envios que falharam.

Depois do tempo de envio, o k6 espera as respostas pendentes.

## Usuários virtuais e memória

Os VUs nascem todos antes da carga: `TAXA` x `TIMEOUT` (em segundos) + 1, no máximo 1000. Assim a taxa se mantém mesmo quando as respostas travam. Se a conta passar de 1000, podem aparecer `nao enviadas`: baixe o `TIMEOUT`.

Memória medida do contêiner (macOS, Docker Desktop, amd64): cerca de 64 MiB com 151 VUs e 289 MiB com 1000 VUs.

## Interromper e erros de partida

- **Ctrl-C** encerra a carga e imprime o resumo (código de saída 105).
- Um **segundo Ctrl-C** mata o processo, sem resumo.
- Antes da carga, o script confere o gateway e a chave. Chave recusada, gateway fora do ar ou variável inválida: ele mostra o motivo e para (código de saída 108).
- Chave que já estourou o limite (429) não impede a carga.

## Um exemplo por aula

Os comandos usam a forma curta e supõem a `CHAVE` já exportada.

### 3.5 Laboratório de falha

Derrube o provedor A durante a carga, no grupo `lab-roteamento` (o `simulado` em `order: 1`, o `simulado-b` em `order: 2`):

```bash
docker compose run --rm -T -e CHAVE -e MODELO=lab-roteamento -e TAXA=5 -e DURACAO=60s -e TIMEOUT=10s carga
```

Em outro terminal, na mesma pasta:

```bash
docker compose stop -t 0 simulado
docker compose start simulado
```

O `-t 0` derruba na hora. O simulado não trata o sinal de parada: sem o `-t 0`, ele continua respondendo até o Docker matar o contêiner (cerca de 3 s no Docker Engine 29.9.3; o prazo pode ser maior em outras versões).

O que o cliente vê depende do `config.yaml` do gateway. Com a queda 15 s depois do início e a volta 20 s depois da queda, nos testes do curso: com o gateway no padrão, as requisições enviadas nos 10 s depois da queda esperaram o `TIMEOUT` do cliente, 51 ou 52 de cerca de 300 `sem resposta`, mesmo com o B de pé, no macOS, no Ubuntu e no Fedora; com `num_retries: 0`, `timeout: 3` e `cooldown_time: 5`, nenhuma ficou sem resposta, e as que esperaram o `timeout` no A levaram cerca de 3,3 s (quando há janela lenta, o p95 da carga fica perto de 3,3 s). A duração da janela lenta muda com o sistema: cerca de 5 s no macOS (4 de 5 rodadas), de nenhuma a 5 s no Ubuntu e cerca de 21 s, em três trechos, no Fedora. A tabela está no README da aula 3.5.

### 3.6 Balanceamento

Cinco requisições por segundo durante 60 s no `atendimento-rapido`, com o destino A em `rpm: 60` e o B em `rpm: 600`:

```bash
docker compose run --rm -T -e CHAVE -e TAXA=5 -e DURACAO=60s carga
```

Nos testes do curso:

- **Limites diferentes** (A 60, B 600): o A parou em 60 e o B atendeu o resto (240 ou 241 de 300 a 301), sem erro para o cliente.
- **Os dois em 60**, com o `fallbacks` comentado: 120 com sucesso e o resto com `429` (180 ou 181), recusado na hora, sem chegar a nenhum simulado.

O limite de cada destino vale por 60 s a partir da primeira requisição que ele recebe. Não mande nada ao grupo nos 60 s antes da carga: um teste ou um aquecimento abre a janela mais cedo, ela zera no meio da carga e o A passa de 60. O resumo do k6 não mostra quem atendeu: veja a linha **Sucesso por api_base (aula 3.6)** no Grafana.

### 4.5 Limites de uso

Use uma chave com `rpm_limit` baixo e mande mais do que ele permite. O excesso aparece como `429`:

```bash
docker compose run --rm -T -e CHAVE -e TAXA=2 -e DURACAO=30s carga
```

A janela do LiteLLM é de 60 s, contados a partir do primeiro pedido ([documentação](https://docs.litellm.ai/docs/proxy/users)). Espere um minuto antes de repetir.

### 6.2 Métricas e custo por modelo

Uma carga longa, para os painéis terem dados enquanto você olha:

```bash
docker compose run --rm -T -e CHAVE -e TAXA=2 -e DURACAO=10m carga
```

Para o time Pesquisa, troque a chave e acrescente `-e MODELO=pesquisa-forte`.

## Custo com provedor real

- **Prefira o [simulado](../simulado/README.md).** Ele não cobra nada.
- Com provedor real, **cada pedido é cobrado**.
- O total de pedidos é perto de `TAXA` x duração em segundos. Mantenha esse número pequeno.
- `MAX_TOKENS` é 20 por padrão. Aumente só se precisar.
- Defina um orçamento no time antes de rodar.

## Limites

- O gerador de carga e o gateway rodam na mesma máquina. Os números servem para aprender, **não medem capacidade**.
- Compare só rodadas feitas na mesma máquina.
- As medições de referência do laboratório usaram concorrência fixa (50 requisições simultâneas). Para comparar com elas, use `VUS=50`; os números da taxa constante não são diretamente comparáveis. Com `VUS=50` e a máquina calma, a observabilidade custou cerca de 20% da vazão ([Desempenho](../observabilidade/README.md#desempenho)).
- A saída do k6 não mostra a linha do tempo nem quem atendeu cada pedido. Isso se vê no Grafana (aulas 3.5 e 3.6).

## Licença

- O k6 é [AGPL-3.0](https://github.com/grafana/k6/blob/v2.4.0/LICENSE.md). O curso usa a imagem sem modificação.
- O `carga.js` é MIT, como o código do repositório.
- Este curso não é oficial do LiteLLM nem do k6 ou da Grafana.
