# Aula 7.3 · Agente do time Pesquisa

> **Antes de começar:** no repositório do curso, rode `git pull` na `main` para ter a versão mais atualizada.

Estado no fim da aula: tudo da [aula 7.2](../7.2-app-atendimento/), mais um servidor MCP com duas ferramentas fictícias, o time `pesquisa` e um agente. O time pode **buscar em documentos** e não pode **enviar e-mail**. Quem decide é o gateway.

```text
agente-pesquisa ──(chave do time)──► litellm ──/v1──► simulado   (modelo pesquisa-forte)
                                        └─────/mcp──► ferramentas (buscar_documentos, enviar_email)
```

| Arquivo | O que faz |
|---|---|
| `config.yaml` | os modelos e o servidor de ferramentas em `mcp_servers` |
| `override.yaml` | monta o `config.yaml` no gateway e o liga à rede interna das ferramentas |
| `compose.yaml` | inclui os blocos compartilhados e o `override.yaml` |
| [`compartilhado/acme/criar_times.py`](../../compartilhado/acme/criar_times.py) | o time `pesquisa` e quais ferramentas ele usa |
| [`compartilhado/acme/agente/agente.py`](../../compartilhado/acme/agente/agente.py) | o agente |
| [`compartilhado/acme/ferramentas/servidor.py`](../../compartilhado/acme/ferramentas/servidor.py) | as duas ferramentas |

## Subir

Antes, preencha o `.env` (veja o [README principal](../../README.md#configuração)). Depois, nesta pasta:

```bash
docker compose up -d --build --wait
```

## Rodar o agente

O agente não fica no ar: ele roda uma vez e termina.

```bash
docker compose run --rm --build agente-pesquisa "Qual é o prazo para pedir reembolso na Acme?"
```

A saída tem três partes:

```text
1) Ferramentas que o gateway entregou ao time:
   - ferramentas_acme-buscar_documentos

2) Pergunta: Qual é o prazo para pedir reembolso na Acme?
   o modelo pediu a ferramenta ferramentas_acme-buscar_documentos
   a ferramenta devolveu: # Reembolso (documento fictício da Acme) ...
   resposta do agente: ...

3) Chamada forçada de ferramentas_acme-enviar_email, com a mesma chave:
   erro: sim
   o gateway respondeu: Error: Tool 'enviar_email' is not allowed for your key/team on server 'ferramentas_acme'. Contact proxy admin for access.
```

1. O gateway já filtra a lista: o time nem vê o envio de e-mail.
2. O agente usa a busca. Com o simulado, o "modelo" pede sempre a primeira ferramenta, com a pergunta inteira como consulta ([roteiro](../../compartilhado/simulado/README.md#ferramentas-tool-calling)).
3. Mesmo chamando pelo nome, o gateway recusa. No protocolo MCP, a recusa de uma ferramenta volta como resultado com erro (`isError`), com a mensagem do gateway.

## Conferir que o pedido não passou do gateway

```bash
docker compose logs ferramentas | grep executada
```

Aparece só `buscar_documentos`. O pedido de e-mail não chegou ao servidor de ferramentas.

O servidor fica numa rede interna do Compose, ligada só a ele e ao gateway. O agente e a página não chegam nele direto: para usar uma ferramenta, precisam passar pelo gateway.

Na Admin UI (<http://localhost:4000/ui/>), em **Logs**, as chamadas de ferramenta aparecem com o time `pesquisa`: a busca com sucesso e o envio de e-mail com falha.

## Experimentar outras permissões

Cada `up` ou `run` roda antes o `criar-times`, que devolve os modelos e as ferramentas do time ao que está no [`criar_times.py`](../../compartilhado/acme/criar_times.py). Orçamento e limites não são alterados.

Para testar uma permissão mudada na Admin UI, rode o agente sem as dependências:

```bash
docker compose run --rm --no-deps agente-pesquisa
```

O agente termina com código `0` só quando o gateway recusa o e-mail com a mensagem de permissão. Se o envio passar, sai com `3`; com outro erro na chamada (servidor fora do ar, ferramenta com outro nome), sai com `2`. O `1` é falha do próprio programa. O próximo `docker compose up -d --wait` restaura o bloqueio.

Mais detalhes sobre as peças em [compartilhado/acme](../../compartilhado/acme/README.md).

## Parar

```bash
docker compose down
```

O `docker compose down -v` apaga o banco, com os times e as chaves.
