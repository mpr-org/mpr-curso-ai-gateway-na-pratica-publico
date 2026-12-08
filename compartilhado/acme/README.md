# A aplicação e o agente da Acme

As peças das aulas [7.2](../../aulas/7.2-app-atendimento/) e [7.3](../../aulas/7.3-agente-pesquisa/): o assistente de suporte do time Atendimento, o agente do time Pesquisa e as ferramentas que ele usa. Tudo fictício, e tudo passa pelo gateway.

```text
navegador ──► app-atendimento ──(chave atendimento)──┐
                                                     ▼
agente-pesquisa ──(chave pesquisa)──► litellm  /v1  ──► simulado
                                               /mcp ──► ferramentas
```

| Peça | Arquivo | Bloco do Compose |
|---|---|---|
| Times e chaves | [criar_times.py](criar_times.py) | [times-acme.yaml](../compose/times-acme.yaml) |
| Página de suporte | [atendimento/app.py](atendimento/app.py) | [app-atendimento.yaml](../compose/app-atendimento.yaml) |
| Servidor de ferramentas | [ferramentas/servidor.py](ferramentas/servidor.py) e [documentos](ferramentas/documentos/) | [ferramentas-acme.yaml](../compose/ferramentas-acme.yaml) |
| Agente | [agente/agente.py](agente/agente.py) | [agente-pesquisa.yaml](../compose/agente-pesquisa.yaml) |

Os quatro blocos têm caminhos relativos: entram numa única entrada do `include`, com a lista em `path`, `env_file: ../../.env` e sem `project_directory`.

## Times e chaves

| Time | Modelo | Chave | Ferramentas | Quem lê a chave |
|---|---|---|---|---|
| `atendimento` | `atendimento-rapido` | `atendimento-assistente` | nenhuma | `app-atendimento` |
| `pesquisa` | `pesquisa-forte` | `pesquisa-agente` | `buscar_documentos` | `agente-pesquisa` |

O serviço `criar-times` roda a cada `up` e termina. A variável `TIMES` diz quais times criar: o bloco `times-acme.yaml` cria o `atendimento`, e o `agente-pesquisa.yaml` acrescenta o `pesquisa`.

- Cada chave é gravada num arquivo, num volume que só o consumidor monta. Ela não aparece em log, variável de ambiente nem imagem.
- Rodar de novo reaproveita a chave que ainda existe no gateway, mesmo bloqueada ou sem orçamento. Só uma chave apagada é trocada (na 1.108.21, o `/key/info` ainda responde 200 para ela, com `status: deleted`).
- O time volta aos modelos e às ferramentas declarados no script. O Atendimento fica com `no-mcp-servers`, o valor do gateway para "nenhum servidor MCP". Orçamento e limites definidos à parte continuam.

A master key só chega ao `criar-times` e ao gateway. A página e o agente não a recebem.

## Permissão de ferramenta no gateway

Medido na 1.108.21, parte aberta:

| Situação | O que o gateway faz |
|---|---|
| Nome de servidor com hífen em `mcp_servers` | não sobe: `Server name cannot contain '-'` |
| Servidor `ferramentas_acme` | publica as ferramentas como `ferramentas_acme-<nome>` |
| Chave sem permissão MCP (time `atendimento`, `no-mcp-servers`) | `403` já ao conectar no `/mcp` |
| Time com `mcp_tool_permissions` só com a busca | a lista traz só `ferramentas_acme-buscar_documentos` |
| Chamada forçada de `enviar_email` pelo `/mcp` | HTTP 200 com `isError: true` e `Tool 'enviar_email' is not allowed for your key/team on server 'ferramentas_acme'. Contact proxy admin for access.` |
| A mesma chamada pela rota REST `/mcp-rest/tools/call` | HTTP `403` com a mesma mensagem |
| Servidor de ferramentas | não recebe a chamada recusada |
| Registro | cada chamada fica nos logs do gateway como `call_mcp_tool`, com o time, em sucesso ou falha |
| Chave mestra | vê e usa as duas ferramentas |
| Chave bloqueada | `401` ao conectar no `/mcp`; o motivo (`Key is blocked`) fica só no log do gateway |

A permissão fica no `object_permission` do time (`/team/new` e `/team/update`):

```json
{
  "mcp_servers": ["ferramentas_acme"],
  "mcp_tool_permissions": { "ferramentas_acme": ["buscar_documentos"] }
}
```

Fontes: documentação do LiteLLM sobre [MCP](https://docs.litellm.ai/docs/mcp), [controle de permissões](https://docs.litellm.ai/docs/mcp_control) e [acesso por chave e time](https://docs.litellm.ai/docs/mcp_grant_access) (descreve a versão mais nova; os comportamentos da tabela foram conferidos na 1.108.21). No código da tag: [validação do nome](https://github.com/BerriAI/litellm/blob/v1.108.21/litellm/proxy/_experimental/mcp_server/utils.py) e [checagem da ferramenta](https://github.com/BerriAI/litellm/blob/v1.108.21/litellm/proxy/_experimental/mcp_server/mcp_server_manager.py).

## O que cada peça segue

| Peça | Padrão |
|---|---|
| Página | [tutorial de chat do Streamlit](https://docs.streamlit.io/develop/tutorials/chat-and-llm-apps/build-conversational-apps) com o SDK da OpenAI apontado para o gateway |
| Agente | [`create_agent`](https://docs.langchain.com/oss/python/langchain/agents) do LangChain e [langchain-mcp-adapters](https://docs.langchain.com/oss/python/langchain/mcp) |
| Servidor de ferramentas | [SDK oficial de MCP para Python](https://py.sdk.modelcontextprotocol.io/run/), em Streamable HTTP, aceitando só o nome do serviço, numa [rede interna](https://docs.docker.com/reference/compose-file/networks/) do Compose |
| Imagens | base `python:3.13.18-slim-trixie` por digest, [dependências com hash](https://pip.pypa.io/en/stable/topics/secure-installs/), usuário sem privilégio, sistema de arquivos somente leitura |

## Dependências

Cada serviço tem o seu ambiente: o `requirements.in` lista o que é direto, e o `requirements.txt` fixa tudo com hash.

| Serviço | Diretas |
|---|---|
| `app-atendimento` | `streamlit` 1.68.0, `openai` 3.62.0 |
| `agente-pesquisa` | `langchain` 1.5.2, `langchain-openai` 1.8.5, `langchain-mcp-adapters` 0.3.2 (traz `mcp` 1.30.0) |
| `ferramentas` | `mcp` 2.3.0 |

O agente e o servidor usam linhas diferentes do SDK de MCP porque o `langchain-mcp-adapters` 0.3.2 exige `mcp` 1.x. Cada um fala só com o gateway, pela rede, e as duas linhas se entendem.

As versões foram resolvidas com pacotes publicados até 02/12/2026. Para regenerar, na pasta do serviço:

```bash
uv pip compile requirements.in --generate-hashes --universal --python-version 3.13 -o requirements.txt
```

## Testar

```bash
compartilhado/acme/testar-acme.sh
```

Sobe as pastas 7.2 e 7.3 numa cópia temporária, com segredos descartáveis, e derruba tudo no fim. Precisa das portas 4000 e 8501 livres.

## Limites

- As pastas 7.2 e 7.3 usam só o provedor simulado, que não decide nada: pede sempre a primeira ferramenta.
- Não há Presidio, guardrail, painéis, orçamento nem limite de uso nestas pastas.
- A página não tem login. A porta 8501 só é acessível pela sua máquina.
- O servidor de ferramentas não tem autenticação própria. Ele fica numa rede interna do Compose (`ferramentas`), ligada só a ele e ao gateway: a página e o agente nem resolvem o nome `ferramentas`. Sem essa rede, qualquer contêiner do laboratório chamaria as ferramentas sem passar pelo gateway. Num ambiente real, exija também autenticação entre o gateway e o servidor.
- A ferramenta de e-mail é falsa: não há servidor de e-mail.
- A permissão vale para chaves do time. A chave mestra usa tudo: não a entregue a aplicações.
