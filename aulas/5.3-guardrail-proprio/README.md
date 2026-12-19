# Aula 5.3 · Guardrail próprio

> **Antes de começar:** no repositório do curso, rode `git pull` na `main` para ter a versão mais atualizada.

Estado no fim da aula: o gateway com o guardrail "Aurora", que bloqueia prompts **e respostas** que citam o projeto secreto. Mesmos três contêineres da [aula 2.2](../2.2-subir-o-gateway/) (`litellm`, `postgres`, `simulado`) e um modelo `atendimento` apontando para o simulado.

| Arquivo | O que faz |
|---|---|
| `config.yaml` | o modelo e o guardrail (`aurora.GuardrailAurora`, `pre_call` e `post_call`, `default_on: true`) |
| `override.yaml` | monta o `config.yaml` e o [`aurora.py`](../../compartilhado/guardrails/aurora.py) no gateway |
| `compose.yaml` | inclui os blocos compartilhados e o `override.yaml` |

Antes, preencha o `.env` (veja o [README principal](../../README.md#configuração)). Depois, nesta pasta:

```bash
docker compose up -d --wait
```

Teste, com a chave mestra do `.env`:

```bash
KEY="$(sed -n 's/^LITELLM_MASTER_KEY=//p' ../../.env)"
curl -s localhost:4000/v1/chat/completions -H "Authorization: Bearer $KEY" \
  -H 'Content-Type: application/json' \
  -d '{"model":"atendimento","messages":[{"role":"user","content":"Fale do projeto Aurora"}]}'
```

A resposta é um `400` com o motivo (`projeto confidencial`). Um prompt normal volta `200`.

O guardrail é uma regra de negócio, não um cofre: veja [o que ele cobre, o que escapa e o custo](../../compartilhado/guardrails/README.md). O stream na saída só chega ao cliente depois de verificado, então o primeiro pedaço demora tanto quanto a resposta inteira.
