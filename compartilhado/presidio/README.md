# Presidio com reconhecedor de CPF

Mascara dados pessoais antes de a chamada sair do gateway. O LiteLLM chama o analisador do Presidio, que acha os dados; o anonimizador troca cada um por um marcador (`<PERSON>`, `<EMAIL_ADDRESS>`, `<BR_CPF>`). Entra no laboratório na aula 5.2.

Este não é um projeto oficial do LiteLLM nem do Presidio.

## O que tem aqui

| Arquivo | Para quê |
|---|---|
| [cpf.py](cpf.py) | Regra do CPF: dígitos verificadores (módulo 11), validação e geração. Sem dependências. |
| [reconhecedor_cpf.py](reconhecedor_cpf.py) | `BrCpfRecognizer`, entidade `BR_CPF`, idioma `pt`. Subclasse de `PatternRecognizer` com `validate_result`. |
| [app_br.py](app_br.py) | Importa o reconhecedor e entrega o app oficial do analisador. Nenhum arquivo do Presidio é alterado. |
| [nlp.yaml](nlp.yaml), [reconhecedores.yaml](reconhecedores.yaml), [analisador.yaml](analisador.yaml) | Motor de NLP em português, reconhecedores ligados e idiomas do motor (os três precisam concordar em `pt`). |
| [Dockerfile.analyzer](Dockerfile.analyzer) | Analisador oficial por digest + modelo spaCy `pt_core_news_md` + os arquivos acima. |
| [gerar_cpf.py](gerar_cpf.py) | CPFs fictícios válidos, só na tela. |
| [testar_cpf.py](testar_cpf.py) | Testes da regra do CPF (só biblioteca padrão). |
| [testar-presidio.sh](testar-presidio.sh) | Teste de ponta a ponta com Docker. |
| [../compose/presidio.yaml](../compose/presidio.yaml) | Bloco compartilhado: analisador + anonimizador. |

## Por que um reconhecedor próprio

- O Presidio 2.2 não traz entidade do Brasil ([lista de entidades](https://presidio.dataprivacystack.org/supported_entities/)).
- O arquivo de reconhecedores do LiteLLM (`presidio_ad_hoc_recognizers`) só aceita regex, sem validar o dígito verificador. Com regex puro, qualquer sequência de 11 dígitos viraria CPF.
- A validação por dígito verificador é o desenho do próprio Presidio (`CREDIT_CARD`, `PL_PESEL`): regex acha o candidato, `validate_result` confirma ou descarta. Ver [adicionar reconhecedores](https://presidio.dataprivacystack.org/analyzer/adding_recognizers/).

## Formatos reconhecidos

| Texto | Resultado |
|---|---|
| CPF com pontuação (`NNN.NNN.NNN-NN`) e dígitos corretos | mascarado |
| CPF só com 11 dígitos e dígitos corretos | mascarado |
| Dígito verificador errado | **não** mascarado (descartado pela validação) |
| Todos os dígitos iguais | **não** mascarado |

## Formatos que escapam (material da aula 5.2)

O teste comprova cada um. Nenhum é bug: é o limite de um reconhecedor por padrão.

| Escapa | Exemplo (gerado na hora) | Por quê |
|---|---|---|
| Separado por espaços | `123 456 789 09` | a regex só aceita ponto/traço ou nada |
| Pontuação mista | `123.456.789 09` | idem |
| Por extenso | "um dois três quatro…" | padrão de texto, sem dígitos |
| Quebrado em duas mensagens | metade em cada mensagem | cada chamada é analisada separada |
| Fora do alcance do NLP | nome sem contexto, apelido | o NER erra; o Presidio reconhece padrões, não contexto |

O contrário também acontece (falso positivo): o modelo em português marca a sigla "CPF" como `<PERSON>` em frases como "meu CPF é …". O texto chega ao provedor como "meu `<PERSON>` é `<BR_CPF>`". O dado continua protegido, mas o significado se perde.

A defesa é em camadas: o que o Presidio não pega, a política de logs (aula 6.5) e o guardrail próprio (aula 5.3) tratam.

## Como usar

```bash
sh compartilhado/presidio/testar-presidio.sh   # sobe tudo descartável e confere
python3 compartilhado/presidio/testar_cpf.py   # só a regra do CPF
python3 compartilhado/presidio/gerar_cpf.py 3  # 3 CPFs fictícios válidos
```

No `config.yaml` do gateway (LiteLLM 1.108.21):

```yaml
guardrails:
  - guardrail_name: presidio-pii
    litellm_params:
      guardrail: presidio
      mode: pre_call
      default_on: true
      presidio_language: pt
      pii_entities_config:
        PERSON: MASK
        EMAIL_ADDRESS: MASK
        BR_CPF: MASK
```

E no `environment` do serviço `litellm`:

```yaml
PRESIDIO_ANALYZER_API_BASE: http://presidio-analyzer:3000
PRESIDIO_ANONYMIZER_API_BASE: http://presidio-anonymizer:3000
```

Pontos conferidos no código da 1.108.21 ([presidio.py](https://github.com/BerriAI/litellm/blob/v1.108.21/litellm/proxy/guardrails/guardrail_hooks/presidio.py)):

- O LiteLLM manda ao analisador `entities` = as chaves de `pii_entities_config`. **Uma entidade que não está lá não é detectada**, inclusive `BR_CPF`.
- O idioma vem de `presidio_language` (padrão `en`). Sem `pt`, o analisador em português não é usado.
- Os marcadores têm o formato `<ENTIDADE>`.

## Dados fictícios e a guarda de PII

- Nunca grave CPF gerado em arquivo, commit ou PR. Os números gerados são válidos na conta.
- Em texto de aula e de documentação, use `123.456.789-09` (válido, fictício e na lista da guarda) ou `111.111.111-11` (inválido pela regra).
- Use e-mails `@example.com`.

## Versões e custo

- Analisador e anonimizador: Presidio **2.2.362** (a tag mais nova publicada no MCR; o pacote no PyPI já está na 2.2.366), fixados por digest do índice multi-arquitetura.
- Modelo spaCy: `pt_core_news_md` 3.8.0 (o spaCy da imagem é o 3.8).
- Tamanho da imagem e uso de RAM: veja a seção "Medidas" abaixo.

## Medidas

Medidas em 2026-12-01, Docker Desktop no macOS (amd64 na imagem de teste), analisador em repouso:

| Item | Valor |
|---|---|
| Imagem oficial do analisador (base) | cerca de 0,96 GB |
| Imagem do curso (base + modelo `pt_core_news_md` + CPF) | cerca de 1,02 GB |
| RAM do analisador em repouso | cerca de 330 MiB |
| Anonimizador, LiteLLM, Postgres, simulado | não medidos nesta data |

Nova medição em 02/12/2026 (lab L7), em repouso: analisador com 542 MiB e anonimizador com 94 MiB. A causa da diferença para os cerca de 330 MiB não foi determinada.

Para dimensionar a aula 5.2, conte com cerca de 0,6 GiB a mais de RAM em repouso (pela medição de 02/12) e cerca de 1 GB de disco para a imagem do analisador. A RAM da pilha sem o Presidio está em [Desempenho](../observabilidade/README.md#desempenho). A pilha com o Presidio junto e o Presidio sob carga não foram medidos.
