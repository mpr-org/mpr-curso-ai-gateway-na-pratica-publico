# Aula 3.2 · Estratégias de roteamento

> **Antes de começar:** no repositório do curso, rode `git pull` na `main` para ter a versão mais atualizada.
> Se você já editou o `config.yaml` desta pasta e o `git pull` parar com um erro, siga
> [Antes do git pull](../2.6-seus-provedores/README.md#antes-do-git-pull), a partir desta pasta.

Estado no fim da aula: um grupo só de laboratório, `lab-roteamento`, com os dois simulados
no mesmo nível, para comparar **estratégias de roteamento**: como o gateway escolhe o destino
quando um grupo tem mais de um. O Prometheus e o Grafana entram no laboratório e mostram, num
painel, como o tráfego se divide. `atendimento-rapido`, `pesquisa-forte` e o alias ficam como na
[aula 3.1](../3.1-grupos-e-aliases/README.md).

| Arquivo | O que faz |
|---|---|
| `config.yaml` | os grupos da 3.1, o grupo `lab-roteamento`, a estratégia em `router_settings` e o callback do Prometheus. Só a linha `callbacks: ["prometheus"]` liga a exportação; as três abaixo dela vêm do bloco de observabilidade |
| `override.yaml` | monta o `config.yaml` desta pasta no gateway e liga `LITELLM_LOCAL_MODEL_COST_MAP`: o gateway usa o mapa de preços que vem na versão fixada, sem baixá-lo da internet |
| `compose.yaml` | inclui os blocos da 3.1, a observabilidade (Prometheus e Grafana) e o gerador de carga |

**Os blocos de provedor vêm comentados**, como na 3.1, e nenhuma chave de provedor é usada nesta
aula: o grupo de laboratório tem só os dois simulados. Deixe os blocos assim. Um provedor ativo não
muda o grupo de laboratório, mas, em `atendimento-rapido` e `pesquisa-forte`, a estratégia passaria a
escolher só entre os provedores ativos, os de `order: 1`.

## As estratégias

A estratégia é **uma linha** do `config.yaml`, `router_settings.routing_strategy`, e vale para o
roteador inteiro: todos os grupos usam a mesma (a versão aceita estratégia por grupo, com
`routing_groups`, que esta aula não usa). Ela só escolhe entre os destinos do **menor `order`**
disponível. Com provedores ativos em `order: 1`, eles são os únicos destinos desse nível: os
simulados só entram quando eles falham. Por isso a aula usa um grupo
só de laboratório, sem `order`.

| Estratégia | O que escolhe | Quando usar | Risco |
|---|---|---|---|
| `simple-shuffle` (padrão) | um destino sorteado; com `weight`, sorteio com peso | o caso geral, como ponto de partida. Com `weight`, para mandar só uma parte do tráfego a um destino novo | o sorteio não olha latência nem custo: um destino lento recebe a mesma parte dos outros |
| `latency-based-routing` | o destino com a menor latência média nas últimas 10 respostas. Sem streaming, o tempo de cada resposta é dividido pelos tokens de saída; em streaming, conta o tempo até o primeiro token | aplicação sensível a tempo de resposta, como um chat com alguém esperando | concentra o tráfego no mais rápido. O destino que ficou lento não é medido de novo enquanto o mais rápido atende: a latência antiga dele continua valendo até 1 hora depois da última resposta do grupo. Recriar o gateway zera a medição |
| `cost-based-routing` | o destino mais barato, pela soma dos preços de entrada e de saída em `litellm_params`. Sem eles, usa o mapa de preços da versão; sem preço em lugar nenhum, um valor padrão alto | tarefa em lote, sem pressa, com destinos equivalentes | concentra o tráfego no mais barato, que pode responder pior. Em empate, vai sempre para o primeiro da lista, sem sorteio. Preço `0` conta como sem preço |
| `usage-based-routing-v2` | o destino com menos tokens no minuto atual; em empate, sorteio | limite de tokens por minuto apertado no provedor, para espalhar o uso | a documentação do LiteLLM não a recomenda para produção, pelo custo de contar o uso a cada requisição. Sem Redis, cada instância do gateway conta sozinha |

Latência, custo e uso tiram da escolha o destino que passou do limite `tpm` ou `rpm` dele, quando
existe. No `simple-shuffle` sem `weight`, esses valores viram peso do sorteio, não limite.

Uma quinta, `least-busy`, escolhe o destino com menos requisições em andamento. Em empate, vai para
o primeiro da lista: com uma requisição por vez, nenhuma fica em andamento e todas foram para o
`simulado` (40 de 40, medido em 18/12/2026). Com carga de 5 requisições por segundo e o
`simulado-b` a 1500 ms, foram 131 no `simulado` e 19 no `simulado-b` (medido em 21/12/2026). Esta
aula não a demonstra.

O comportamento descrito aqui vem do código da versão 1.108.21 (links em
[Referências](#referências)). A documentação pública do LiteLLM descreve a linha mais nova.

## Subir

O `.env` precisa da `GRAFANA_ADMIN_PASSWORD`. Se o seu foi criado antes dela existir, rode
`compartilhado/ambiente/preparar.sh` de novo, na raiz do repositório: ele só gera o que falta.
Antes da primeira subida, confira a
[versão do Docker](../../compartilhado/observabilidade/README.md#antes-de-subir-versão-do-docker).

A partir da raiz do repositório:

```bash
cd aulas/3.2-estrategias-de-roteamento
docker compose --profile observabilidade up -d --wait
```

Sem o `--profile observabilidade`, o Prometheus e o Grafana não sobem. O primeiro `up` baixa as
imagens, um plugin e um painel do Grafana: demora mais. Três serviços (`chave-observabilidade`,
`painel-k6` e `plugin-infinity`) rodam uma vez e saem com código 0. É o esperado.

Se o `cd` disser que a pasta não existe (`no such file or directory`), o terminal ainda está na
pasta da aula anterior: volte para a raiz com `cd ../..` e repita.

Leia a master key do `.env` para uma variável do terminal, sem mostrá-la na tela:

```bash
export CHAVE="$(sed -n 's/^LITELLM_MASTER_KEY=//p' ../../.env | tr -d '\r\n')"
```

Nesta aula, a variável se chama `CHAVE`, e não `LITELLM_MASTER_KEY` como nas aulas anteriores: é o
nome que o [gerador de carga](../../compartilhado/carga/README.md) lê. O `export` a deixa visível
para ele.

Copie também a senha do Grafana, sem mostrá-la na tela. Faça isso agora: a carga, no próximo
passo, ocupa o terminal por 2 minutos. No macOS:

```bash
sed -n 's/^GRAFANA_ADMIN_PASSWORD=//p' ../../.env | tr -d '\r\n' | pbcopy
```

No Linux, troque `pbcopy` por `xclip -selection clipboard` (no Wayland, `wl-copy`). No WSL2, por
`clip.exe`.

## Ver no Grafana

Mande um fluxo contínuo de requisições ao grupo de laboratório: 2 por segundo, por 2 minutos.

```bash
docker compose run --rm -T -e CHAVE -e MODELO=lab-roteamento -e TAXA=2 -e DURACAO=2m \
  -e K6_OUT=experimental-prometheus-rw carga
```

O `-e CHAVE`, sem valor, repassa a variável do terminal: a chave não aparece no comando. O
`K6_OUT` manda também a visão do cliente ao Prometheus, para o painel do k6. O k6 avisa que essa
saída está obsoleta: é esperado, e ela funciona na versão fixada.

Com a carga rodando, abra o painel **Operação do AI Gateway** (<http://127.0.0.1:3000/d/acme-operacao>)
e entre com o usuário `admin` e a senha copiada. Role até a linha **Deployments, cooldown e
fallback (aula 3.5)**: o quadro **Tráfego por api_base e model_id** tem uma linha por destino, com
a legenda `lab-roteamento | api_base | id` (`id` são os 8 primeiros caracteres do `model_id`). Com
`simple-shuffle`, as duas linhas ficam perto de 1 requisição por segundo cada.

O painel se atualiza a cada 10 s, e a taxa usa uma janela de pelo menos 20 s: a linha nova aparece
cerca de meio minuto depois de a carga começar.

## Trocar a estratégia

Na ordem dos cartões: peso, menor latência, menor custo e menor uso. Em cada uma, mude o
`config.yaml`, salve, recrie o gateway e rode a carga de novo:

```bash
docker compose up -d --force-recreate --wait litellm
docker compose run --rm -T -e CHAVE -e MODELO=lab-roteamento -e TAXA=2 -e DURACAO=2m \
  -e K6_OUT=experimental-prometheus-rw carga
```

O gateway lê o `config.yaml` só ao subir: sem o `--force-recreate`, nada muda. Recriar o gateway
leva cerca de 35 s e também zera o que a estratégia aprendeu (latência e uso medidos) e os
contadores do quadro.

### Peso: simple-shuffle com weight

Com `routing_strategy: simple-shuffle`, tire o comentário das duas linhas de `weight` do grupo de
laboratório (`weight: 3` no `simulado`, `weight: 1` no `simulado-b`), salve, recrie o gateway e
rode a carga. Cerca de 3 de cada 4 requisições vão para o `simulado`. O peso é relativo: 3 e 1 é o
mesmo que 75 e 25.

### Menor latência: latency-based-routing

Deixe o `simulado-b` mais lento. Grave a variável no fim do `.env`, sem abrir o arquivo (ele guarda
os segredos), como na [aula 2.5](../2.5-provedor-simulado/README.md#mudar-a-latência-e-a-taxa-de-erro),
e aplique:

```bash
printf '\nSIMULADO_B_LATENCIA_MS=800\n' >> ../../.env
docker compose --profile observabilidade up -d --wait
```

O Compose recria só o `simulado-b`; os três serviços que rodam uma vez rodam de novo. Troque a estratégia para `latency-based-routing`, salve, recrie o
gateway e rode a carga. O `simulado-b` recebe só o começo, até o gateway medir a latência dele;
depois disso, quase tudo vai para o `simulado`, o mais rápido.

A mesma latência vale para o `simulado-b` de `atendimento-rapido`: a estratégia é do roteador
inteiro.

Antes de seguir, volte a latência ao padrão e apague a cópia de segurança que o `sed` cria (ela
também guarda os segredos):

```bash
sed -i.bak '/^SIMULADO_B_LATENCIA_MS=/d' ../../.env
rm ../../.env.bak
docker compose --profile observabilidade up -d --wait
```

### Menor custo: cost-based-routing

Os dois destinos do grupo de laboratório têm preços inventados em `litellm_params`: o
`simulado-b` custa a metade. Troque a estratégia para `cost-based-routing`, salve, recrie o gateway
e rode a carga: todas as requisições vão para o `simulado-b`.

O preço fica em `litellm_params`, e não em `model_info` como nos outros grupos, porque é dali que
esta estratégia lê o preço de cada destino. Com o preço só em `model_info`, os dois destinos
empatam, e o empate vai sempre para o primeiro da lista.

### Menor uso: usage-based-routing-v2

Troque a estratégia para `usage-based-routing-v2`, salve, recrie o gateway e rode a carga. As
requisições se dividem perto de meio a meio. No quadro, parece a distribuição simples, mas o
critério é outro: a cada requisição, vai para o destino que gastou menos tokens no minuto.

## Voltar ao início

Antes de seguir para a próxima aula, volte `routing_strategy` para `simple-shuffle`, comente de novo
as duas linhas de `weight`, salve e recrie o gateway:

```bash
docker compose up -d --force-recreate --wait litellm
```

## Contagem exata, sem o Grafana

O quadro mostra taxas. Para contar requisição por requisição, com qualquer estratégia, mande 40, uma
por vez, e conte quem atendeu cada uma (cabeçalho `llm_provider-x-simulado-nome`):

```bash
for i in $(seq 40); do
  curl -s -o /dev/null -D - http://localhost:4000/v1/chat/completions \
    -H "Authorization: Bearer $CHAVE" \
    -H "Content-Type: application/json" \
    -d '{"model": "lab-roteamento",
      "messages": [{"role": "user", "content": "Qual o prazo do pedido 123?"}]}' |
    grep -i '^llm_provider-x-simulado-nome'
done | tr -d '\r' | sort | uniq -c
```

A mesma contagem no Prometheus (<http://127.0.0.1:9090>), na aba **Query**, desde a última vez
que o gateway subiu:

```promql
sum by (api_base) (litellm_deployment_total_requests_total{model_group="lab-roteamento"})
```

## Medido no laboratório

Na 1.108.21, em 21/12/2026 (macOS), seguindo este README: a carga de 2 requisições por segundo por
2 minutos em cada estratégia, contada no Prometheus desde a recriação do gateway. A taxa é a
mediana do quadro durante a carga. Nenhuma requisição falhou.

| Estratégia | `simulado` | `simulado-b` | No quadro (req/s) |
|---|---|---|---|
| `simple-shuffle` | 113 | 127 | 0,9 e 1,1 |
| `simple-shuffle`, `weight` 3 e 1 | 182 | 59 | 1,5 e 0,5 |
| `latency-based-routing`, `simulado-b` a 800 ms | 238 | 2 | 2 e 0 |
| `cost-based-routing`, `simulado-b` pela metade do preço | 0 | 241 | 0 e 2 |
| `usage-based-routing-v2` | 120 | 120 | 1 e 1 |

O sorteio, com ou sem peso, varia a cada rodada; latência, custo e uso seguem o que medem. O loop de
40 requisições, com `simple-shuffle`, deu 20 e 20.

## Parar

Para tudo e apaga o banco, as métricas e a chave de leitura do Prometheus e do Grafana:

```bash
docker compose --profile observabilidade down -v
```

Sem o `--profile observabilidade`, o Prometheus e o Grafana ficam no ar.

## Erros comuns

**`required variable GRAFANA_ADMIN_PASSWORD is missing a value`** em qualquer comando do Compose:
o `.env` foi criado antes da senha do Grafana existir. Rode `compartilhado/ambiente/preparar.sh`,
na raiz do repositório.

**A divisão não mudou depois de trocar a estratégia.** O `config.yaml` pode não ter sido salvo: no
VS Code, a aba do arquivo mostra um ponto no lugar do X enquanto há mudança sem salvar. Salve antes
de recriar o gateway. Se o arquivo está salvo, o gateway não foi recriado: rode
`docker compose up -d --force-recreate --wait litellm`. Se um bloco de provedor está ativo, ele não
afeta o grupo de laboratório, mas afeta `atendimento-rapido` e `pesquisa-forte`: neles, a estratégia
só escolhe entre os destinos de `order: 1`.

**Com `latency-based-routing`, tudo continua no `simulado` depois de voltar a latência do
`simulado-b`.** A estratégia guarda a latência antiga por até 1 hora depois da última resposta do
grupo, e o `simulado-b` não é medido de novo enquanto o `simulado` atende. Recrie o gateway.

**A carga para com `falta a variavel CHAVE`.** A variável não foi exportada neste terminal (cada
terminal tem as suas): rode de novo o `export CHAVE=...` de [Subir](#subir). Se a mensagem for
`o gateway recusou a chave`, a variável tem outro valor: rode o mesmo `export` de novo.

**O quadro do Grafana está vazio.** Sem tráfego, não há linha: rode a carga. A coleta é a cada
5 s, e a taxa usa uma janela de pelo menos 20 s: espere meio minuto. Confira se o período do
painel inclui a carga.

**`container acme-ai-gateway-litellm-1 exited (1)`** depois de recriar: erro de indentação no
`config.yaml`. Veja [Erros comuns da aula 2.3](../2.3-anatomia-do-config/README.md#erros-comuns).

Mais sobre os painéis, as métricas e os limites do laboratório no
[README da observabilidade](../../compartilhado/observabilidade/README.md).

## Referências

- Código da versão 1.108.21, fonte do comportamento descrito nesta aula:
  [estratégias aceitas](https://github.com/BerriAI/litellm/blob/v1.108.21/litellm/router_utils/routing_groups.py),
  [simple-shuffle](https://github.com/BerriAI/litellm/blob/v1.108.21/litellm/router_strategy/simple_shuffle.py),
  [latency-based-routing](https://github.com/BerriAI/litellm/blob/v1.108.21/litellm/router_strategy/lowest_latency.py),
  [cost-based-routing](https://github.com/BerriAI/litellm/blob/v1.108.21/litellm/router_strategy/lowest_cost.py),
  [usage-based-routing-v2](https://github.com/BerriAI/litellm/blob/v1.108.21/litellm/router_strategy/lowest_tpm_rpm_v2.py) e
  [least-busy](https://github.com/BerriAI/litellm/blob/v1.108.21/litellm/router_strategy/least_busy.py).
- Documentação do LiteLLM (linha mais nova): [estratégias de roteamento](https://docs.litellm.ai/docs/routing),
  [balanceamento no proxy](https://docs.litellm.ai/docs/proxy/load_balancing) e
  [métricas do Prometheus](https://docs.litellm.ai/docs/proxy/prometheus).
- Docker: [perfis do Compose](https://docs.docker.com/compose/how-tos/profiles/) e
  [docker compose up](https://docs.docker.com/reference/cli/docker/compose/up/).
