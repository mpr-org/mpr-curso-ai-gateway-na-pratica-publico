# AI Gateway na Prática

Laboratório do curso "AI Gateway na prática: governança e roteamento de LLMs". Você sobe um gateway de LLMs na sua máquina para os dois times de uma empresa fictícia, a Acme, e controla quem usa qual modelo, quanto pode gastar e o que acontece quando um provedor falha.

> **Em construção.** As aulas entram aqui aos poucos.

Este curso e este repositório não são oficiais. Não há afiliação, patrocínio nem endosso da BerriAI, do projeto LiteLLM, da OpenAI, da Anthropic ou da DeepSeek. Os nomes e marcas citados pertencem aos seus donos.

> **Não está pronto para produção.** Este laboratório é para estudo. Leve para a sua empresa o conhecimento, não este código: ele não foi preparado para ambiente de produção.

## Versão usada

LiteLLM **1.108.21** (linha LTS), parte aberta, com a imagem fixada por digest. O curso não usa a versão mais nova de propósito: ele será atualizado quando a linha com o núcleo em Rust virar LTS.

## Requisitos

- Sistema: macOS, Ubuntu, Debian, RHEL, Fedora ou CentOS. Distribuições derivadas e WSL2 funcionam por melhor esforço. Windows nativo não é suportado: use o WSL2.
- Docker com **Compose 2.27.0 ou mais novo** (`docker compose version`). Versões antigas falham ou montam os arquivos errados.
- **Docker Engine 28.0.0 ou mais novo**, e fora da faixa de 28.2.0 a 28.3.2 ([motivo](compartilhado/observabilidade/README.md#antes-de-subir-versão-do-docker)). Sem isso, outras máquinas da sua rede podem alcançar as portas do laboratório.
- Git e `openssl`.
- Com SELinux no Docker (Fedora, RHEL): os arquivos montados pelo laboratório recebem o [rótulo `z`](https://docs.docker.com/engine/storage/bind-mounts/#configure-the-selinux-label), que muda o rótulo SELinux deles no seu disco.
- Máquina: 4 núcleos e 8 GB de RAM livres para o Docker, e 20 GB de disco.
- Opcional: conta de API na OpenAI, na Anthropic ou na DeepSeek. Pede cadastro e pagamento. Sem chave, use o provedor simulado.

Os scripts de ambiente foram validados num macOS real e em contêineres Linux. As pastas de aula também passaram em máquinas virtuais Ubuntu 24.04 e Fedora 45 (x86-64), no Fedora com o SELinux desligado e ligado no Docker. O WSL2 e o Linux em ARM ainda não foram testados.

## Baixar o laboratório

```bash
git clone https://github.com/mpr-org/mpr-curso-ai-gateway-na-pratica-publico.git
cd mpr-curso-ai-gateway-na-pratica-publico
```

Os comandos abaixo rodam a partir dessa pasta.

## Configuração

Na raiz do repositório:

```bash
compartilhado/ambiente/preparar.sh
compartilhado/ambiente/verificar-ambiente.sh
```

O primeiro cria o `.env` e gera os três valores obrigatórios que faltam e a senha do Grafana, sem cadastro. Valor já preenchido não é trocado. O segundo confere a máquina e o `.env`, sem alterar nada. Corrija cada linha `FALHA` e rode de novo. O passo a passo está na [aula 2.1](aulas/2.1-preparar-o-ambiente/README.md).

Se preferir fazer à mão, rode `cp .env.example .env` (só se o arquivo ainda não existir). Depois, gere os valores e cole no `.env`. Neste caminho, eles aparecem na tela:

```bash
echo "LITELLM_MASTER_KEY=sk-$(openssl rand -hex 32)"
echo "LITELLM_SALT_KEY=$(openssl rand -hex 32)"
echo "POSTGRES_PASSWORD=$(openssl rand -hex 24)"
echo "GRAFANA_ADMIN_PASSWORD=$(openssl rand -hex 24)"
```

A última linha só é usada pela observabilidade.

Para copiar a chave mestra sem mostrá-la na tela (no macOS):

```bash
sed -n 's/^LITELLM_MASTER_KEY=//p' .env | tr -d '\r\n' | pbcopy
```

No Linux, troque `pbcopy` por `xclip -selection clipboard` (no Wayland, `wl-copy`). No WSL2, por `clip.exe`. O `preparar.sh` mostra o comando certo para o seu sistema.

Variáveis do seu shell passam por cima do `.env`. Se um valor parecer ignorado, rode o `verificar-ambiente.sh`: ele aponta quais são.

O `.env` está no `.gitignore`. Nunca faça commit de chaves ou senhas e revogue as chaves que expuser.

## Subir uma aula

Use sempre a `main`. Cada pasta de [aulas/](aulas/README.md) tem o estado completo no fim da aula:

```bash
cd aulas/2.2-subir-o-gateway
docker compose up -d --wait
```

Para receber correções: `git pull`. Nas pastas que constroem imagens próprias (como a 7.2 e a 7.3), suba com `docker compose up -d --build --wait`.

Abra <http://localhost:4000/ui/> e entre com o usuário `admin` e, como senha, o valor de `LITELLM_MASTER_KEY`. Com o Docker Engine dos [requisitos](#requisitos), a porta só é acessível pela sua máquina ([motivo](compartilhado/observabilidade/README.md#antes-de-subir-versão-do-docker)).

| Comando (na pasta da aula) | O que faz |
|---|---|
| `docker compose ps` | mostra o estado dos serviços |
| `docker compose logs -f litellm` | acompanha os logs do gateway |
| `docker compose down` | para tudo e mantém o banco |
| `docker compose down -v` | para tudo e **apaga** o banco |

Todas as aulas usam o mesmo projeto do Compose, então o banco continua de uma aula para a outra. Para recomeçar de qualquer aula, rode `docker compose down -v` antes de subir.

Com alguma variável obrigatória vazia no `.env`, o `docker compose` falha, inclusive no `down -v`. Nesse caso, passe valores provisórios só neste comando. Lembre que ele **apaga** o banco:

```bash
POSTGRES_PASSWORD=x LITELLM_SALT_KEY=x LITELLM_MASTER_KEY=x docker compose down -v
```

O arquivo `.env` precisa existir, mesmo com os valores vazios.

O Postgres grava a senha na primeira subida. Se você trocar a `POSTGRES_PASSWORD` depois, apague o banco com `docker compose down -v`.

Métricas, painéis e alertas (a partir da aula 3.2) e traces no Jaeger (a partir da 6.3) ficam num perfil à parte do Compose: veja a [observabilidade](compartilhado/observabilidade/README.md).

## Custo estimado de API

Com o provedor simulado, local e sem chave, o curso inteiro custa **zero**: use só ele se não quiser nenhum teste pago. Com chaves reais, em números redondos, o curso inteiro custa **até US$ 2,50 na OpenAI, até US$ 2 na Anthropic e até US$ 3,50 na DeepSeek** (fora do horário de pico; no pico, até US$ 6). A estimativa detalhada, **por provedor usado**:

| Módulo | Usa provedor real? | OpenAI | Anthropic | DeepSeek (pico) |
|---|---|---|---|---|
| Abertura e 1 | não | US$ 0 | US$ 0 | US$ 0 |
| 2 · Primeiro gateway | sim | até US$ 0,32 | até US$ 0,18 | até US$ 0,77 |
| 3 · Roteamento e resiliência | pouco (falhas e carga no simulado) | até US$ 0,32 | até US$ 0,18 | até US$ 0,77 |
| 4 · Acesso, custo e governança | pouco (orçamento e limites no simulado) | até US$ 0,32 | até US$ 0,18 | até US$ 0,77 |
| 5 · Segurança e dados | não obrigatório | até US$ 0,32 | até US$ 0,18 | até US$ 0,77 |
| 6 · Observabilidade | não obrigatório | até US$ 0,32 | até US$ 0,18 | até US$ 0,77 |
| 7 · Projeto | sim (aplicação e agente) | até US$ 0,64 | até US$ 0,35 | até US$ 1,53 |

No curso inteiro, isso dá cerca de US$ 2,25 na OpenAI, US$ 1,25 na Anthropic e US$ 5,35 na DeepSeek em pico. Fora do pico, a DeepSeek custa a metade.

Como a estimativa foi feita: por módulo, até 100 requisições ao modelo barato e 10 ao modelo forte (o dobro no módulo 7), vezes o custo de uma requisição. No `gpt-6-luna` e nos dois modelos da DeepSeek, esse custo foi **medido em 03/12/2026**, pelo gateway, com uma requisição por modelo: o mesmo pedido (de 724 a 960 tokens de entrada, conforme o provedor) e uma resposta de cerca de 350 palavras. Com uma requisição só, e com o raciocínio variando de uma requisição para outra, leia os valores como ordem de grandeza. No `gpt-6.3-astra` e na Anthropic não houve medição: o valor vem do preço de tabela, com 1.000 tokens de entrada e 500 de saída. O total por módulo continua uma estimativa, porque as pastas das aulas 3.1 a 6.5 ainda não existem.

| Modelo | Tokens de entrada | Tokens de saída | Custo da requisição |
|---|---|---|---|
| `gpt-6-luna` | 724 | 694 (100 de raciocínio) | US$ 0,0004 |
| `gpt-6.3-astra` | não medido | não medido | US$ 0,0280, pelo preço de tabela |
| `deepseek-flash` | 907 | 2.072 (1.301 de raciocínio) | US$ 0,0014 fora do pico; US$ 0,0028 no pico |
| `deepseek-v4-pro` | 960 | 11.951 (11.322 de raciocínio) | US$ 0,0243 fora do pico; US$ 0,0486 no pico |
| `claude-haiku-5-5` | não medido | não medido | US$ 0,00035, pelo preço de tabela |
| `claude-opus-5-5` | não medido | não medido | US$ 0,0140, pelo preço de tabela |

O custo da requisição é o que o gateway calculou, com os tokens informados pelo provedor e a tabela de preços do LiteLLM. A fatura do provedor pode diferir. A medição da DeepSeek foi feita fora do pico e o gateway já aplicou a metade do preço; o valor no pico é o dobro, pela tabela.

**Atenção à DeepSeek:** os dois modelos raciocinam por padrão, e os tokens de raciocínio contam como saída. A requisição ao `deepseek-v4-pro` gerou 11.951 tokens de saída para uma resposta de 380 palavras, e o limite de 1.500 tokens pedido na requisição (`max_completion_tokens`) não segurou esse número. Por isso a coluna da DeepSeek é a mais alta, mesmo com o menor preço por token entre os modelos fortes.

Respostas longas, raciocínio do modelo ou loops de agente custam mais. Defina um limite de gasto na conta do provedor. Na OpenAI, o limite só avisa, a menos que você ligue **Enforce a hard limit** ([fonte](https://help.openai.com/en/articles/9186755)).

O que você paga de fato é a **recarga mínima** da conta: na Anthropic, US$ 5 ([fonte](https://platform.claude.com/docs/en/about-claude/pricing)); na OpenAI, US$ 5 ([fonte](https://help.openai.com/en/articles/8264644)); na DeepSeek, US$ 2 (US$ 2,12 com imposto, no painel em 19/12/2026).

Preços de tabela usados, em US$ por 1 milhão de tokens (entrada / saída), conferidos em 03/12/2026 e reabertos em 21/12/2026, sem mudança:

| Provedor | Barato | Forte | Fonte |
|---|---|---|---|
| OpenAI | `gpt-6-luna` 0,10 / 0,50 | `gpt-6.3-astra` 8,00 / 40,00 (entrada em cache 0,40; conferido em 18/12/2026) | [preços](https://developers.openai.com/api/docs/pricing) |
| Anthropic | `claude-haiku-5-5` 0,10 / 0,50 | `claude-opus-5-5` 4,00 / 20,00 | [preços](https://platform.claude.com/docs/en/about-claude/pricing) |
| DeepSeek (horário de pico) | `deepseek-flash` 0,30 / 1,20 | `deepseek-v4-pro` 1,32 / 3,96 | [preços](https://api-docs.deepseek.com/quick_start/pricing) |

Os modelos de cada aula serão confirmados no `config.yaml`. Na DeepSeek, o pico é das 22h à 1h de domingo a quinta e das 3h às 7h de segunda a sexta (Brasília); fora dele o preço é a metade. A DeepSeek publica o horário em UTC: das 1h às 4h e das 6h às 10h, de segunda a sexta, fora os feriados da China. Nos feriados chineses, o gateway mostra o dobro do que a DeepSeek cobra.

## Imagem do LiteLLM

O [compose do gateway](compartilhado/compose/litellm.yaml) usa a imagem oficial, fixada por digest.

### Verificar a assinatura

A imagem é assinada sem chave (cosign keyless) pelo workflow de release da BerriAI, que fica no repositório `BerriAI/project-releaser`. Instale o cosign pela [página do Sigstore](https://docs.sigstore.dev/cosign/system_config/installation/).

Primeiro, obtenha o digest da versão. Este comando não baixa a imagem:

```bash
docker buildx imagetools inspect ghcr.io/berriai/litellm:v1.108.21
```

Use a linha `Digest:` do começo da saída. Ela é o índice multiarquitetura e deve ser igual ao digest do compose (começa com `3feea151`). Depois, verifique a assinatura:

```bash
cosign verify \
  --certificate-identity https://github.com/BerriAI/project-releaser/.github/workflows/release.yml@refs/heads/main \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com \
  ghcr.io/berriai/litellm@sha256:3feea1510aece7a1a867268a802559a800d3eaad56bd658fd4f917c15cac70e1
```

Fontes: [release v1.108.21](https://github.com/BerriAI/litellm/releases/tag/v1.108.21) e [guia de segurança da imagem](https://docs.litellm.ai/docs/proxy/docker_image_security).

## Regras do laboratório

- **Dados fictícios:** os exemplos usam a empresa fictícia Acme. Não coloque dados reais de pessoas ou empresas.
- **Versões fixadas:** toda imagem é referenciada por digest. Nada de `latest`.
- **Somente a parte aberta do LiteLLM:** nada da pasta `enterprise`.

## Suporte

Dúvidas vão para o **Q&A do curso na Udemy**. As Issues deste repositório ficam desligadas.

## Licença

- **Código** (scripts, arquivos de configuração e de infraestrutura, inclusive trechos de código nos documentos): [MIT](LICENSE).
- **Material didático** (vídeos, textos explicativos, quadros, diagramas, checklists e PDFs): todos os direitos reservados, conforme [LICENSE-CONTENT.md](LICENSE-CONTENT.md). Os vídeos não podem ser divulgados, replicados ou utilizados fora da Udemy ou de outra plataforma de ensino em que o próprio autor tenha disponibilizado o curso.
