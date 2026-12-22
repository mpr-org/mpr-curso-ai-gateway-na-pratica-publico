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

Da 3.2 até antes da 6.3, o `otel.yaml` fica fora da lista, o `otel` fora dos `callbacks` e as variáveis `OTEL_*` fora do `override.yaml`. A fonte de dados Jaeger continua cadastrada no Grafana, sem servidor para responder. Essa combinação sem o `otel.yaml` é a da pasta da 3.2 e sobe (conferido em 21/12/2026; na versão mínima do Compose, 2.27.0, ainda não).

A última entrada é o [gerador de carga](../carga/README.md), para os painéis terem dados. Nas aulas com fallback, acrescente o `simulado-b.yaml`.

A primeira pasta de aula que inclui estes blocos é a [3.2](../../aulas/3.2-estrategias-de-roteamento/README.md), com o `compose.yaml`, o `override.yaml` e o `config.yaml` derivados dos descritos aqui.

## Antes de subir: versão do Docker

Use o **Docker Engine 28.0.0 ou mais novo** (`docker version`, no campo `Server`). As portas são publicadas em `127.0.0.1`, mas a [documentação do Docker](https://docs.docker.com/engine/network/port-publishing/) avisa que, em versões anteriores à 28.0.0, máquinas no mesmo segmento de rede (L2), como as ligadas ao mesmo switch, conseguem acessar portas publicadas em localhost. O Prometheus, que aceita gravação de métricas, e o Jaeger não pedem senha. Entre a 28.2.0 e a 28.3.2, um reload do `firewalld` (padrão no Fedora, RHEL e CentOS) também deixa essas portas acessíveis pela rede: use a 28.3.3 ou mais nova ([CVE-2025-54388](https://github.com/moby/moby/security/advisories/GHSA-x4rx-4gw3-53p4)). Numa versão afetada, não suba o laboratório em rede compartilhada.

## Como subir

O `.env` precisa da `GRAFANA_ADMIN_PASSWORD`. Se o seu foi criado antes dela existir, rode `compartilhado/ambiente/preparar.sh` de novo: ele só gera o que falta.

Na pasta de uma aula que inclui os blocos:

```bash
docker compose --profile observabilidade up -d --wait
```

Sem o `--profile observabilidade`, nada deste perfil sobe. No `down` vale o mesmo: use o perfil, senão estes serviços ficam no ar ([perfis do Compose](https://docs.docker.com/compose/how-tos/profiles/)).

Para tudo e mantém os volumes:

```bash
docker compose --profile observabilidade down
```

Para tudo e apaga também o banco, as métricas e a chave de leitura:

```bash
docker compose --profile observabilidade down -v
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

Sem tráfego, os painéis ficam vazios. Use o [gerador de carga](../carga/README.md). Antes da aula 4.1, a chave é a master key, lida do `.env` sem aparecer na tela (na pasta da aula); a partir da 4.1, a chave virtual do time:

```bash
export CHAVE="$(sed -n 's/^LITELLM_MASTER_KEY=//p' ../../.env | tr -d '\r\n')"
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
| latência | `litellm_request_total_latency_metric_bucket`, `litellm_llm_api_latency_metric_bucket` | total no gateway e requisição ao provedor |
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

A raiz é o span `Received Proxy Server Request`. Os filhos mostram as etapas do gateway, como `auth`, `proxy_pre_call` e `router`. O span `self` com `call_type` `make_openai_chat_completion_request` é a requisição ao provedor.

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

- **Série extra no cooldown:** o `litellm_deployment_state` ganha uma segunda série para o mesmo `model_id`, com `litellm_model_name` igual ao nome do grupo e valor 2. Ela pode ficar presa nesse valor: leia como "houve cooldown", não como o estado atual. A série atualizada pelas requisições tem o nome do modelo (`simulado`).
- **Séries nascem no primeiro evento:** antes do primeiro 429 ou fallback, a consulta volta vazia, não zero. Nas suas consultas, `or vector(0)` resolve quando fizer sentido.
- **`/metrics/` com a barra final:** sem ela o gateway responde 307. Sem chave, responde 401.
- **Versão do Jaeger:** fixada na 2.20.0, sem suporte do projeto, para o Grafana continuar funcionando (veja [Traces](#traces)). Não ligue a opção `jaegerEnableGrpcEndpoint`.
- **Preços:** o mapa é o da versão fixada. O `claude-haiku-5-5` tem uma faixa mais cara acima de 100 mil tokens. Confira o preço atual na página do provedor.
- **Recursos e latência:** veja [Desempenho](#desempenho), inclusive sob carga num gateway recém-subido.
- **Um worker:** o laboratório roda o LiteLLM com um processo. Com `--num_workers` maior que 1, os limites por chave e time, o bloqueio de chave e o alerta de orçamento deixam de bater. Veja [Mais de um worker](#mais-de-um-worker).
- **Compose 2.27.0:** testados na versão mínima em 03/12/2026, com os quatro blocos e o perfil `observabilidade`. A lista sem o `otel.yaml`, que as aulas usam da 3.2 à 6.2, ainda não foi testada na 2.27.0.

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

Medido em 02 e 03/12/2026 num Mac com 16 CPUs lógicas e 16 GB, com o simulado a 200 ms. Os números são de uma máquina, variam entre rodadas e **não medem capacidade**.

| O que foi medido | Resultado |
|---|---|
| 5 req/s com observabilidade, gateway já aquecido | p50 perto de 0,45 s, p95 abaixo de 0,51 s em 5 de 6 rodadas, 100% de sucesso |
| 12 req/s logo depois do `up` (gateway frio) | instável num dia, com e sem observabilidade (p50 de 0,5 a 28 s, com a máquina ocupada); estável no outro (p50 perto de 0,45 s) |
| Concorrência fixa (`VUS=50`), com a máquina calma | a observabilidade custou cerca de 20% da vazão (de cerca de 60 para cerca de 46 respostas/s) |
| RAM da pilha, sem o k6 | pico de 0,8 a 0,9 GiB sem observabilidade e de 1,4 a 1,6 GiB com ela; LiteLLM até 0,85 GiB e Grafana cerca de 0,4 GiB |
| Imagens, somadas, com Presidio e k6 | cerca de 5 GB |

A RAM não limitou nenhuma rodada. O limite visto foi a CPU do único worker do gateway.

Antes de uma carga que importa: suba o laboratório alguns minutos antes, aqueça com 1 req/s por 40 s em cada modelo que for usar e fique em até 5 req/s. Para conferir a máquina:

```bash
docker compose run --rm -T -e CHAVE -e TAXA=5 -e STREAM=1 -e DURACAO=2m carga
```

Com p50 perto de 0,5 s, p95 abaixo de 1 s, 100% de sucesso e `0 nao enviadas`, está bom. Se passar disso, repita; se continuar, use `TAXA=2`.

## Mais de um worker

O laboratório roda o LiteLLM com **um worker** e não muda isso. A opção `--num_workers` aumenta a vazão no limite, mas o laboratório nunca chega lá, e o preço é alto. Medido em 03/12/2026 na 1.108.21, com 2 e 4 workers:

- sem Redis, cada worker guarda os próprios contadores e o próprio cache de chaves: com `rpm_limit: 10`, 2 workers aceitaram 20 requisições, o gasto chegou a 200% de um orçamento que cabia 10 e uma chave bloqueada continuou passando por até 65 s;
- com ou sem Redis, os medidores (gauges) do Prometheus, entre eles os de orçamento, passam a ter uma série por processo, e o [alerta de orçamento](#orçamento-do-time-acima-de-80) dispara em falso;
- cada worker a mais custa cerca de 1 GiB de RAM e até 10 conexões com o Postgres.

Se for usar mais de um worker fora do laboratório:

- Configure o Redis de coordenação; sem ele, limites, orçamento e bloqueio de chave valem por processo.
- Não confie nos gauges por processo para alertar: reinicie o gateway depois que um worker morrer, ou alerte só com contadores.
- Some o custo em RAM e as conexões com o Postgres: o próprio gateway avisa na partida o total (workers x 10).
- Mais de uma réplica do gateway não foi testada aqui.
