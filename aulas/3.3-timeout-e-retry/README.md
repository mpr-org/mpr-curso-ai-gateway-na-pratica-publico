# Aula 3.3 · Timeout e retry

> **Antes de começar:** no repositório do curso, rode `git pull` na `main` para ter a versão mais atualizada.
> Se você já editou o `config.yaml` desta pasta e o `git pull` parar com um erro, siga
> [Antes do git pull](../2.6-seus-provedores/README.md#antes-do-git-pull), a partir desta pasta.

Estado no fim da aula: o roteador espera **3 segundos** por tentativa (`timeout: 3`) e faz até
**duas novas tentativas** (`num_retries: 2`). O grupo de laboratório `lab-roteamento` fica com um
destino só, o `simulado-b`, para cada nova tentativa cair no mesmo lugar.

| Arquivo | O que faz |
|---|---|
| `config.yaml` | o estado da 3.2, com `lab-roteamento` num destino só e `timeout` e `num_retries` em `router_settings` |
| `override.yaml` | monta o `config.yaml` desta pasta no gateway |
| `compose.yaml` | os blocos da 3.2: gateway, simulados, Prometheus, Grafana e carga |

```yaml
router_settings:
  routing_strategy: simple-shuffle
  timeout: 3        # segundos por tentativa, não para a requisição inteira
  num_retries: 2    # novas tentativas depois da primeira: até 3 requisições ao destino
```

O `timeout` e o `num_retries` valem para todos os grupos. Os blocos de provedor vêm comentados,
como na 3.2: deixe-os assim. Com um provedor real ativo, uma resposta que passasse de 3 segundos
viraria até três requisições cobradas, e a resposta final viria do simulado, a reserva do grupo. A
demonstração usa só `lab-roteamento`, que não tem provedor real.

## Subir

A partir da raiz do repositório:

```bash
cd aulas/3.3-timeout-e-retry
docker compose --profile observabilidade up -d --wait
```

Se o `cd` disser que a pasta não existe (`no such file or directory`), o terminal ainda está na
pasta da aula anterior: volte para a raiz com `cd ../..` e repita.

Leia a master key do `.env` para uma variável do terminal, sem mostrá-la na tela:

```bash
LITELLM_MASTER_KEY="$(sed -n 's/^LITELLM_MASTER_KEY=//p' ../../.env | tr -d '\r\n')"
```

## Deixar o simulado-b lento

Grave a latência no fim do `.env`, sem abrir o arquivo (ele guarda a master key), e aplique. O
`up -d` recria só o `simulado-b`; os três serviços que rodam uma vez rodam de novo, como na 3.2:

```bash
printf '\nSIMULADO_B_LATENCIA_MS=10000\n' >> ../../.env
docker compose --profile observabilidade up -d --wait
```

Agora o `simulado-b` leva 10 segundos para responder, mais que o `timeout` de 3.

## A requisição que o usuário espera

```bash
curl -s -o /dev/null -w '%{http_code} em %{time_total}s\n' \
  http://localhost:4000/v1/chat/completions \
  -H "Authorization: Bearer $LITELLM_MASTER_KEY" \
  -H "Content-Type: application/json" \
  -d '{"model": "lab-roteamento",
    "messages": [{"role": "user", "content": "Qual o prazo do pedido 123?"}]}'
```

A requisição volta com `408` depois de 13 a 16 segundos: três tentativas de 3 segundos e, depois de
cada uma que falha, uma pausa de base meio segundo, 1 s e 2 s, que dobra a cada vez, mais um
sorteio de até 0,75 s (por isso duas pausas vizinhas às vezes saem quase iguais). A última pausa vem
depois da terceira tentativa, antes do erro. Sem o
`-o /dev/null`, o corpo do erro mostra `timeout value=3.0` e `No fallback was attempted`: o grupo
ainda não tem reserva (fica para a 3.4). Numa máquina carregada, o tempo pode passar de 15 segundos.

## As tentativas no log do simulado

Quem mostra as novas tentativas é o log do `simulado-b`, uma linha por requisição que chegou a ele.
Espere uns 10 segundos depois do erro (a última tentativa só termina no simulado quando a latência
acaba) e rode:

```bash
docker compose logs --tail 6 simulado-b | grep 'POST /v1/chat/completions'
```

São três linhas: a requisição original e as duas novas tentativas. O `200` de cada linha é a visão
do simulado, que terminou de dormir os 10 segundos; o gateway já tinha desistido de cada uma no
`timeout`. Cada tentativa deixa duas linhas no log, a da requisição e o aviso de que o cliente
desistiu: as 6 últimas são as três tentativas da requisição mais recente, por mais tempo que tenha
passado.

## A contagem no log do gateway

O gateway também escreve quantas novas tentativas fez, e a linha já está lá quando o erro chega:

```bash
docker compose logs litellm | grep -o 'LiteLLM Retried: [0-9]* times' | tail -1
```

`LiteLLM Retried: 2 times` são as duas novas tentativas, além da original. O gateway conta só as
novas tentativas (2); o log do `simulado-b` mostra todas as requisições que chegaram a ele (3). O
`tail -1` fica com a contagem da requisição mais recente. Aqui não cabe o `--tail 6` do simulado:
a checagem de saúde do gateway e a coleta do Prometheus escrevem no log a cada poucos segundos, e
a linha da contagem sai das últimas em menos de 20 segundos.

## Mudar o número de tentativas

No `config.yaml`, troque `num_retries: 2` por `1` e depois por `0`. A cada troca, recrie o gateway e
repita a requisição e o `grep` do log do gateway (o gateway recriado começa com o log vazio):

```bash
docker compose up -d --force-recreate --wait litellm
```

| `num_retries` | Requisições ao destino | Log do gateway | Tempo até o erro |
|---|---|---|---|
| 0 | 1 | nenhuma linha | 3,1 a 3,6 s |
| 1 | 2 | `LiteLLM Retried: 1 times` | 7,8 a 9,1 s |
| 2 | 3 | `LiteLLM Retried: 2 times` | 13,0 a 15,0 s |

Medido na 1.108.21 em 22/12/2026, com `timeout: 3`, o simulado a 10 s e um destino no grupo, três
repetições por linha. O sorteio nas pausas faz o tempo oscilar de uma requisição para outra e de uma
máquina para outra. Sem a linha `num_retries`, o gateway já faz duas novas tentativas: 3
requisições e o erro em 13,7 a 14,3 s, como com `num_retries: 2`.

Num timeout, a nova tentativa não evita o destino que acabou de falhar: num grupo com dois destinos,
ela pode cair duas ou três vezes seguidas no mesmo destino lento, e sem pausa (medido em
21/12/2026). Para trocar de destino depois de um erro,
o recurso é o fallback, da próxima aula.

Cada nova tentativa é mais uma requisição ao provedor. Com provedor real, a mesma pergunta pode ser
cobrada até três vezes, e um provedor sobrecarregado recebe ainda mais carga. Retry ajuda contra
soluços; contra queda, é preciso uma reserva (aula 3.4).

Volte para `num_retries: 2` e recrie o gateway antes de seguir:

```bash
docker compose up -d --force-recreate --wait litellm
```

## Ver no Grafana

Copie a senha do Grafana, sem mostrá-la na tela. No macOS:

```bash
sed -n 's/^GRAFANA_ADMIN_PASSWORD=//p' ../../.env | tr -d '\r\n' | pbcopy
```

No Linux, troque `pbcopy` por `xclip -selection clipboard` (no Wayland, `wl-copy`). No WSL2, por
`clip.exe`.

Mande a [requisição](#a-requisição-que-o-usuário-espera) duas vezes. Depois, abra o painel
**Operação do AI Gateway** em <http://127.0.0.1:3000/d/acme-operacao> e entre com o usuário `admin`
e a senha copiada. Na linha **Latência, TTFT, erros e gasto**:

- **Erros por segundo, por status e grupo** mostra `408 lab-roteamento`, em picos baixos (cerca de
  0,07 por segundo) que aparecem em até uns 15 segundos depois de cada erro. A primeira requisição
  depois de recriar o gateway não aparece: ela cria a série, e a taxa só conta a partir da segunda.
  Por isso, duas vezes.
- **Latência total: média, p50 e p95** fica vazio. O gateway só registra a latência de requisição que
  deu certo: os 13 a 16 segundos de quem recebeu o `408` ficam de fora.

As novas tentativas não aparecem em nenhum quadro. Na linha **Deployments, cooldown e fallback
(aula 3.5)**, **Falhas de requisição por api_base e status** conta uma falha por requisição, não por
tentativa. A contagem de tentativas vem dos logs do gateway e do `simulado-b`.

## A latência abaixo do timeout

Agora deixe o `simulado-b` em 1,5 segundo, abaixo do `timeout` de 3. Troque o valor no `.env`,
apague a cópia de segurança que o `sed` cria e aplique:

```bash
sed -i.bak 's/^SIMULADO_B_LATENCIA_MS=10000$/SIMULADO_B_LATENCIA_MS=1500/' ../../.env
rm ../../.env.bak
docker compose --profile observabilidade up -d --wait
```

Mande a [requisição](#a-requisição-que-o-usuário-espera) três vezes. Cada uma volta `200` em pouco
mais de 1,5 segundo, com uma linha por requisição no log do `simulado-b`: a primeira tentativa
respondeu antes do `timeout`, e o gateway não precisou tentar de novo. O `timeout` só corta o que
passa dele; a resposta lenta, mas dentro do limite, chega inteira.

Em até uns 20 segundos, no Grafana, o quadro de erros volta a zero e o de latência total sai do
vazio: média e p50 em 1,5 e p95 em 1,95. O p50 e o p95 vêm de faixas (até 1 s, até 2 s, até 5 s):
o painel só sabe que as respostas ficaram entre 1 e 2 segundos e estima dentro dessa faixa. O p50
cai no meio dela, e o p95 de 1,95 já passa do real, perto de 1,6. Por isso 1,5 e não 2 segundos:
com 2, as respostas passam um pouco de 2 s, caem na faixa de 2 a 5, e o p50 e o p95 aparecem em
3,5 e 4,85, longe do real, enquanto a média mostra 2.

## Voltar o .env

Tire a linha do `.env`, apague a cópia de segurança que o `sed` cria e aplique:

```bash
sed -i.bak '/^SIMULADO_B_LATENCIA_MS=/d' ../../.env
rm ../../.env.bak
docker compose --profile observabilidade up -d --wait
```

## Parar

Para tudo e mantém o banco e as métricas:

```bash
docker compose --profile observabilidade down
```

Para tudo e apaga o banco, as métricas e a chave de leitura do Prometheus e do Grafana:

```bash
docker compose --profile observabilidade down -v
```

Sem o `--profile observabilidade`, o Prometheus e o Grafana ficam no ar.

## Erros comuns

**A requisição volta 200 em menos de 1 segundo.** O `simulado-b` não ficou lento: rode o
`docker compose --profile observabilidade up -d --wait` depois do `printf`.

**O log mostra menos linhas que o esperado.** A última tentativa ainda não terminou no simulado:
espere os 10 segundos da latência e rode o `grep` de novo.

**Logo depois de mudar o `.env`, a requisição volta `408` e o log do `simulado-b` não tem nenhuma
linha.** O `up -d` recriou o `simulado-b`, às vezes com outro endereço na rede, e o gateway guarda o
endereço antigo por até 10 segundos (o cache de DNS,
[`AIOHTTP_TTL_DNS_CACHE`](https://docs.litellm.ai/docs/proxy/config_settings), que o laboratório
baixa dos 300 s do LiteLLM para 10, no bloco do gateway em `compartilhado/compose/litellm.yaml`): as
tentativas nem chegam ao simulado. Espere uns 10 segundos e repita.

**Depois do `sed` para 1500, a requisição ainda volta `408` em uns 14 segundos.** A linha do `.env`
não era exatamente `SIMULADO_B_LATENCIA_MS=10000`, e o `sed` não trocou nada. Confira a latência com
que o simulado subiu: `docker compose logs simulado-b | grep latência`.

**`atendimento-rapido` também ficou lento.** O `simulado-b` é um dos destinos dele desde a 3.1. Volte
o `.env` antes de seguir para a próxima aula.

## Referências

- Código da versão 1.108.21, fonte do comportamento descrito nesta aula:
  [pausa entre as tentativas](https://github.com/BerriAI/litellm/blob/v1.108.21/litellm/router.py)
  (`_time_to_sleep_before_retry` e o laço de novas tentativas),
  [cálculo da pausa](https://github.com/BerriAI/litellm/blob/v1.108.21/litellm/utils.py)
  (`calculate_retry_after`), [valores padrão](https://github.com/BerriAI/litellm/blob/v1.108.21/litellm/constants.py)
  (`INITIAL_RETRY_DELAY`, `JITTER`, `DEFAULT_MAX_RETRIES`, `AIOHTTP_TTL_DNS_CACHE`) e
  [métricas do Prometheus](https://github.com/BerriAI/litellm/blob/v1.108.21/litellm/integrations/prometheus.py)
  (a latência total só é registrada em requisição com sucesso).
- Documentação do LiteLLM (linha mais nova): [timeouts](https://docs.litellm.ai/docs/proxy/timeout),
  [retries e fallbacks](https://docs.litellm.ai/docs/proxy/reliability) e
  [variáveis de ambiente](https://docs.litellm.ai/docs/proxy/config_settings).
- aiohttp, o cliente HTTP do gateway: [cache de DNS](https://docs.aiohttp.org/en/stable/client_advanced.html#tuning-the-dns-cache)
  (10 s por padrão).
- Docker: [docker compose logs](https://docs.docker.com/reference/cli/docker/compose/logs/).
