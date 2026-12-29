# Aula 3.4 · Fallback entre provedores

> **Antes de começar:** no repositório do curso, rode `git pull` na `main` para ter a versão mais atualizada.
> Se você já editou o `config.yaml` desta pasta e o `git pull` parar com um erro, siga
> [Antes do git pull](../2.6-seus-provedores/README.md#antes-do-git-pull), a partir desta pasta.

Estado no fim da aula: o grupo `atendimento-rapido` tem uma **reserva em dois níveis**, o próximo
`order` do grupo e o grupo `atendimento-reserva`, e o roteador usa **três ajustes** (`num_retries: 0`,
`timeout: 3` e `cooldown_time: 5`). A requisição que não cabe na janela de contexto do grupo vai para
`pesquisa-forte`, uma reserva própria para esse motivo. Nenhum contêiner novo: a reserva usa os
simulados que já existem.

| Arquivo | O que faz |
|---|---|
| `config.yaml` | o estado da 3.3, com dois níveis de `order` em `atendimento-rapido`, o grupo `atendimento-reserva`, a janela de contexto e os três ajustes |
| `override.yaml` | monta o `config.yaml` desta pasta no gateway |
| `compose.yaml` | os blocos da 3.3: gateway, simulados, Prometheus, Grafana e carga |

Os blocos de provedor vêm comentados: deixe-os assim nesta aula. Veja
[Se você tirar o comentário de um provedor](#se-você-tirar-o-comentário-de-um-provedor).

## A reserva em dois níveis

No `atendimento-rapido`, o gateway só escolhe entre os destinos de menor `order`. Se o `order: 1`
falha, a requisição passa para o `order: 2`: é o primeiro nível de reserva, sem nenhuma linha a mais.

```yaml
  - model_name: atendimento-rapido
    litellm_params:
      api_base: http://simulado:8000/v1
      order: 1                            # destino principal
  - model_name: atendimento-rapido
    litellm_params:
      api_base: http://simulado-b:8000/v1
      order: 2                            # 1º nível de reserva
```

Até a 3.3, os dois simulados ficavam no `order: 2`, como reserva dos provedores. Nesta aula, sem
provedor ativo, o `simulado` vira o destino principal e o `simulado-b`, a reserva.

O segundo nível é outro grupo, `atendimento-reserva`. Aqui ele aponta para o `simulado-b`; em produção,
a reserva é outro provedor de verdade. Quem liga um grupo ao outro é o `fallbacks`, em
`router_settings`, junto com os três ajustes. Neste laboratório, o `atendimento-reserva` fica no
mesmo `simulado-b` do `order: 2`: se ele cair, os dois níveis caem juntos. Aqui você vê a
configuração; o segundo nível de verdade é outro provedor.


```yaml
router_settings:
  fallbacks:
    - atendimento-rapido: [atendimento-reserva]
  num_retries: 0      # sem nova tentativa: a requisição vai direto para a reserva
  timeout: 3          # se o destino travar, em 3 s o gateway desiste dele
  cooldown_time: 5    # por quanto tempo um destino que vem falhando fica de lado
```

O `cooldown_time` é a duração da pausa, não o tempo até a troca. 5 segundos também é o padrão da
1.108.21; a linha fica escrita para não depender dele. Na 3.3, o `num_retries` era 2: com reserva,
repetir no mesmo destino só atrasa a troca.

## Subir

Se você não voltou o `.env` no fim da 3.3, volte agora: siga
[Voltar o .env](../3.3-timeout-e-retry/README.md#voltar-o-env), a partir desta pasta. A latência do
`simulado-b` não aparece nas requisições desta aula, mas atrasa a reserva quando o `simulado` cai.

A partir da raiz do repositório:

```bash
cd aulas/3.4-fallback
docker compose --profile observabilidade up -d --wait
```

Se o `cd` disser que a pasta não existe (`no such file or directory`), o terminal ainda está na
pasta da aula anterior: volte para a raiz com `cd ../..` e repita.

Mudou o `config.yaml`? Recrie o gateway: o `up -d` não relê o arquivo.

```bash
docker compose up -d --force-recreate --wait litellm
```

## A reserva por motivo: a janela de contexto

Uma requisição longa demais para a janela de contexto do modelo não melhora com outra tentativa nem com
uma reserva do mesmo tamanho. São três peças:

```yaml
    model_info:
      max_input_tokens: 100      # nos dois destinos do atendimento-rapido
router_settings:
  enable_pre_call_checks: true
  context_window_fallbacks:
    - atendimento-rapido: [pesquisa-forte]
```

- `max_input_tokens`, no `model_info` de cada destino: o tamanho da janela, em tokens. Aqui é pequeno
  de propósito, para o exemplo caber na tela. Fica nos **dois** destinos do `atendimento-rapido`:
  destino que não declara o seu herda o valor de outro destino com o mesmo `model`, e qual valor
  depende da ordem no arquivo.
- `enable_pre_call_checks: true`: o gateway mede a requisição antes de enviar e descarta o destino em que
  ele não cabe.
- `context_window_fallbacks`: manda a requisição que não coube para `pesquisa-forte`, uma reserva
  diferente da do `fallbacks`. O `pesquisa-forte` tem `max_input_tokens: 100000`, para comportar a
  requisição longa.

## A requisição curta

Leia a master key do `.env` para uma variável do terminal, sem mostrá-la na tela:

```bash
LITELLM_MASTER_KEY="$(sed -n 's/^LITELLM_MASTER_KEY=//p' ../../.env | tr -d '\r\n')"
```

E mande a requisição curta:

```bash
curl -s -o /dev/null -D - http://localhost:4000/v1/chat/completions \
  -H "Authorization: Bearer $LITELLM_MASTER_KEY" \
  -H "Content-Type: application/json" \
  -d '{"model": "atendimento-rapido",
    "messages": [{"role": "user", "content": "Qual o prazo do pedido 123?"}]}' |
  grep -i -E '^HTTP|x-simulado-nome|model-group|attempted-fallbacks'
```

```text
HTTP/1.1 200 OK
llm_provider-x-simulado-nome: simulado
x-litellm-model-group: atendimento-rapido
x-litellm-attempted-fallbacks: 0
```

Resposta 200 pelo destino principal (`simulado`, o `order: 1`), sem fallback.

## A requisição longa

O `printf` monta uma requisição de 400 palavras (415 tokens na contagem do gateway, antes de enviar) e o
`curl` a envia:

```bash
printf '{"model": "atendimento-rapido",
  "messages": [{"role": "user", "content": "%s"}]}' \
  "$(printf 'palavra %.0s' $(seq 1 400))" |
curl -s -o /dev/null -D - http://localhost:4000/v1/chat/completions \
  -H "Authorization: Bearer $LITELLM_MASTER_KEY" \
  -H "Content-Type: application/json" -d @- |
  grep -i -E '^HTTP|x-simulado-nome|model-group|attempted-fallbacks'
```

```text
HTTP/1.1 200 OK
llm_provider-x-simulado-nome: simulado
x-litellm-model-group: pesquisa-forte
x-litellm-attempted-fallbacks: 1
```

Também 200, mas pelo grupo `pesquisa-forte` (`x-litellm-model-group`), com
`x-litellm-attempted-fallbacks: 1`. O gateway percebeu que a requisição não cabia e trocou de grupo antes
de enviar ao provedor. O `x-simulado-nome` continua `simulado` porque, neste laboratório, o
`pesquisa-forte` também fica nele: quem mostra o grupo é o `x-litellm-model-group`.

Medido na 1.108.21 em 22/12/2026. Os cabeçalhos `x-litellm-attempted-*` só aparecem em respostas 200
(medido em 21/12/2026).

## Se você tirar o comentário de um provedor

- O bloco do provedor entra no `order: 1` junto com o `simulado`, e o gateway sorteia entre os dois.
  Para o provedor ficar sozinho no `order: 1`, comente o bloco do `simulado` de `order: 1`.
- A requisição longa deixa de ir para o `pesquisa-forte`. O bloco do provedor não tem o
  `max_input_tokens: 100`, e o gateway usa a janela real do modelo, de muitos milhares de tokens: o
  requisição cabe nele e volta com `attempted-fallbacks: 0`.
- Com o `timeout: 3`, uma resposta do provedor que passe de 3 segundos sai pela reserva.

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

**A longa volta 200 com `x-litellm-attempted-fallbacks: 0`.** O gateway ainda roda o `config.yaml` de
antes: recrie com `docker compose up -d --force-recreate --wait litellm`. Se um bloco de provedor está
ativo, veja [Se você tirar o comentário de um provedor](#se-você-tirar-o-comentário-de-um-provedor).

**A longa volta `400` com `Fallback to pesquisa-forte also failed`.** O `pesquisa-forte` ficou sem o
seu `max_input_tokens`. Todos os destinos usam o mesmo modelo, `openai/simulado`, e um destino sem
a linha herda o valor de outro destino com o mesmo `model`: sem ela no `pesquisa-forte`, o limite de
100 do `atendimento-rapido` vale nele também. Volte a linha `max_input_tokens: 100000` e recrie o gateway.

**A longa volta `400` com `No fallback was attempted`.** O `context_window_fallbacks` existe, mas não
lista o `atendimento-rapido`. Nesse caso o erro de janela de contexto volta para a aplicação e não
passa pelo `fallbacks` geral.

## Referências

- Documentação do LiteLLM (linha mais nova):
  [retries e fallbacks](https://docs.litellm.ai/docs/proxy/reliability) (`fallbacks`,
  `context_window_fallbacks`, `enable_pre_call_checks` e `max_input_tokens` por destino) e
  [prioridade por order](https://docs.litellm.ai/docs/proxy/load_balancing).
- Código da versão 1.108.21, fonte do comportamento descrito nesta aula:
  [roteador](https://github.com/BerriAI/litellm/blob/v1.108.21/litellm/router.py) (a reserva por
  `order` entra antes do grupo do `fallbacks`; o erro de janela de contexto pula a reserva por `order`
  e, com o `context_window_fallbacks` sem o grupo, volta ao cliente; `_pre_call_checks` descarta o
  destino em que a requisição não cabe) e
  [valores padrão](https://github.com/BerriAI/litellm/blob/v1.108.21/litellm/constants.py)
  (`DEFAULT_COOLDOWN_TIME_SECONDS`).
