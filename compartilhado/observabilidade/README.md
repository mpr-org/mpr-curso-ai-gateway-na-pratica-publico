# Observabilidade

Métricas, painéis, alerta de orçamento e traces do gateway. Tudo roda em contêineres, no perfil `observabilidade` do Compose, e as portas só são acessíveis pela sua máquina.

Este curso não é oficial. Não há afiliação, patrocínio nem endosso da BerriAI, do projeto LiteLLM, do Prometheus, da Grafana Labs, do OpenTelemetry ou do Jaeger.

## O que sobe

| Serviço | Para quê | Endereço | Entra na aula |
|---|---|---|---|
| `chave-observabilidade` | cria a [chave virtual de leitura](#chave-virtual-automática) e termina | sem porta | 3.2 |
| `prometheus` | coleta o `/metrics/` do gateway e recebe o k6 | <http://127.0.0.1:9090> | 3.2 |
| `grafana` | painéis e alerta | <http://127.0.0.1:3000> | 3.2 |
| `painel-k6` | baixa o painel oficial do k6 e termina | sem porta | 3.2 |
| `plugin-infinity` | baixa o plugin Infinity, confere o SHA-256 e termina | sem porta | 3.2 |
| `otel-collector` | recebe os traces do gateway e entrega ao Jaeger | sem porta na sua máquina | 6.3 |
| `jaeger` | guarda (em memória) e mostra os traces | <http://127.0.0.1:16686> | 6.3 |

`chave-observabilidade`, `painel-k6` e `plugin-infinity` rodam uma vez e saem com código 0. É o esperado.

| Aula | O que usar |
|---|---|
| 3.2 Estratégias de roteamento | Prometheus e Grafana: como o tráfego se divide |
| 3.5 Laboratório de falha | estado dos destinos, cooldown e fallbacks no painel de operação |
| 3.6 Balanceamento | sucessos e falhas por `api_base` |
| 4.5 Limites de uso | 429 por chave e por time |
| 6.2 Métricas e custo por modelo | painel de custo e alerta de orçamento |
| 6.3 Traces | Collector e Jaeger |

| Arquivos | O que são |
|---|---|
| [chave-observabilidade.yaml](../compose/chave-observabilidade.yaml), [prometheus.yaml](../compose/prometheus.yaml), [grafana.yaml](../compose/grafana.yaml), [otel.yaml](../compose/otel.yaml) | blocos compartilhados do Compose |
| [criar_chave.py](criar_chave.py), [baixar_painel_k6.py](baixar_painel_k6.py), [baixar_plugin.py](baixar_plugin.py) | scripts dos três serviços que rodam uma vez, dentro de uma imagem Python |
| [prometheus.yml](../prometheus/prometheus.yml), [collector.yaml](../otel/collector.yaml) | configuração do Prometheus e do Collector |
| [../grafana/provisioning/](../grafana/provisioning/) | fontes de dados, pasta dos painéis e alerta |
| [../grafana/paineis/](../grafana/paineis/) | painéis do curso |
| [LICENCA-painel-litellm.txt](LICENCA-painel-litellm.txt) | aviso MIT da parte do painel de operação que veio do LiteLLM |

## Como incluir no compose da aula

Os blocos de observabilidade entram numa **única entrada** do `include`, com a lista em `path` e o `env_file`. Eles usam caminhos relativos, então não ponha `project_directory` nessa entrada. Exemplo de `compose.yaml` de uma aula a partir da 6.3, com os quatro blocos:

```yaml
name: acme-ai-gateway
include:
  - path:
      - ../../compartilhado/compose/postgres.yaml
      - ../../compartilhado/compose/litellm.yaml
      - override.yaml
    project_directory: .
    env_file: ../../.env
  - path: ../../compartilhado/compose/simulado.yaml
    env_file: ../../.env
  - path:
      - ../../compartilhado/compose/chave-observabilidade.yaml
      - ../../compartilhado/compose/prometheus.yaml
      - ../../compartilhado/compose/grafana.yaml
      - ../../compartilhado/compose/otel.yaml
    env_file: ../../.env
  - path: ../../compartilhado/compose/carga.yaml
    env_file: ../../.env
```

Da 3.2 até antes da 6.3, o `otel.yaml` fica fora da lista, o `otel` fora dos `callbacks` e as variáveis `OTEL_*` fora do `override.yaml`. A fonte de dados Jaeger continua cadastrada no Grafana, sem servidor para responder. Essa combinação sem o `otel.yaml` ainda não foi testada.

A última entrada é o [gerador de carga](../carga/README.md), para os painéis terem dados. Nas aulas com fallback, acrescente o `simulado-b.yaml`.

Nenhuma pasta de aula inclui estes blocos ainda. Por enquanto, quem os exercita é o [teste](#como-testar).

## Antes de subir: versão do Docker

Use o **Docker Engine 28.0.0 ou mais novo** (`docker version`, no campo `Server`). As portas são publicadas em `127.0.0.1`, mas a [documentação do Docker](https://docs.docker.com/engine/network/port-publishing/) avisa que, em versões anteriores à 28.0.0, máquinas no mesmo segmento de rede (L2), como as ligadas ao mesmo switch, conseguem acessar portas publicadas em localhost. O Prometheus, que aceita gravação de métricas, e o Jaeger não pedem senha. Entre a 28.2.0 e a 28.3.2, um reload do `firewalld` (padrão no Fedora, RHEL e CentOS) também deixa essas portas acessíveis pela rede: use a 28.3.3 ou mais nova ([CVE-2025-54388](https://github.com/moby/moby/security/advisories/GHSA-x4rx-4gw3-53p4)). Numa versão afetada, não suba o laboratório em rede compartilhada.

## Como subir

O `.env` precisa da `GRAFANA_ADMIN_PASSWORD`. Se o seu foi criado antes dela existir, rode `compartilhado/ambiente/preparar.sh` de novo: ele só gera o que falta.

Na pasta de uma aula que inclui os blocos:

```bash
docker compose --profile observabilidade up -d --wait
```

Sem o `--profile observabilidade`, nada deste perfil sobe. No `down` vale o mesmo: use o perfil, senão estes serviços ficam no ar ([perfis do Compose](https://docs.docker.com/compose/how-tos/profiles/)).

```bash
docker compose --profile observabilidade down      # para tudo e mantém os volumes
docker compose --profile observabilidade down -v   # apaga também o banco, as métricas e a chave de leitura
```

**O primeiro `up` baixa da internet** as imagens, o plugin [Infinity](https://github.com/grafana/grafana-infinity-datasource) do Grafana (versão 4.1.8, conferido por um [SHA-256 fixo no repositório](baixar_plugin.py); o Grafana não baixa plugin nenhum) e o [painel do k6](https://grafana.com/grafana/dashboards/19665) (revisão 3, com SHA-256 fixo). Se só o painel do k6 não puder ser baixado, o laboratório sobe sem ele. A subida sem o plugin não foi testada.

Para entrar no Grafana, use o usuário `admin` e, como senha, o valor de `GRAFANA_ADMIN_PASSWORD` do `.env`. No macOS, na raiz do repositório, para copiar sem mostrar na tela:

```bash
sed -n 's/^GRAFANA_ADMIN_PASSWORD=//p' .env | tr -d '\r\n' | pbcopy
```

No Linux, troque `pbcopy` por `xclip -selection clipboard` (no Wayland, `wl-copy`). No WSL2, por `clip.exe`.

O Prometheus e o Jaeger não pedem senha. Não publique essas portas na rede.

## Configuração do gateway

Trechos de referência para o `config.yaml` e o `override.yaml` da aula.

### config.yaml

```yaml
model_list:
  - model_name: atendimento-rapido
    litellm_params: { model: openai/simulado, api_base: "http://simulado:8000/v1", api_key: sem-chave }
    # Preço inventado, para o simulado aparecer nos painéis de gasto.
    model_info: { input_cost_per_token: 0.00001, output_cost_per_token: 0.00003 }

litellm_settings:
  callbacks: ["prometheus", "otel"]           # antes da 6.3, só "prometheus"
  prometheus_initialize_budget_metrics: true
  prometheus_exclude_labels: ["client_ip", "user_agent", "user_email"]
  turn_off_message_logging: true
```

| Chave | Efeito |
|---|---|
| `callbacks` | `prometheus` publica o `/metrics/`; `otel` envia os traces ([Prometheus](https://docs.litellm.ai/docs/proxy/prometheus), [OpenTelemetry](https://docs.litellm.ai/docs/observability/opentelemetry_integration)) |
| `prometheus_initialize_budget_metrics` | publica o orçamento também de times e chaves sem tráfego |
| `prometheus_exclude_labels` | tira esses rótulos das métricas. Não muda os traces |
| `turn_off_message_logging` | mantém o texto das mensagens e respostas fora dos logs enviados ao OpenTelemetry |
| `model_info` | [preço próprio](https://docs.litellm.ai/docs/proxy/custom_pricing) por token, de entrada e de saída |

Para a tabela de preços do painel de custo mostrar modelos reais, o laboratório de teste declara grupos que **ninguém chama**:

```yaml
  # dentro de model_list
  - model_name: referencia-openai
    litellm_params: { model: openai/gpt-6-luna, api_key: sem-chave }
  - model_name: referencia-anthropic
    litellm_params: { model: anthropic/claude-haiku-5-5, api_key: sem-chave }
  - model_name: referencia-deepseek
    litellm_params: { model: deepseek/deepseek-flash, api_key: sem-chave }
```

### override.yaml

```yaml
services:
  litellm:
    command: ["--config", "/app/config.yaml", "--port", "4000"]
    environment:
      OTEL_EXPORTER: otlp_http
      OTEL_ENDPOINT: http://otel-collector:4318
      OTEL_SERVICE_NAME: litellm
      OTEL_INSTRUMENTATION_GENAI_CAPTURE_MESSAGE_CONTENT: NO_CONTENT
      LITELLM_LOCAL_MODEL_COST_MAP: "True"
    volumes:
      - ./config.yaml:/app/config.yaml:ro,z
    depends_on:
      simulado:
        condition: service_healthy
```

- As variáveis `OTEL_*` entram junto com o `otel` (aula 6.3).
- `OTEL_INSTRUMENTATION_GENAI_CAPTURE_MESSAGE_CONTENT=NO_CONTENT` precisa ser declarada: na 1.108.21, o padrão é capturar o conteúdo.
- `LITELLM_LOCAL_MODEL_COST_MAP=True` faz o gateway usar o mapa de preços que vem na própria versão. O preço de tabela mostrado é o dessa versão, não o de hoje.

## Chave virtual automática

O Prometheus e o Grafana não usam a chave mestra. A cada `up`, o serviço `chave-observabilidade` confere a chave de apelido `observabilidade-leitura` e cria uma se for preciso. Ela:

- não tem modelos e só pode ler `/metrics` e `/model/info` (`allowed_routes`). Na 1.108.21 isso funciona sem licença;
- fica num volume que só esses serviços montam, e nunca aparece no log;
- aparece na tela de chaves do gateway. O `/model/info` que ela lê mostra os endereços dos provedores (`api_base`), mas não as chaves deles.

O Prometheus relê o arquivo da chave. O Grafana lê **só quando parte**: se a chave for recriada com o Grafana no ar, reinicie-o.

```bash
docker compose --profile observabilidade restart grafana
```

## Painéis

No Grafana, na pasta **AI Gateway**. Eles vêm de arquivos e não podem ser salvos pela tela.

| Painel | Endereço | O que mostra | Aulas |
|---|---|---|---|
| Operação do AI Gateway | <http://127.0.0.1:3000/d/acme-operacao> | linha de visão geral, requisições e falhas, tráfego por destino, estado dos destinos, cooldown, fallbacks, sucesso por `api_base`, 429 por chave e time, latência, tempo até o primeiro token, erros e gasto por time | 3.2, 3.5, 3.6, 4.5 |
| Custo do AI Gateway | <http://127.0.0.1:3000/d/acme-custo> | preço de tabela (lido ao vivo do `/model/info`), custo efetivo por 1 milhão de tokens, orçamento por time, gasto e tokens por time e grupo | 6.2 |
| k6 (oficial) | <http://127.0.0.1:3000/d/ccbb2351-2ae2-462f-ae0e-f2c893ad1028> | a visão do cliente durante a carga | 3.5 |

O painel de operação parte do [dashboard_v2](https://github.com/BerriAI/litellm/tree/v1.108.21/cookbook/litellm_proxy_server/grafana_dashboard/dashboard_v2) do LiteLLM, com alterações ([aviso de licença](LICENCA-painel-litellm.txt)). Os dois painéis de `x-ratelimit-remaining` do original saíram: só têm dados se o provedor mandar os cabeçalhos de limite, e o simulado não manda.

Se a tabela de preços der 401, a chave de leitura foi recriada com o Grafana no ar: [reinicie o Grafana](#chave-virtual-automática).

O topo do painel de operação tem uma linha de visão geral:

| Quadro | O que diz |
|---|---|
| Taxa de pedidos | pedidos por segundo na rota de chat |
| Pedidos com erro | parte dos pedidos sem status 2xx, 429 incluído. Falha coberta por fallback não conta |
| Latência p95 | latência total no gateway, estimada pelo histograma |
| Requisições em voo | pedidos em andamento, de qualquer rota, inclusive a coleta do `/metrics/`: o repouso não é zero |
| Coleta do gateway | se o Prometheus está conseguindo coletar o gateway |

- Os filtros **Time** e **Grupo pedido**, nos painéis de operação e de custo, não valem para todos os quadros. No de operação, ficam de fora os quadros de destino (deployment), as requisições em voo e a coleta.
- Os links no topo levam de um painel ao outro e, no de operação, ao painel do k6.
- As taxas e os quantis usam a janela automática do Grafana, [`$__rate_interval`](https://grafana.com/docs/grafana/latest/datasources/prometheus/template-variables/): no mínimo 20 s, com a coleta a cada 5 s. A janela cresce quando você amplia o período.
- Os quadros "acumulado" mostram o contador desde a partida do gateway e zeram quando ele reinicia.
- Os quantis saem de faixas fixas de histograma: com o simulado de 200 ms, leia p50 e p95 como aproximações.

### Dados para os painéis

Sem tráfego, os painéis ficam vazios. Use o [gerador de carga](../carga/README.md):

```bash
export CHAVE=sk-...   # chave virtual do time
docker compose run --rm -T -e CHAVE -e TAXA=3 -e DURACAO=2m -e STREAM=1 \
  -e K6_OUT=experimental-prometheus-rw carga
```

- `STREAM=1` é necessário para o tempo até o primeiro token (TTFT): o gateway [só o mede em streaming](https://github.com/BerriAI/litellm/blob/v1.108.21/litellm/integrations/prometheus.py).
- `K6_OUT=experimental-prometheus-rw` manda as métricas do k6 ao Prometheus, para o painel do k6. O k6 2.4.0 avisa que essa saída está obsoleta e será removida no k6 v3. O [repositório de origem do painel 19665](https://github.com/grafana-cold-storage/xk6-output-prometheus-remote) está arquivado.
- `TESTID` separa uma rodada da outra no painel do k6.
- Os quadros "Checks" do painel do k6 mostram o check `status 200` do [carga.js](../carga/carga.js). Todo pedido sem 200 conta como falha.
- Quando a carga termina, as séries do k6 são marcadas como encerradas: veja-as no painel, num período que inclua a rodada.

### Como ler as métricas

| Para | Métrica | Cuidado |
|---|---|---|
| estado do destino | `litellm_deployment_state` | 0 saudável, 1 parcial, 2 fora. O cooldown cria uma segunda série (veja [armadilhas](#limites-e-armadilhas)) |
| sucesso e falha por destino | `litellm_deployment_success_responses_total`, `litellm_deployment_failure_responses_total` | filtre `api_base!=""`: o 429 do `rpm_limit` entra nas falhas com `api_base` vazio |
| fallbacks | `litellm_deployment_successful_fallbacks_total` | rótulos `requested_model`, `fallback_model`, `exception_status` e `exception_class` |
| 429 por chave e time | `litellm_proxy_failed_requests_metric_total{exception_status="429",route="/v1/chat/completions"}` | sem o filtro de `route`, entram falhas de outras rotas, como o `/metrics/` |
| TTFT | `litellm_llm_api_time_to_first_token_metric_bucket` | só em streaming; não tem `api_base` |
| latência | `litellm_request_total_latency_metric_bucket`, `litellm_llm_api_latency_metric_bucket` | total no gateway e chamada ao provedor |
| gasto e tokens | `litellm_spend_metric_total`, `litellm_total_tokens_metric_total` | não têm `model_group` nem `api_base`; use `requested_model` |
| orçamento do time | `litellm_remaining_team_budget_metric`, `litellm_team_max_budget_metric` | rótulos `team` e `team_alias` |

Custo efetivo por 1 milhão de tokens, por modelo pedido, como no painel de custo:

```promql
sum by (requested_model) (rate(litellm_spend_metric_total[$__rate_interval]))
  / sum by (requested_model) (rate(litellm_total_tokens_metric_total[$__rate_interval])) * 1e6
```

O `$__rate_interval` só existe no Grafana. Na tela do Prometheus, troque por um período, como `1m`.

Ele mistura entrada e saída na proporção do seu tráfego. Por isso não é igual a nenhum dos dois preços de tabela.

## Alertas

São duas regras, avaliadas a cada 10 s. O laboratório não configura destino de notificação: veja o estado no Grafana, em **Alerting**.

### Orçamento do time acima de 80%

Vem do arquivo [orcamento.yaml](../grafana/provisioning/alerting/orcamento.yaml):

```promql
1 - (min by (team, team_alias) (litellm_remaining_team_budget_metric)
     / max by (team, team_alias) (litellm_team_max_budget_metric))
```

- Dispara quando o resultado passa de 0,8.
- Só vale para time com orçamento (`max_budget`).
- Dispara na primeira avaliação acima do limite (`for: 0s`), para você ver na hora. O gasto é um acumulado; em alertas de sintoma, como erro ou latência, produção costuma exigir um [período pendente](https://grafana.com/docs/grafana/latest/alerting/guides/best-practices/).
- Sem dados, a regra fica verde, porque time sem orçamento não gera a métrica. Quem avisa que os dados sumiram é a regra abaixo.

### Coleta do gateway caída

Vem do arquivo [coleta.yaml](../grafana/provisioning/alerting/coleta.yaml):

```promql
min(up{job="litellm"}) or vector(0)
```

- Dispara quando o resultado fica abaixo de 1 por 1 minuto: o alvo está fora ou sumiu.
- Também dispara se a própria consulta não devolver dados ou der erro.
- Enquanto ela estiver ativa, não confie nos painéis nem no alerta de orçamento.

### Ver o disparo do orçamento

Para ver o disparo com o simulado, use um time de orçamento baixo e mande pedidos até o gasto passar de 80%. O gasto leva um tempo para ser gravado, e o medidor se atualiza com pedidos novos.

## Traces

Com o `otel` ligado, cada requisição vira um trace. **Procure os traces na tela do Jaeger** (<http://127.0.0.1:16686>): escolha o serviço `litellm`.

No Grafana, a fonte de dados Jaeger também busca e abre os traces (**Explore**).

O laboratório fixa o Jaeger **2.20.0**, que não é a versão mais recente. A 2.21.0 [removeu rotas HTTP v1](https://github.com/jaegertracing/jaeger/pull/9260) que o plugin 13.0.8, do Grafana 13.3.2, usa. Medido com a 2.23.0 e um trace sintético:

| Jaeger | `jaegerEnableGrpcEndpoint` | teste da fonte | lista de serviços | trace por ID | busca |
|---|---|---|---|---|---|
| 2.23.0 | ligada | OK | OK | erro de leitura | 404 |
| 2.23.0 | desligada | 404 | erro | OK | 404 |
| 2.20.0 | ligada | OK | OK | erro de leitura | OK |
| 2.20.0 | desligada (usada) | OK | OK | OK | OK |

O preço da escolha: o Jaeger [só dá suporte à versão minor mais recente](https://github.com/jaegertracing/jaeger/blob/main/SECURITY.md). Na auditoria de 02/12/2026 não foi achado aviso de segurança que atinja a 2.20.0. Reveja ao trocar o Grafana ou o plugin.

O [Collector](../otel/collector.yaml) limita a própria memória com o processador `memory_limiter`: sob pressão, ele recusa dados em vez de crescer.

A raiz é o span `Received Proxy Server Request`. Os filhos mostram as etapas do gateway, como `auth`, `proxy_pre_call` e `router`. O span `self` com `call_type` `make_openai_chat_completion_request` é a chamada ao provedor.

### Como ler um trace de fallback

Medido na 1.108.21, com o destino principal devolvendo 500 e `num_retries: 0`. O trace tem **dois spans `litellm_request`**:

| Span | `litellm.model_group` | O que mostra |
|---|---|---|
| com erro | o grupo principal | a tentativa que falhou, com `error.code`, `error.type` e `error.message` |
| sem erro | o grupo reserva | quem respondeu |

Não existe um span chamado "fallback": você o reconhece pelo par de spans e pela troca de grupo. Com tentativas repetidas (`num_retries` maior que zero) o desenho não foi medido.

Os traces ficam em memória, até 20.000. Eles somem quando o Jaeger para.

## Privacidade

Com `turn_off_message_logging: true` e `NO_CONTENT`, nenhum texto de prompt ou de resposta apareceu nos 276 traces conferidos no laboratório.

Isso **não** deixa os traces anônimos. Os spans ainda levam:

- o e-mail do usuário dono da chave (`metadata.user_api_key_user_email`);
- o IP de quem chamou (`requester_ip_address`);
- o `user_agent`;
- o hash da chave.

Nas métricas, o `prometheus_exclude_labels` do exemplo tira `client_ip`, `user_agent` e `user_email`. Outros rótulos continuam, como `hashed_api_key`, `user` e `end_user`. Nos painéis, use o apelido (`api_key_alias`, `team_alias`), nunca o hash.

Use só dados fictícios. O que não registrar é o assunto da aula 6.5.

## Isto é um laboratório

O Prometheus guarda 2 dias ou 512 MB, o Jaeger guarda em memória e não há alta disponibilidade. Os serviços longos e os dois de execução única rodam sem capacidades do Linux (`cap_drop: [ALL]` no Prometheus, no Grafana, no Collector, no Jaeger e neles) e com `no-new-privileges`. Para usar algo parecido em produção, falta pelo menos:

| Tema | No laboratório | Em produção |
|---|---|---|
| acesso | Prometheus e Jaeger sem senha | autenticação e rede restrita |
| tráfego | sem TLS; o Collector escuta em `0.0.0.0` dentro da rede do Compose | TLS e escuta só na interface necessária |
| segredos | senha do Grafana e chave mestra em variáveis de ambiente | [secrets](https://docs.docker.com/compose/how-tos/use-secrets/) ou um cofre |
| recursos | sem limite de memória e CPU nos contêineres | limites definidos a partir de medições |
| sistema de arquivos | `read_only` só no Collector e nos serviços de execução única, que também rodam como `root` para gravar no volume | `read_only` onde for comprovado, com os caminhos de escrita montados à parte |
| armazenamento | traces em memória, métricas por 2 dias | armazenamento persistente, retenção planejada e redundância |
| alertas | sem destino; orçamento sem período pendente | destino de notificação, runbook e período pendente nos alertas de sintoma |
| monitoramento do Collector | sem `health_check` e sem coleta da [telemetria interna](https://opentelemetry.io/docs/collector/internal-telemetry/): span recusado não aparece nos painéis | coletar e alertar |
| lotes no Collector | processador `batch` | acompanhar a [migração](https://github.com/open-telemetry/opentelemetry-collector/blob/v0.166.0/docs/rfcs/batching-migration.md) para o substituto |
| contadores | quadros "acumulado" usam o contador bruto | `increase(...[$__range])`, que lida com reinício e várias réplicas |
| cardinalidade | quase toda métrica do gateway leva `hashed_api_key` | rever os rótulos: as séries crescem com chaves, modelos e destinos ([boas práticas](https://prometheus.io/docs/practices/instrumentation/)) |
| plugin do Grafana | baixado por versão, sem digest | imagem própria com o plugin, ou repositório interno |
| carga | saída experimental do k6 | rever a saída ao passar para o k6 v3 |

## Limites e armadilhas

- **Série extra no cooldown:** o `litellm_deployment_state` ganha uma segunda série para o mesmo `model_id`, com `litellm_model_name` igual ao nome do grupo e valor 2. Ela pode ficar presa nesse valor: leia como "houve cooldown", não como o estado atual. A série atualizada pelas chamadas tem o nome do modelo (`simulado`).
- **Séries nascem no primeiro evento:** antes do primeiro 429 ou fallback, a consulta volta vazia, não zero. Nas suas consultas, `or vector(0)` resolve quando fizer sentido.
- **`/metrics/` com a barra final:** sem ela o gateway responde 307. Sem chave, responde 401.
- **Versão do Jaeger:** fixada na 2.20.0, sem suporte do projeto, para o Grafana continuar funcionando (veja [Traces](#traces)). Não ligue a opção `jaegerEnableGrpcEndpoint`.
- **Preços:** o mapa é o da versão fixada. O `claude-haiku-5-5` tem uma faixa mais cara acima de 100 mil tokens. Confira o preço atual na página do provedor.
- **Recursos e latência:** veja [Desempenho](#desempenho). Sob carga num gateway recém-subido, veja [Gateway frio](#gateway-frio).
- **Um worker:** o laboratório roda o LiteLLM com um processo. Com `--num_workers` maior que 1, os limites por chave e time, o bloqueio de chave e o alerta de orçamento deixam de bater. Veja [Mais de um worker](#mais-de-um-worker).
- **Compose 2.27.0:** estes blocos ainda não foram testados na versão mínima.

## Licenças

As imagens são usadas sem modificação e fixadas por digest.

| Ferramenta | Licença |
|---|---|
| Grafana 13.3.2 | [AGPL-3.0](https://github.com/grafana/grafana/blob/v13.3.2/LICENSE) |
| Prometheus 3.16.0 | [Apache-2.0](https://github.com/prometheus/prometheus/blob/v3.16.0/LICENSE) |
| OpenTelemetry Collector 0.166.0 | [Apache-2.0](https://github.com/open-telemetry/opentelemetry-collector/blob/v0.166.0/LICENSE) |
| Jaeger 2.20.0 | [Apache-2.0](https://github.com/jaegertracing/jaeger/blob/v2.20.0/LICENSE) |
| Plugin Infinity 4.1.8 | [Apache-2.0](https://github.com/grafana/grafana-infinity-datasource/blob/v4.1.8/LICENSE) |
| Painel do k6 (19665) | [AGPL-3.0](https://github.com/grafana/xk6-output-prometheus-remote/blob/main/LICENSE). Não é copiado para este repositório: é baixado na subida, e só a fonte de dados é trocada |
| [dashboard_v2](https://github.com/BerriAI/litellm/tree/v1.108.21/cookbook/litellm_proxy_server/grafana_dashboard/dashboard_v2) do LiteLLM | [MIT](https://github.com/BerriAI/litellm/blob/v1.108.21/LICENSE), Copyright Berri AI. O painel de operação deriva dele e mantém o [aviso](LICENCA-painel-litellm.txt) |

## Desempenho

Medido em 02/12/2026 num Mac com 16 CPUs lógicas e 16 GB (Docker Desktop com 16 CPUs e 9,7 GiB), simulado com 200 ms e outros programas abertos (load do host entre 3 e 11). Os números são de uma máquina, variam entre rodadas e **não medem capacidade**. As rodadas "4 CPUs" e "5 CPUs" prendem todos os contêineres nesse número de CPUs (`cpuset`).

### Resumo para quem vai rodar ou gravar a aula

| O que foi medido | Resultado |
|---|---|
| 5 req/s com observabilidade, 16 CPUs (2 rodadas) | p50 451 e 454 ms, p95 503 e 497 ms, 100% de sucesso |
| 5 req/s com observabilidade, 4 CPUs (2 rodadas) | p50 444 e 446 ms, p95 465 e 488 ms, 100% de sucesso |
| 5 req/s com observabilidade, 5 CPUs (2 rodadas) | p50 516 e 443 ms, p95 **4,3 s** e 462 ms, 100% de sucesso |
| 1 req/s por grupo (3 grupos) em gateway recém-subido, como aquecimento | p50 0,44 a 0,68 s, máximo de 1,3 s |
| Cerca de 12 req/s somados, já aquecido | p50 perto de 0,47 s (0,72 s no grupo com fallback), p95 até 1,8 s |
| 12 req/s em gateway **frio** | **instável:** p50 de 0,5 a 28 s, conforme a rodada |
| RAM da pilha com observabilidade, sem o k6 | pico de cerca de 1,6 GiB |

Em 5 das 6 rodadas a 5 req/s com observabilidade o p95 ficou abaixo de 0,51 s. Na outra (5 CPUs, logo depois de uma carga fria que enfileirou e com a máquina em load perto de 10), foi a 4,3 s. A causa não foi isolada.

Para gravar: suba o laboratório alguns minutos antes, aqueça com 1 req/s por 40 s em cada modelo que for usar e fique em até 5 req/s. **A gravação de tela não foi medida:** faça um ensaio de 2 minutos com o gravador ligado.

```bash
docker compose run --rm -T -e CHAVE -e TAXA=5 -e STREAM=1 -e DURACAO=2m carga
```

Com p50 perto de 0,5 s, p95 abaixo de 1 s, 100% de sucesso e `0 nao enviadas`, está bom. Se passar disso, repita; se continuar, use `TAXA=2` ou reveja o gravador.

### Gateway frio

12 req/s em streaming por 60 s, logo após o `up`. Todas as rodadas tiveram 100% de sucesso, menos uma sem observabilidade em 4 CPUs (719 de 720).

| p50 por rodada | sem observabilidade | com observabilidade |
|---|---|---|
| 16 CPUs | 0,46 s e 0,46 s | 14,5 s e 8,1 s |
| 4 CPUs | 23,0 s e 14,5 s | 17,9 s e 0,54 s |
| 5 CPUs | 0,45 s e 0,49 s | 28,0 s e 0,48 s |

A lentidão aparece **com e sem** observabilidade: não dá para atribuí-la só a ela. Nessa carga o contêiner do LiteLLM fica perto de um núcleo inteiro (um worker); qualquer custo a mais por pedido forma fila. Numa execução com a máquina ocupada, cerca de metade dos pedidos passou do timeout de 30 s.

Em 03/12/2026, com o load do host entre 2 e 5 e nenhum outro projeto no Docker, a mesma carga não se repetiu: nas 12 rodadas frias com um worker (16 e 4 CPUs, com e sem observabilidade), o p50 ficou entre 448 e 454 ms e o p95 até 499 ms, sem erro. A causa da instabilidade de 02/12 não foi isolada; a diferença visível entre os dois dias é a máquina mais ocupada (load até 11 e outros projetos no Docker). Continue aquecendo antes de gravar.

### Taxa constante (5 req/s, depois de aquecido)

| Configuração | p50 (2 rodadas) | p95 (2 rodadas) | CPU mediana do LiteLLM |
|---|---|---|---|
| 16 CPUs, sem observabilidade | 444 e 440 ms | 465 e 451 ms | 28% e 25% |
| 16 CPUs, com observabilidade | 451 e 454 ms | 503 e 497 ms | 31% e 34% |
| 4 CPUs, sem observabilidade | 479 e 449 ms | 563 e 491 ms | 45% e 31% |
| 4 CPUs, com observabilidade | 444 e 446 ms | 465 e 488 ms | 29% e 30% |
| 5 CPUs, sem observabilidade | 440 e 448 ms | 452 e 482 ms | 25% e 29% |
| 5 CPUs, com observabilidade | 516 e 443 ms | 4.303 e 462 ms | 67% e 28% |

### Concorrência fixa (`VUS=50`)

| Configuração | respostas/s (2 rodadas) | p50 (2 rodadas) |
|---|---|---|
| 16 CPUs, sem observabilidade | 25,9 e 44,2 | 1,85 e 1,07 s |
| 16 CPUs, com observabilidade | 32,9 e 24,5 | 1,39 e 1,67 s |
| 4 CPUs, sem observabilidade | 18,7 e 15,0 | 2,33 e 3,14 s |
| 4 CPUs, com observabilidade | 27,9 e 21,3 | 1,63 e 2,05 s |
| 5 CPUs, sem observabilidade | 30,0 e 27,9 | 1,54 e 1,65 s |
| 5 CPUs, com observabilidade | 29,8 e 25,3 | 1,19 e 1,81 s |

A diferença entre rodadas é maior que a diferença entre as configurações: **inconclusivo**. A CPU mediana do LiteLLM ficou entre 102% e 107% em todas.

Repetido em 03/12/2026 com a máquina mais calma (load entre 2 e 6, três rodadas por linha, ordem alternada):

| Configuração (um worker) | respostas/s (3 rodadas) | p50 (3 rodadas) |
|---|---|---|
| 16 CPUs, sem observabilidade | 59,0, 56,5 e 61,3 | 0,80, 0,85 e 0,79 s |
| 16 CPUs, com observabilidade | 46,6, 46,0 e 43,0 | 0,99, 1,02 e 1,06 s |
| 4 CPUs, sem observabilidade | 62,1, 60,0 e 62,2 | 0,77, 0,80 e 0,76 s |
| 4 CPUs, com observabilidade | 48,8, 48,3 e 46,3 | 0,97, 0,98 e 1,02 s |

Com a máquina calma, as faixas não se sobrepõem: no limite de um worker, a observabilidade custou cerca de 20% da vazão. A 5 req/s, a diferença foi de 3 ms no p50 (440 e 443 ms).

### Memória e disco

| Item | Medida |
|---|---|
| RAM da pilha sem observabilidade (sem o k6), pico | 0,8 a 0,9 GiB |
| RAM da pilha com observabilidade (sem o k6), pico | 1,4 a 1,6 GiB |
| Maiores consumidores | LiteLLM 0,7 a 0,85 GiB; Grafana cerca de 0,4 GiB |
| k6 | até cerca de 0,26 GiB |
| Presidio em repouso (aula 5.2, medido à parte) | analisador 542 MiB; anonimizador 94 MiB |
| Imagens (soma dos tamanhos, com Presidio e k6) | cerca de 5 GB; as maiores: Grafana 1,47 GB, LiteLLM 1,31 GB, analisador 1,02 GB |
| Volumes depois das cargas | Postgres 82 a 108 MB; Prometheus abaixo de 1 MB em poucos minutos (teto de 512 MB) |

A RAM não limitou nenhuma rodada. O limite visto foi a CPU do único worker do gateway: passar de 4 para 5 CPUs não mudou o quadro de forma consistente.

As medidas foram feitas antes dos últimos ajustes de boas práticas (sem `memory_limiter` no Collector, entre outros).

## Mais de um worker

O laboratório roda o LiteLLM com **um worker** e não muda isso. A opção `--num_workers` dobra a vazão no limite, mas o laboratório nunca chega lá, e o preço é alto: sem Redis, os limites deixam de valer como configurados; com ou sem Redis, os medidores (gauges) e o alerta de orçamento passam a errar.

Medido em 03/12/2026 na 1.108.21, no mesmo Mac (load entre 2 e 6), com 1, 2 e 4 workers e com 2 workers mais um Redis 7.2.16 de coordenação ([`general_settings.coordination_redis`](https://github.com/BerriAI/litellm/blob/v1.108.21/litellm/proxy/proxy_server.py) e `enable_redis_auth_cache`).

### Limites e bloqueio

Cada teste repetido três vezes; os valores se repetiram.

| O que foi testado | 1 worker | 2 workers | 4 workers | 2 workers com Redis |
|---|---|---|---|---|
| Pedidos aceitos com `rpm_limit: 10`, 60 seguidos | 10 | 20 | 21 a 40 | 10 |
| Gasto final num orçamento que cabe 10 pedidos, em sequência | 100% | 200% | 230 a 250% | 100% |
| Pedidos aceitos logo depois de bloquear a chave (de 40) | 0 | 22 a 24 | 4 a 33 | 0 |
| Chamadas ao destino que falha antes do cooldown | 5 | 10 | 12 a 17 | 7 a 8 |

Sem Redis, cada worker guarda os próprios contadores e o próprio cache de chaves ([`parallel_request_limiter_v3.py`](https://github.com/BerriAI/litellm/blob/v1.108.21/litellm/proxy/hooks/parallel_request_limiter_v3.py), [`cooldown_cache.py`](https://github.com/BerriAI/litellm/blob/v1.108.21/litellm/router_utils/cooldown_cache.py)). Com 20 pedidos em paralelo, só 1 a 4 passaram no orçamento de 10 (gasto de 10% a 40%), com qualquer número de workers; a causa não foi investigada. O bloqueio de chave sem Redis passou a valer em todos os workers em até 65 s.

### Métricas e alertas

Com mais de um worker e `prometheus` nos `callbacks`, o gateway cria sozinho o `PROMETHEUS_MULTIPROC_DIR` e avisa no log ([`proxy_cli.py`](https://github.com/BerriAI/litellm/blob/v1.108.21/litellm/proxy/proxy_cli.py)).

| Métrica | Com mais de um worker |
|---|---|
| Contadores e histogramas (pedidos, latência, TTFT, tokens, gasto) | somam os workers; batem com o cliente e com o banco |
| `litellm_in_flight_requests` | uma série só, somada (`livesum`) |
| Gauges (11 dos 12 publicados), entre eles os de orçamento e o `litellm_deployment_state` | **uma série por processo**, com o rótulo `pid`. O padrão do `prometheus_client` 0.20.0 da imagem é `all` |
| Séries de um worker que morreu | ficam no `/metrics` até o contêiner reiniciar (193 séries no teste). Só os gauges `live*` são limpos ([`prometheus_cleanup.py`](https://github.com/BerriAI/litellm/blob/v1.108.21/litellm/proxy/prometheus_cleanup.py)) |
| `prometheus_metrics_ttl_seconds` | ignorado, com aviso no log ([`prometheus.py`](https://github.com/BerriAI/litellm/blob/v1.108.21/litellm/integrations/prometheus.py)); a série de um time parado não sumiu |

Efeito no [alerta de orçamento](#orçamento-do-time-acima-de-80), com 2 workers (Redis não muda):

| Situação | 1 worker | 2 workers |
|---|---|---|
| `max_budget` reduzido, uso real de 51% | quieto | alerta falso por até 2,5 min sem Redis e até 6 min com Redis |
| Um worker morre, depois o uso real cai a 0% | (não se aplica) | alerta falso em todas as leituras por 6,5 min; a consulta marca 100% |
| Depois de reiniciar o contêiner | correto | correto |

O worker que não atendeu o pedido guarda o orçamento antigo até a próxima atualização periódica (a cada 5 min). A consulta do alerta junta o menor restante com o maior máximo entre as séries e mistura valores de processos diferentes.

O `testar-observabilidade.sh` passou com 1, 2 e 4 workers (0 falhas): ele confere que houve 429, mas não quantos pedidos passaram.

### Vazão e latência

Três rodadas por configuração, ordem alternada; "inconclusivo" quando as faixas se sobrepõem.

| Carga | 1 worker | 2 workers | 2 workers com Redis | 4 workers |
|---|---|---|---|---|
| `VUS=50`, 16 CPUs, sem observabilidade: respostas/s | 59,0 | 106,5 | 83,0 | 150,2 |
| `VUS=50`, 16 CPUs, com observabilidade: respostas/s | 46,0 | 86,3 | 71,3 | 110,9 |
| `VUS=50`, 4 CPUs, com observabilidade: respostas/s | 48,3 | 83,8 | 71,0 | 112,5 |
| `VUS=50`, 4 CPUs, com observabilidade: p50 | 983 ms | 571 ms | 695 ms | 416 ms |
| 5 req/s, 4 CPUs, com observabilidade: p50 | 443 ms | 441 ms | 437 ms | 439 ms |
| 12 req/s, gateway frio, 4 CPUs, com observabilidade: p50 | 453 ms | 448 ms | 444 ms | 444 ms |

Medianas. Nenhuma rodada teve erro.

- No limite (`VUS=50`), mais workers aumentam a vazão de forma clara; o Redis tira de 15% a 22% dela.
- A 5 req/s e no gateway frio, as diferenças ficaram em poucos milissegundos: sem ganho que o aluno perceba.

### Memória

| Configuração | LiteLLM, pico | Pilha com observabilidade, sem o k6, pico |
|---|---|---|
| 1 worker | 0,7 a 0,8 GiB | 1,3 a 1,5 GiB |
| 2 workers | 1,8 a 2,0 GiB | 2,4 a 2,8 GiB |
| 2 workers com Redis | 1,8 a 2,0 GiB (Redis até 19 MiB) | 2,4 a 2,8 GiB |
| 4 workers | 3,0 a 3,3 GiB | 3,6 a 4,2 GiB |

Cada worker é um processo Python com o próprio motor do Prisma e até 10 conexões com o banco.

### Queda do Redis (2 workers)

| Situação | Resultado |
|---|---|
| Pedidos com o Redis parado | atendidos, com a mesma latência |
| `rpm_limit: 10` e orçamento de 10 pedidos com o Redis parado | voltam a valer por worker: 20 e 21 aceitos |
| Reiniciar o gateway com o Redis parado | sobe em 39 s e atende |
| Redis de volta | o `rpm_limit` volta a 10 em até 90 s |
| Gasto gravado no banco com o Redis parado | 100% (3 repetições de 40 pedidos) |

O gateway não para: abre um *circuit breaker* e registra erros como `Error in tracking cost callback` enquanto o Redis está fora. Apesar do nome, o gasto não se perdeu no banco.

### Estabilidade dos workers

Nas 48 execuções da matriz, nenhum worker morreu. Nos testes funcionais, com o host mais carregado (load até 18), três workers morreram sozinhos e substitutos morreram em sequência, a cada 5,5 s, antes de um subir. Esse intervalo bate com o tempo-limite padrão de 5 s que o uvicorn 0.51.0 da imagem dá para o worker responder ao supervisor; a opção `--timeout_worker_healthcheck` existe na 1.108.21 e não foi testada.

### Se for usar mais de um worker fora do laboratório

- Configure o Redis de coordenação; sem ele, limites, orçamento e bloqueio de chave valem por processo.
- Não confie nos gauges por processo para alertar: reinicie o gateway depois que um worker morrer, ou alerte só com contadores.
- Some o custo em RAM da tabela acima e as conexões com o Postgres: o próprio gateway avisa na partida o total (workers x 10).
- Mais de uma réplica do gateway não foi testada aqui.

## Como testar

O `testar-observabilidade.sh` sobe um projeto Compose descartável, gera carga, falha e gasto, e confere os painéis, o alerta e o trace. Não toca no `.env`. Na raiz do repositório:

```bash
bash compartilhado/observabilidade/testar-observabilidade.sh
bash compartilhado/observabilidade/testar-observabilidade.sh --manter
```

- Sem `--manter`, ele usa portas aleatórias e derruba tudo no fim.
- Com `--manter`, tudo fica no ar em `127.0.0.1:3000` (Grafana), `:9090` (Prometheus) e `:16686` (Jaeger), para você olhar. Pare o seu laboratório antes. O script mostra o **caminho** do arquivo com a senha descartável do Grafana, nunca a senha.

O ponta a ponta roda no macOS e precisa de `docker`, `curl`, `python3` e `openssl`. Variáveis: `OBS_DURACAO` (duração de cada carga, padrão `60s`), `OBS_DIR` (pasta de trabalho) e `COMPOSE_BIN`. `criar_chave.py` e `baixar_painel_k6.py` rodam só dentro da imagem fixada; `conferir_paineis.py` e `testar_conferir.py` rodam no host e entram na matriz de SOs.
