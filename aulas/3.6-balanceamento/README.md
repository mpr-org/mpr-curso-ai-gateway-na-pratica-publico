# Aula 3.6 · Balanceamento

> **Antes de começar:** no repositório do curso, rode `git pull` na `main` para ter a versão mais atualizada.
> Se você já editou o `config.yaml` desta pasta e o `git pull` parar com um erro, siga
> [Antes do git pull](../2.6-seus-provedores/README.md#antes-do-git-pull), a partir desta pasta.

Estado no fim da aula: o grupo `atendimento-rapido` divide a carga entre os dois simulados, no mesmo
`order`, com `weight: 1` nos dois e um **limite por minuto em cada destino**: `rpm: 60` no `simulado`
(destino A) e `rpm: 600` no `simulado-b` (destino B). O resto vem da 3.5. Nenhum contêiner novo. O
Módulo 4 começa deste estado.

| Arquivo | O que faz |
|---|---|
| `config.yaml` | o estado da 3.5, com o `atendimento-rapido` nos dois simulados, no mesmo `order`, com `rpm` e `weight` em cada um |
| `override.yaml` | monta o `config.yaml` desta pasta no gateway |
| `compose.yaml` | os blocos da 3.5: gateway, simulados, Prometheus, Grafana e carga |

Os blocos de provedor vêm comentados: deixe-os assim nesta aula. Veja
[Se você tirar o comentário de um provedor](#se-você-tirar-o-comentário-de-um-provedor).

## Os dois destinos e os limites

```yaml
  - model_name: atendimento-rapido
    litellm_params:
      api_base: http://simulado:8000/v1
      rpm: 60                             # destino A: 60 requisições por minuto
      weight: 1                           # pesos iguais: metade da carga para cada um
      order: 1
  - model_name: atendimento-rapido
    litellm_params:
      api_base: http://simulado-b:8000/v1
      rpm: 600                            # limite do destino B
      weight: 1
      order: 1                            # o mesmo order do A
```

O `rpm` diz quantas requisições por minuto o destino aceita. Os números daqui são inventados para o
laboratório; os seus vêm do painel da sua conta no provedor ou da documentação dele, e mudam por conta,
por modelo e pelo nível de uso.

O `rpm` faz duas coisas:

- **Pesa o sorteio.** Sem `weight`, o `simple-shuffle` usa o `rpm` como peso: o A, com 60 de 660,
  receberia menos de um décimo da carga e nunca chegaria ao limite. Com `weight: 1` nos dois, cada
  um recebe metade.
- **Tira da escolha o destino que chegou ao limite**, mas só com `enable_pre_call_checks: true` em
  `router_settings`, a linha que já vem da 3.4. Antes de enviar, o gateway confere quantas
  requisições cada destino recebeu e deixa de fora o que chegou ao `rpm`.

**O `rpm` sozinho não recusa nada.** Sem a checagem, o A recebeu 156 de 300 requisições com limite
de 60 nos testes do curso.

Os dois destinos ficam no mesmo `order`. Com `order: 1` e `order: 2`, como na 3.5, não há divisão:
o gateway só sorteia entre os destinos de menor `order`, então o A recebe tudo até chegar ao limite, e
só então o B entra.

## Subir

A partir da raiz do repositório:

```bash
cd aulas/3.6-balanceamento
docker compose --profile observabilidade up -d --wait
```

Se o `cd` disser que a pasta não existe (`no such file or directory`), o terminal ainda está na
pasta da aula anterior: volte para a raiz com `cd ../..` e repita.

Leia a master key do `.env` para uma variável do terminal, sem mostrá-la na tela, e copie a senha do
Grafana, como na [3.2](../3.2-estrategias-de-roteamento/README.md#subir):

```bash
export CHAVE="$(sed -n 's/^LITELLM_MASTER_KEY=//p' ../../.env | tr -d '\r\n')"
sed -n 's/^GRAFANA_ADMIN_PASSWORD=//p' ../../.env | tr -d '\r\n' | pbcopy
```

No Linux, troque `pbcopy` por `xclip -selection clipboard` (no Wayland, `wl-copy`). No WSL2, por
`clip.exe`.

Abra o painel **Operação do AI Gateway** (<http://127.0.0.1:3000/d/acme-operacao>) e entre com o
usuário `admin` e a senha copiada. Depois do login, copie qualquer outro texto, para tirar a senha da
área de transferência.

No seletor de tempo, no alto da página, à direita, troque **Last 30 minutes** por **Last 5 minutes**:
no padrão, a carga de 60 s ocupa cerca de 3% da largura do quadro. Role até a linha **Sucesso por
api_base (aula 3.6)**.

## A janela do limite

O limite de cada destino vale por **60 s a partir da primeira requisição que ele recebe**, não pelo
minuto do relógio. Antes de cada carga, **não mande nada ao `atendimento-rapido` desde que o gateway
subiu ou foi recriado, ou por pelo menos 60 s**: nem um teste com `curl`, nem um aquecimento. Uma requisição antes abre a janela mais cedo: ela
zera no meio da carga, e o A passa de 60 (99 a 102 nos testes do curso, com um aquecimento de 40 s).

## Primeira carga: o A enche e o B assume

Cinco requisições por segundo durante 60 s: são 300, cinco vezes o limite do A.

```bash
docker compose run --rm -T -e CHAVE -e TAXA=5 -e DURACAO=60s carga
```

Com a carga rodando, veja no Grafana o quadro **Sucessos por api_base (requisições/s)**: no começo,
os dois destinos dividem a carga; quando o A chega a 60, a linha dele cai a zero e o B sobe para as
5 requisições por segundo. O quadro calcula a taxa sobre os últimos 20 s ou mais: a queda do A
aparece alguns segundos depois de acontecer, ainda antes do fim da carga.

```text
Resultado: 301 enviadas em 60,2 s (5,0 req/s; pedido 5), 0 nao enviadas
  sucesso           301 100,0%  ######################################
Latencia (ms)          p50     p95     p99     max
  sucessos             221     248     493   1.038
  todas                221     248     493   1.038
Nenhum erro visto pelo cliente.
```

Nenhum erro. O resumo não diz quem atendeu: veja o quadro **Sucessos acumulados por api_base e
grupo**, com 60 no `simulado` e o resto no `simulado-b` (241 de 301 nos testes do curso). O A chegou
a 60 por volta de 25 s depois do início (de 22 a 30 s nos testes do curso); dali em diante, o gateway escolheu o B antes de enviar. Não é
nova tentativa nem fallback: a requisição nem sai para o A.

## Segunda carga: os dois no limite

No `config.yaml`, no destino `simulado-b` do `atendimento-rapido`, troque `rpm: 600` por `rpm: 60`.
Em `router_settings`, comente as duas linhas do `fallbacks`:

```yaml
      rpm: 60                             # limite do destino B
```

```yaml
  # fallbacks:
  #   - atendimento-rapido: [atendimento-reserva]
```

Com o `fallbacks` ligado, quando os dois destinos chegam ao limite, a requisição vai para o
`atendimento-reserva` e o cliente não vê erro (181 de 301 pela reserva, nos testes do curso). É a
reserva da 3.4 fazendo o trabalho dela; para ver o limite, ela sai por um tempo.

Salve e recrie o gateway: ele só lê o `config.yaml` quando sobe.

```bash
docker compose up -d --force-recreate --wait litellm
```

Os dois destinos, juntos, aceitam 120 por minuto. Repita a mesma carga, sem mandar nada ao grupo
antes:

```bash
docker compose run --rm -T -e CHAVE -e TAXA=5 -e DURACAO=60s carga
```

```text
Resultado: 301 enviadas em 60,2 s (5,0 req/s; pedido 5), 0 nao enviadas
  sucesso           120  39,9%  ###############
  429               181  60,1%  #######################
Latencia (ms)          p50     p95     p99     max
  sucessos             220     246     538     770
  todas                 28     228     279     770
Erros vistos entre 24,1 s e 60,0 s (janela de 36,0 s)
```

As primeiras 120 passaram; o resto voltou com `429` (cerca de seis em cada dez). Não sobrou destino,
e o gateway recusa na hora, sem enviar nada ao provedor: o p50 de todas as respostas fica em algumas
dezenas de ms, contra uns 220 ms dos sucessos. No Grafana, o 429 aparece no quadro **Erros por segundo, por status e grupo**, na linha
**Latência, TTFT, erros e gasto**, e no **Falhas por segundo, por classe de exceção**
(`RouterRateLimitErrorBasic`). Ele não aparece nos quadros por `api_base`: a requisição recusada não
chegou a destino nenhum.

Esse limite é do destino: protege a sua conta no provedor. O limite por chave e por time, que diz
quanto cada time pode usar, é outro, assunto do Módulo 4.

## Voltar ao estado da pasta

Volte o `rpm` do `simulado-b` para 600, tire o comentário das duas linhas do `fallbacks`, salve e
recrie o gateway:

```bash
docker compose up -d --force-recreate --wait litellm
```

Se preferir, troque as edições por `git restore config.yaml` (na pasta da aula) e recrie do mesmo
jeito. O Módulo 4 começa deste estado.

## Se você tirar o comentário de um provedor

O bloco do provedor entra no mesmo `order` dos simulados. Tire o comentário do `weight: 1` dele
também: com os simulados em `weight: 1`, um destino sem `weight` tem peso zero no sorteio e só é
escolhido quando os outros saem da escolha (código da versão 1.108.21). Com provedor real, cada
requisição da carga é cobrada.

## Parar

Para tudo e apaga o banco, as métricas e a chave de leitura do Prometheus e do Grafana:

```bash
docker compose --profile observabilidade down -v
```

Sem o `--profile observabilidade`, o Prometheus e o Grafana ficam no ar.

## Erros comuns

**A primeira carga dá mais de 60 requisições no A.** Alguma requisição ao `atendimento-rapido`
chegou ao A nos 60 s antes da carga, e a janela dele zerou no meio dela. Recrie o gateway com
`docker compose up -d --force-recreate --wait litellm`, que também zera o quadro dos acumulados, e
repita a carga sem mandar nada ao grupo antes (veja [A janela do limite](#a-janela-do-limite)).

**A segunda carga não tem nenhum 429.** Duas causas:

- as duas linhas do `fallbacks` continuam ativas, e a reserva atende o excedente: comente as duas;
- o gateway ainda roda o `config.yaml` de antes: o `up -d` sem `--force-recreate` não relê o
  arquivo. Recrie com `docker compose up -d --force-recreate --wait litellm` e repita.

**A carga para com `o gateway falhou ao conferir a chave`.** A variável `CHAVE` não está no
terminal: rode de novo a linha do `export CHAVE=...`, na pasta da aula.

**`required variable GRAFANA_ADMIN_PASSWORD is missing a value`** em qualquer comando do Compose: a
senha do Grafana não está no `.env`. Rode `compartilhado/ambiente/preparar.sh` a partir da raiz: ele
gera só os segredos que faltam.

## Referências

- Documentação do LiteLLM (linha mais nova):
  [campos do destino](https://docs.litellm.ai/docs/router/learn/deployments_and_model_groups)
  (`weight`, `rpm` e `tpm` como pesos do `simple-shuffle` e `rpm` e `tpm` como limite nas checagens
  antes do envio), [estratégias](https://docs.litellm.ai/docs/router/learn/strategies) e
  [balanceamento no proxy](https://docs.litellm.ai/docs/proxy/load_balancing).
- [Gerador de carga](../../compartilhado/carga/README.md): variáveis, modos e como ler o resumo.
- [Observabilidade](../../compartilhado/observabilidade/README.md): os painéis do Grafana.
