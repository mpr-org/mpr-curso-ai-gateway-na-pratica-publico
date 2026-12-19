# Aula 7.2 · Aplicação do time Atendimento

> **Antes de começar:** no repositório do curso, rode `git pull` na `main` para ter a versão mais atualizada.

Estado no fim da aula: o gateway, o banco, o provedor simulado, o time `atendimento` com a sua chave virtual e o assistente de suporte em <http://localhost:8501>.

```text
navegador ──► app-atendimento ──(chave do time)──► litellm ──► simulado
```

A página conhece só o gateway. Ela chama o modelo `atendimento-rapido` com a chave virtual do time e não tem chave de provedor.

| Arquivo | O que faz |
|---|---|
| `config.yaml` | os modelos `atendimento-rapido` e `pesquisa-forte`, no simulado |
| `override.yaml` | monta o `config.yaml` no gateway |
| `compose.yaml` | inclui os blocos compartilhados e o `override.yaml` |
| [`compartilhado/acme/criar_times.py`](../../compartilhado/acme/criar_times.py) | cria o time e a chave, e grava a chave num volume que só a página monta |
| [`compartilhado/acme/atendimento/app.py`](../../compartilhado/acme/atendimento/app.py) | a página |

## Subir

Antes, preencha o `.env` (veja o [README principal](../../README.md#configuração)). Depois, nesta pasta:

```bash
docker compose up -d --build --wait
```

A primeira subida constrói a imagem da página e baixa os pacotes Python, com versão e hash fixados. O `--build` reconstrói a imagem depois de um `git pull`.

## Usar

1. Abra <http://localhost:8501> e faça uma pergunta. Com o simulado, a resposta é sempre o mesmo texto.
2. Abra a Admin UI em <http://localhost:4000/ui/> e vá em **Logs**. A requisição aparece com o time `atendimento`, a chave `atendimento-assistente`, o modelo, os tokens e o custo. O preço do simulado é inventado, definido no `config.yaml`.

O gateway não guarda o texto da conversa nos logs por padrão. O que aparece é quem chamou, o quê e quanto.

## O time não usa o que não é dele

A chave do Atendimento só vale para `atendimento-rapido`. Teste de dentro do contêiner da página:

```bash
docker compose exec app-atendimento python -c '
import openai, os
chave = open(os.environ["ARQUIVO_CHAVE"]).read()
cliente = openai.OpenAI(base_url=os.environ["URL_GATEWAY"], api_key=chave)
cliente.chat.completions.create(model="pesquisa-forte", messages=[{"role": "user", "content": "oi"}])
'
```

O gateway responde `403`: `The requested model 'pesquisa-forte' is not available for this API key, or the model name is invalid.`

Para conferir que não há chave de provedor na página, rode o comando abaixo. Ele não deve mostrar nada:

```bash
docker compose exec app-atendimento env | grep API_KEY
```

Mais detalhes sobre as peças em [compartilhado/acme](../../compartilhado/acme/README.md).

## Parar

```bash
docker compose down
```

O time e a chave ficam no banco. O `docker compose down -v` apaga tudo.
