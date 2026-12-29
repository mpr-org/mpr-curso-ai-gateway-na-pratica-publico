# Aula 3.5 · Laboratório de falha

> **Antes de começar:** no repositório do curso, rode `git pull` na `main` para ter a versão mais atualizada.
> Se você já editou o `config.yaml` desta pasta e o `git pull` parar com um erro, siga
> [Antes do git pull](../2.6-seus-provedores/README.md#antes-do-git-pull), a partir desta pasta.

Estado no fim da aula: o da 3.4, com o grupo de laboratório `lab-roteamento` em **dois níveis de
`order`**: o `simulado` faz o papel do provedor A (`order: 1`) e o `simulado-b`, o do provedor B, a
reserva (`order: 2`). Nesta aula você derruba o provedor A duas vezes, com a mesma carga: com o
gateway no padrão e com os três ajustes da 3.4. Nenhum contêiner novo.

| Arquivo | O que faz |
|---|---|
| `config.yaml` | o estado da 3.4, com o `lab-roteamento` em dois níveis de `order` e os três ajustes juntos em `router_settings` |
| `override.yaml` | monta o `config.yaml` desta pasta no gateway |
| `compose.yaml` | os blocos da 3.4: gateway, simulados, Prometheus, Grafana e carga |

Os blocos de provedor vêm comentados: deixe-os assim nesta aula. A carga desta aula pede só o
`lab-roteamento`, que usa os dois simulados.

## O grupo do laboratório

```yaml
  - model_name: lab-roteamento
    litellm_params:
      api_base: http://simulado:8000/v1
      order: 1                            # provedor A
  - model_name: lab-roteamento
    litellm_params:
      api_base: http://simulado-b:8000/v1
      order: 2                            # provedor B, a reserva
```

A carga desta aula pede o `lab-roteamento`. Enquanto o A responde, todo o tráfego vai para ele: a
reserva só entra quando o principal falha.

## Primeiro ensaio: o gateway no padrão

### Comentar os três ajustes

O `config.yaml` vem como fica no fim da aula, com os três ajustes da 3.4 ativos. Para o ensaio no
padrão, comente as três linhas de `router_settings` (no VS Code, selecione as três e use o atalho de
comentário, `Ctrl+/` ou `Cmd+/`) e salve:

```yaml
  # num_retries: 0      # sem nova tentativa: a requisição vai direto para a reserva
  # timeout: 3          # se o destino travar, em 3 s o gateway desiste dele
  # cooldown_time: 5    # por quanto tempo um destino que vem falhando fica de lado
```

### Subir

A partir da raiz do repositório:

```bash
cd aulas/3.5-laboratorio-de-falha
docker compose --profile observabilidade up -d --wait
```

Se o `cd` disser que a pasta não existe (`no such file or directory`), o terminal ainda está na
pasta da aula anterior: volte para a raiz com `cd ../..` e repita.

Leia a master key do `.env` para uma variável do terminal, sem mostrá-la na tela, como na
[3.2](../3.2-estrategias-de-roteamento/README.md#subir):

```bash
export CHAVE="$(sed -n 's/^LITELLM_MASTER_KEY=//p' ../../.env | tr -d '\r\n')"
```

### Aquecer

Uma carga leve, de 1 requisição por segundo por 40 s:

```bash
docker compose run --rm -T -e CHAVE -e MODELO=lab-roteamento -e TAXA=1 -e DURACAO=40s carga
```

Enquanto o aquecimento roda, abra um segundo terminal, entre na pasta da aula a partir da raiz do
repositório e copie a senha do Grafana:

```bash
cd aulas/3.5-laboratorio-de-falha
sed -n 's/^GRAFANA_ADMIN_PASSWORD=//p' ../../.env | tr -d '\r\n' | pbcopy
```

No Linux, troque `pbcopy` por `xclip -selection clipboard` (no Wayland, `wl-copy`). No WSL2, por
`clip.exe`. A senha é copiada agora, e não ao subir, porque copiar o comando do aquecimento a tiraria
da área de transferência.

Abra o painel **Operação do AI Gateway** (<http://127.0.0.1:3000/d/acme-operacao>) e entre com o
usuário `admin` e a senha copiada. Depois do login, copie qualquer outro texto, para tirar a senha da
área de transferência.

Troque o intervalo do painel para **Last 5 minutes**: no padrão, de 30 min, a carga de 60 s ocupa
cerca de 3% da largura do quadro. Role até a linha **Deployments, cooldown e fallback (aula 3.5)**.
No quadro **Tráfego por api_base e model_id**, todo o tráfego está no `simulado`.

O quadro calcula a taxa sobre os últimos 20 s ou mais. Sem aquecer, a linha do `simulado` mal começa
a se formar quando chega a hora da queda; aquecido, ela já está no quadro antes da carga.

### A carga e a queda

No primeiro terminal, depois de o aquecimento terminar, a carga: 5 requisições por segundo durante
60 s, com o cliente esperando até 10 s por resposta.

```bash
docker compose run --rm -T -e CHAVE -e MODELO=lab-roteamento -e TAXA=5 -e DURACAO=60s \
  -e TIMEOUT=10s carga
```

Cerca de 15 s depois de a carga começar, derrube o provedor A no segundo terminal, o da senha do
Grafana (ele não precisa da `CHAVE`):

```bash
docker compose stop -t 0 simulado
```

O `-t 0` derruba na hora. Sem ele, o simulado continua respondendo até o Docker matar o contêiner.

Cerca de 20 s depois da queda, religue o A e espere o resumo da carga no primeiro terminal:

```bash
docker compose start simulado
```

### O resumo no padrão

```text
Resultado: 301 enviadas em 60,2 s (5,0 req/s; pedido 5), 0 nao enviadas
  sucesso           250  83,1%  ################################
  sem resposta       51  16,9%  ## (timeout 10s/conexao)
Latencia (ms)          p50     p95     p99     max
  sucessos             216     236     269     297
  todas                216  10.002  10.002  10.002
Erros vistos entre 24,6 s e 34,6 s (janela de 10,0 s)
```

Cerca de uma em cada seis requisições fica `sem resposta`: são as enviadas nos 10 s depois da queda
(51 ou 52 de cerca de 300 nos testes do curso). No padrão, o gateway espera o provedor A bem mais que
os 10 s do cliente, então o cliente desiste antes, mesmo com o B de pé. Só cerca de 10 s depois da
queda o gateway passa a mandar as requisições para o B; quando o A volta, as que ainda estavam
esperando por ele terminam juntas.

No quadro **Tráfego por api_base e model_id**, a linha do `simulado-b` aparece depois da queda e
some quando o A volta; o A volta com um pico, das requisições que terminam juntas. Tudo isso
aparece antes do fim da carga.

## Segundo ensaio: os três ajustes

Tire o comentário das três linhas de `router_settings`, salve e recrie o gateway: ele só lê o
`config.yaml` quando sobe.

```bash
docker compose up -d --force-recreate --wait litellm
```

Recriar o gateway zera os contadores dele: aqueça de novo e repita a mesma carga e a mesma queda, nos
mesmos tempos.

```bash
docker compose run --rm -T -e CHAVE -e MODELO=lab-roteamento -e TAXA=1 -e DURACAO=40s carga
docker compose run --rm -T -e CHAVE -e MODELO=lab-roteamento -e TAXA=5 -e DURACAO=60s \
  -e TIMEOUT=10s carga
```

No segundo terminal, cerca de 15 s depois de a carga começar e cerca de 20 s depois da queda:

```bash
docker compose stop -t 0 simulado
docker compose start simulado
```

### O resumo com os três ajustes

```text
Resultado: 301 enviadas em 60,2 s (5,0 req/s; pedido 5), 0 nao enviadas
  sucesso           301 100,0%  ######################################
Latencia (ms)          p50     p95     p99     max
  sucessos             216   3.257   3.284   3.320
  todas                216   3.257   3.284   3.320
Nenhum erro visto pelo cliente.
```

Nenhuma requisição fica sem resposta. Logo depois da queda, cada requisição espera os 3 s do
`timeout` no A e vai para o B: leva cerca de 3,3 s. É isso que leva o p95 da carga inteira para
perto de 3,3 s. Fora dessa janela lenta, o B responde em cerca de 0,2 s até o A voltar. Como na
3.4, o `cooldown_time` é a duração da pausa do A, não o tempo até a troca.

Quanto tempo a resposta fica lenta depende do sistema. Nos testes do curso:

| Sistema | Janela lenta depois da queda |
|---|---|
| macOS, Docker Desktop | cerca de 5 s, em 4 de 5 rodadas |
| Ubuntu 24.04 | cerca de 5 s em 1 de 3 rodadas; nas outras duas, nenhuma |
| Fedora 45 | três trechos lentos em todas as rodadas, cerca de 21 s do primeiro ao último |

No Fedora, quando a pausa de 5 s do A acaba, o gateway tenta o A de novo: a requisição espera mais
3 s e o A volta para a pausa. Por isso a janela se repete a cada 8 a 10 s até o A voltar. O WSL2 não
foi medido.

Veja essa janela lenta no quadro **Latência total: média, p50 e p95**, na linha **Latência, TTFT,
erros e gasto**: o p95 sobe durante a queda. O quadro calcula o p95 por faixas de tempo e mostra
um valor maior que o do resumo; o valor exato é o do resumo. No quadro **Estado dos deployments**,
o `simulado` fica laranja enquanto falha.

Quando a requisição ao A falha na hora, sem esperar o `timeout`, a janela lenta não aparece e o
p95 fica perto de 0,25 s. Para ver a janela, repita a carga e a queda.

Depois do `start`, o A volta a receber tráfego em alguns segundos.

## Parar

Para tudo e apaga o banco, as métricas e a chave de leitura do Prometheus e do Grafana:

```bash
docker compose --profile observabilidade down -v
```

Sem o `--profile observabilidade`, o Prometheus e o Grafana ficam no ar.

## Erros comuns

**O primeiro ensaio não tem nenhuma requisição sem resposta.** O gateway já estava no ar com os
três ajustes, e o `up -d` não relê o `config.yaml`. Com as três linhas comentadas, recrie com
`docker compose up -d --force-recreate --wait litellm` e repita.

**O segundo ensaio dá o mesmo resultado do primeiro.** O gateway ainda roda o `config.yaml` de
antes: o `up -d` sem `--force-recreate` não relê o arquivo. Recrie com
`docker compose up -d --force-recreate --wait litellm` e repita.

**A carga para com `o gateway falhou ao conferir a chave`.** A variável `CHAVE` não está no
terminal: rode de novo a linha do `export CHAVE=...`, na pasta da aula.

**`required variable GRAFANA_ADMIN_PASSWORD is missing a value`** em qualquer comando do Compose: a
senha do Grafana não está no `.env`. Rode `compartilhado/ambiente/preparar.sh` a partir da raiz: ele
gera só os segredos que faltam.

## Referências

- Documentação do LiteLLM (linha mais nova):
  [retries, timeout e cooldown](https://docs.litellm.ai/docs/proxy/reliability) e
  [prioridade por order](https://docs.litellm.ai/docs/proxy/load_balancing).
- [Gerador de carga](../../compartilhado/carga/README.md): variáveis, modos e como ler o resumo.
- [Observabilidade](../../compartilhado/observabilidade/README.md): os painéis do Grafana.
