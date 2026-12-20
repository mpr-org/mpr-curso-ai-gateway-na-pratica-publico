# Aula 2.5 · Provedor simulado

> **Antes de começar:** no repositório do curso, rode `git pull` na `main` para ter a versão mais atualizada.

O provedor simulado responde no formato da OpenAI, sem chave e sem custo. Nesta aula você muda a
latência e a taxa de erro dele pelo `.env` e vê o efeito no gateway, sem rebuild. A resposta é
sempre a mesma: o simulado **não mede qualidade de resposta**. Ele serve para testar o caminho da
requisição, não o modelo.

| Arquivo | O que faz |
|---|---|
| `compose.yaml` | o laboratório da aula 2.3, sem mudança |

O que cada variável do simulado faz está no [README do simulado](../../compartilhado/simulado/README.md#comportamento).

## Subir

Antes, faça a [aula 2.1](../2.1-preparar-o-ambiente/README.md): é ela que cria o `.env`. A partir
da raiz do repositório:

```bash
cd aulas/2.5-provedor-simulado
docker compose up -d --wait
```

Se o `cd` disser que a pasta não existe (`no such file or directory`), o terminal ainda está na
pasta da aula anterior: volte para a raiz com `cd ../..` e repita.

## Medir uma requisição

Leia a master key do `.env` para uma variável do terminal, sem mostrá-la na tela:

```bash
LITELLM_MASTER_KEY="$(sed -n 's/^LITELLM_MASTER_KEY=//p' ../../.env | tr -d '\r\n')"
```

Crie a função `requisicao`. Ela faz a requisição da aula 2.4 e mostra só o status HTTP e o tempo
total:

```bash
requisicao() {
  curl -s -o /dev/null -w '%{http_code} %{time_total}s\n' \
    http://localhost:4000/v1/chat/completions \
    -H "Authorization: Bearer $LITELLM_MASTER_KEY" \
    -H "Content-Type: application/json" \
    -d '{"model": "atendimento-rapido",
      "messages": [{"role": "user", "content": "Qual o prazo do pedido 123?"}]}'
}
requisicao
```

Com o simulado no padrão (200 ms de latência, sem erro), a saída é parecida com `200 0.25s`.
A primeira requisição depois de subir o laboratório pode levar cerca de 1 s, porque o gateway ainda
está aquecendo; rode `requisicao` de novo e o tempo cai.

## Mudar a latência e a taxa de erro

Grave as duas variáveis no fim do `.env`, sem abrir o arquivo (ele guarda a master key, a salt key
e a senha do banco). A quebra de linha no começo protege a última linha do arquivo, caso ela não
termine em quebra:

```bash
printf '\nSIMULADO_LATENCIA_MS=1000\nSIMULADO_TAXA_500=0.8\n' >> ../../.env
```

Agora o simulado espera 1 s antes de responder, e 80% das respostas dele são erro 500. Aplique:

```bash
docker compose up -d
docker compose logs simulado | head -1
```

O Compose recria só o contêiner do simulado, sem rebuild; o gateway segue no ar. A linha do log
mostra os valores em uso: `latência=1000ms erro500=0.8`.

## Seis requisições

```bash
for i in 1 2 3 4 5 6; do requisicao; done
```

Umas passam em cerca de 1 s. Outras passam em 2 a 6 s, e outras voltam com `500` depois de 7 a 8 s.
A taxa é alta por um motivo: quando o simulado devolve 500, o gateway tenta de novo sozinho, até 3
vezes no total, com uma espera entre as tentativas. O `200` lento passou na segunda ou na terceira
tentativa; o `500` é o caso em que as três falharam. Com 80% de erro no simulado, cerca de metade
das requisições chega ao cliente como `500` (0,8 × 0,8 × 0,8 ≈ 0,51). As tentativas automáticas são
assunto da aula 3.3.

O sorteio é feito a cada requisição: se as seis passarem (ou falharem), rode o loop de novo.

## Ver na Admin UI

Abra <http://localhost:4000/ui/>, entre como na [aula 2.2](../2.2-subir-o-gateway/README.md#entrar-na-admin-ui)
e vá em **Logs**. A coluna **Duration (s)** mostra as requisições mais lentas, e a coluna **Status**
marca as falhas como **Failure**. O filtro de status mostra só elas.

Cada linha é o resultado final da requisição. A falha que o gateway resolveu numa nova tentativa não
aparece como falha: aparece como uma requisição de sucesso, mais lenta.

## Voltar ao padrão

Tire as duas linhas do `.env` e apague a cópia de segurança que o `sed` cria (ela também guarda
os segredos):

```bash
sed -i.bak -e '/^SIMULADO_LATENCIA_MS=/d' -e '/^SIMULADO_TAXA_500=/d' ../../.env
rm ../../.env.bak
docker compose up -d
```

O comando funciona igual no macOS e no Linux.

## Parar

Para tudo e mantém o banco:

```bash
docker compose down
```

Para tudo e apaga o banco:

```bash
docker compose down -v
```

## Erros comuns

**`dependency failed to start: container ...-simulado-1 exited (1)`** no `docker compose up -d`:
um valor do `.env` é inválido. O log diz qual, por exemplo
`SIMULADO_TAXA_500 fora do intervalo: 80` (a taxa vai de 0 a 1: use `0.8`, não `80`):

```bash
docker compose logs simulado | tail -1
```

Corrija a linha com o `sed` de [Voltar ao padrão](#voltar-ao-padrão) e grave de novo.

**A latência não mudou:** o `.env` mudou, mas o contêiner não foi recriado. Rode `docker compose up -d`.
O `docker compose restart` não lê o `.env` de novo.

**A mesma variável aparece duas vezes no `.env`:** vale a última linha.

Comportamento conferido no LiteLLM 1.108.21.

Referências: [docker compose up](https://docs.docker.com/reference/cli/docker/compose/up/) (recria
o contêiner cuja configuração mudou), [docker compose restart](https://docs.docker.com/reference/cli/docker/compose/restart/)
e [tentativas no roteador do LiteLLM](https://docs.litellm.ai/docs/routing). O número de tentativas
(3 no total) foi medido na 1.108.21; a documentação atual não o fixa para essa versão.
