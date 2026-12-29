# Aulas

Cada pasta tem o estado completo do laboratório no fim da aula. Use sempre a `main`.

- **própria:** a aula muda arquivos do laboratório.
- **herda X.Y:** a aula não muda o estado; o `compose.yaml` dela inclui o da aula X.Y.
- **na X.Y:** a aula não tem pasta própria; você trabalha na pasta da aula X.Y. As aulas 2.7 a 2.9 só preenchem a chave no `.env` e tiram o comentário de um bloco que já existe no `config.yaml` da 2.6.
- **script:** não sobe contêiner.
- **sem pasta:** aula sem código, só conceito e dados.

| Aula | Pasta | Tipo | O que muda | Situação |
|---|---|---|---|---|
| 2.1 Preparar o ambiente | [`2.1-preparar-o-ambiente`](2.1-preparar-o-ambiente/) | script | verificação do ambiente | pronta |
| 2.2 Subir o gateway | [`2.2-subir-o-gateway`](2.2-subir-o-gateway/) | própria | gateway, banco e provedor simulado | pronta |
| 2.3 Anatomia do config.yaml | [`2.3-anatomia-do-config`](2.3-anatomia-do-config/) | própria | primeiro `config.yaml` | pronta |
| 2.4 Primeira requisição | [`2.4-primeira-requisicao`](2.4-primeira-requisicao/) | herda 2.3 | requisições com curl e SDK | pronta |
| 2.5 Provedor simulado | [`2.5-provedor-simulado`](2.5-provedor-simulado/) | herda 2.3 | latência e erro no `.env` | pronta |
| 2.6 Seus provedores | [`2.6-seus-provedores`](2.6-seus-provedores/) | própria | grupos de modelo por provedor | pronta |
| 2.6 Exercício (resposta) | [`2.6-exercicio-resposta`](2.6-exercicio-resposta/) | própria | um terceiro grupo, `resumo-padrao` | pronta |
| 2.7 Chave da OpenAI | [`2.6-seus-provedores`](2.6-seus-provedores/README.md#criar-a-chave) | na 2.6 | a chave no `.env` e o bloco da OpenAI no `config.yaml` da 2.6 | pronta |
| 2.8 Chave da Anthropic | [`2.6-seus-provedores`](2.6-seus-provedores/README.md#criar-a-chave) | na 2.6 | a chave no `.env` e o bloco da Anthropic no `config.yaml` da 2.6 | pronta |
| 2.9 Chave da DeepSeek | [`2.6-seus-provedores`](2.6-seus-provedores/README.md#criar-a-chave) | na 2.6 | a chave no `.env` e o bloco da DeepSeek no `config.yaml` da 2.6 | pronta |
| 3.1 Grupos e aliases de modelos | [`3.1-grupos-e-aliases`](3.1-grupos-e-aliases/) | própria | segundo destino (`simulado-b`) em `atendimento-rapido` e o alias `chat-suporte` | pronta |
| 3.2 Estratégias de roteamento | [`3.2-estrategias-de-roteamento`](3.2-estrategias-de-roteamento/) | própria | grupo de laboratório, estratégia do roteador, Prometheus, Grafana e carga (blocos em [`compartilhado/observabilidade`](../compartilhado/observabilidade/) e [`compartilhado/carga`](../compartilhado/carga/)) | pronta |
| 3.3 Timeout e retry | [`3.3-timeout-e-retry`](3.3-timeout-e-retry/) | própria | timeout e novas tentativas; `lab-roteamento` num destino só | pronta |
| 3.4 Fallback entre provedores | [`3.4-fallback`](3.4-fallback/) | própria | `atendimento-rapido` em dois níveis de `order`, reserva `atendimento-reserva`, `num_retries: 0`, `timeout: 3`, `cooldown_time: 5` e fallback de janela de contexto para `pesquisa-forte` | pronta |
| 3.5 Laboratório de falha | [`3.5-laboratorio-de-falha`](3.5-laboratorio-de-falha/) | própria | `lab-roteamento` em dois níveis de `order` (`simulado` em 1, `simulado-b` em 2) para os dois ensaios de queda, com o gateway no padrão e com os três ajustes da 3.4; carga e painéis dos blocos prontos em [`compartilhado/carga`](../compartilhado/carga/) e [`compartilhado/observabilidade`](../compartilhado/observabilidade/) | pronta |
| 3.6 Balanceamento | [`3.6-balanceamento`](3.6-balanceamento/) | própria | `atendimento-rapido` nos dois simulados, no mesmo `order`, com `weight: 1` e limite por destino (`rpm: 60` no `simulado`, `rpm: 600` no `simulado-b`); carga com limites diferentes e com os dois em 60 (429); sucesso por destino no Grafana (bloco pronto em [`compartilhado/observabilidade`](../compartilhado/observabilidade/)) | pronta |
| 3.7 O custo escondido do fallback | — | sem pasta | aula sem código | planejada |
| 3.8 Roteamento como serviço: o que os dados do OpenRouter mostram | — | sem pasta | aula sem código | planejada |
| 4.1 Master key e chaves virtuais | `4.1-chaves-virtuais` | herda 3.6 | estado no banco | planejada |
| 4.2 Times | `4.2-times` | herda 3.6 | estado no banco | planejada |
| 4.3 Modelos permitidos | `4.3-modelos-permitidos` | herda 3.6 | estado no banco | planejada |
| 4.4 Orçamentos | `4.4-orcamentos` | herda 3.6 | script de gasto | planejada |
| 4.5 Limites de uso | `4.5-limites-de-uso` | herda 3.6 | script de carga (bloco pronto em [`compartilhado/carga`](../compartilhado/carga/)) e 429 por chave no Grafana (bloco pronto em [`compartilhado/observabilidade`](../compartilhado/observabilidade/)) | planejada |
| 4.6 Rateio de custo | `4.6-rateio-de-custo` | herda 3.6 | consulta de gasto | planejada |
| 5.2 Mascarar dados pessoais | `5.2-mascarar-dados` | própria | Presidio e CPF (bloco pronto em [`compartilhado/presidio`](../compartilhado/presidio/)) | planejada |
| 5.3 Guardrail próprio | [`5.3-guardrail-proprio`](5.3-guardrail-proprio/) | própria | guardrail "Aurora" (código em [`compartilhado/guardrails`](../compartilhado/guardrails/)) | pronta |
| 5.4 Injeção de prompt | `5.4-injecao-de-prompt` | herda 5.3 | exemplos | planejada |
| 5.5 Chaves fora do código | `5.5-chaves-fora-do-codigo` | própria | segredos no compose | planejada |
| 5.6 Cadeia de suprimentos | `5.6-cadeia-de-suprimentos` | herda 5.5 | imagem por digest | planejada |
| 6.2 Métricas e custo por modelo | `6.2-metricas-e-custo` | própria | custo por modelo, painéis e alertas (bloco pronto em [`compartilhado/observabilidade`](../compartilhado/observabilidade/)) | planejada |
| 6.3 Traces | `6.3-traces` | própria | OpenTelemetry (Collector e Jaeger, bloco pronto em [`compartilhado/observabilidade`](../compartilhado/observabilidade/)) | planejada |
| 6.4 Quem chamou o quê | `6.4-quem-chamou-o-que` | herda 6.3 | `consultas.sql` | planejada |
| 6.5 O que não registrar | `6.5-o-que-nao-registrar` | própria | sem conteúdo das mensagens | planejada |
| 7.2 Aplicação do time Atendimento | [`7.2-app-atendimento`](7.2-app-atendimento/) | própria | assistente de suporte (código em [`compartilhado/acme`](../compartilhado/acme/)) | pronta |
| 7.3 Agente do time Pesquisa | [`7.3-agente-pesquisa`](7.3-agente-pesquisa/) | própria | agente e ferramentas MCP (código em [`compartilhado/acme`](../compartilhado/acme/)) | pronta |
| 7.4 Teste de ponta a ponta | `7.4-teste-ponta-a-ponta` | herda 7.3 | script de testes | planejada |

As demais aulas não têm código e não têm pasta.
