// Carga contra o gateway, rodando na imagem do k6.
// Uso: veja o README.md desta pasta. A saída é ASCII, sem cor, em até 80 colunas.
//
// Três modos:
//   taxa constante (padrão): TAXA pedidos por segundo, mesmo com o gateway lento;
//   rampa (TAXA_FINAL): a taxa vai de TAXA a TAXA_FINAL ao longo da DURACAO;
//   concorrência fixa (VUS): VUS pedidos simultâneos; um novo só após a resposta.
// Os dois primeiros são carga aberta; o último é carga fechada.
// https://grafana.com/docs/k6/latest/using-k6/scenarios/concepts/open-vs-closed/
import { check } from 'k6';
import http from 'k6/http';
import exec from 'k6/execution';
import { Counter, Trend } from 'k6/metrics';

const LARGURA = 80;
const BARRA = 38;
const MAXIMO_VUS = 1000;
const CODIGOS = [400, 401, 403, 404, 408, 413, 422, 429, 500, 502, 503, 504];

// --- Variáveis (-e) --------------------------------------------------------
// Um valor inválido não derruba o init: o setup() avisa em português e para.
const problemas = [];

function texto(nome, padrao) {
  const valor = (__ENV[nome] || '').trim();
  return valor === '' ? padrao : valor;
}

function inteiro(nome, padrao) {
  const valor = texto(nome, String(padrao));
  if (!/^[0-9]+$/.test(valor) || Number(valor) < 1) {
    problemas.push(`${nome} precisa ser um numero inteiro maior que zero`);
    return padrao;
  }
  return Number(valor);
}

// Aceita 500ms, 30s, 2m, 1m30s.
function segundos(nome, padrao) {
  const valor = texto(nome, padrao);
  const unidades = { ms: 0.001, s: 1, m: 60, h: 3600 };
  if (!/^([0-9]+(ms|s|m|h))+$/.test(valor)) {
    problemas.push(`${nome} precisa ser uma duracao como 30s ou 2m`);
    return { texto: padrao, valor: parseInt(padrao, 10) };
  }
  let total = 0;
  for (const [, numero, unidade] of valor.matchAll(/([0-9]+)(ms|s|m|h)/g)) {
    total += Number(numero) * unidades[unidade];
  }
  if (total < 1) {
    problemas.push(`${nome} precisa ser de pelo menos 1s`);
    return { texto: padrao, valor: parseInt(padrao, 10) };
  }
  return { texto: valor, valor: total };
}

const CHAVE = texto('CHAVE', '');
const MODELO = texto('MODELO', 'atendimento-rapido');
const TAXA = inteiro('TAXA', 2);
const RAMPA = texto('TAXA_FINAL', '') !== '';
const TAXA_FINAL = RAMPA ? inteiro('TAXA_FINAL', TAXA) : TAXA;
const FIXA = texto('VUS', '') !== '';
const SIMULTANEOS = FIXA ? inteiro('VUS', 1) : 0;
const DURACAO = segundos('DURACAO', '30s');
const TIMEOUT = segundos('TIMEOUT', '30s');
const MAX_TOKENS = inteiro('MAX_TOKENS', 20);
const STREAM = texto('STREAM', '0');
if (STREAM !== '0' && STREAM !== '1') problemas.push('STREAM precisa ser 0 ou 1');
const URL_BASE = texto('URL', 'http://litellm:4000').replace(/\/+$/, '');
if (CHAVE === '') {
  // Cada \n começa uma linha: o comando do export fica inteiro, sozinho na linha.
  problemas.push(
    'falta a variavel CHAVE.\n'
      + 'Antes da aula 4.1, ela e a master key do .env;\n'
      + 'a partir da 4.1, a chave virtual do time.\n'
      + 'Rode neste mesmo terminal o export do README da aula:\n'
      + 'export CHAVE=...\n'
      + 'e passe -e CHAVE no comando da carga'
  );
}
if (FIXA && (RAMPA || texto('TAXA', '') !== '')) {
  problemas.push('use VUS (concorrencia fixa) ou TAXA/TAXA_FINAL, nao os dois');
}
if (SIMULTANEOS > MAXIMO_VUS) problemas.push(`VUS vai ate ${MAXIMO_VUS}`);

// VUs são só quem espera a resposta. No pior caso, cada pedido leva TIMEOUT.
// Todos nascem antes da carga: criar VU durante uma queda atrasa e perde envios.
// https://grafana.com/docs/k6/latest/using-k6/scenarios/concepts/arrival-rate-vu-allocation/
const TAXA_MAIOR = Math.max(TAXA, TAXA_FINAL);
const VUS_RESERVA = Math.min(Math.ceil(TAXA_MAIOR * TIMEOUT.valor) + 1, MAXIMO_VUS);

// Espera as respostas pendentes, para nenhum erro ficar fora da conta.
const ESPERA = `${Math.ceil(TIMEOUT.valor) + 1}s`;

function cenario() {
  if (FIXA) {
    return {
      executor: 'constant-vus',
      vus: Math.min(SIMULTANEOS, MAXIMO_VUS),
      duration: DURACAO.texto,
      gracefulStop: ESPERA,
    };
  }
  const aberta = { timeUnit: '1s', preAllocatedVUs: VUS_RESERVA, gracefulStop: ESPERA };
  if (RAMPA) {
    return Object.assign(aberta, {
      executor: 'ramping-arrival-rate',
      startRate: TAXA,
      stages: [{ target: TAXA_FINAL, duration: DURACAO.texto }],
    });
  }
  return Object.assign(aberta, {
    executor: 'constant-arrival-rate',
    rate: TAXA,
    duration: DURACAO.texto,
  });
}

export const options = {
  scenarios: { carga: cenario() },
  // Separa uma rodada da outra no painel do k6 (variável testid).
  tags: { testid: texto('TESTID', MODELO) },
  summaryTrendStats: ['min', 'med', 'p(95)', 'p(99)', 'max'],
};

// --- Métricas (precisam nascer no init) ------------------------------------
const enviadas = new Counter('carga_enviadas');
const porCodigo = { 200: new Counter('carga_codigo_200') };
for (const codigo of CODIGOS) porCodigo[codigo] = new Counter(`carga_codigo_${codigo}`);
const semResposta = new Counter('carga_sem_resposta');
const outros = new Counter('carga_outros');
const latenciaSucesso = new Trend('carga_latencia_sucesso');
const latenciaTodas = new Trend('carga_latencia_todas');
const instanteEnvio = new Trend('carga_instante_envio');
const instanteErro = new Trend('carga_instante_erro');
const instanteFim = new Trend('carga_instante_fim');
const envioComErro = new Trend('carga_envio_com_erro');

function cabecalhos() {
  return { Authorization: `Bearer ${CHAVE}`, 'Content-Type': 'application/json' };
}

// Sem resposta (timeout ou conexão) vira status 0. O `throw: true` com o catch
// evita um aviso "Request Failed" do k6 para cada pedido que falha assim.
function pedir(metodo, url, corpo, parametros) {
  try {
    return http.request(metodo, url, corpo, Object.assign({ throw: true }, parametros));
  } catch (erro) {
    return { status: 0 };
  }
}

// --- Antes da carga: o gateway responde e a chave vale? ---------------------
// Quebra o motivo em linhas: o k6 imprime a mensagem como ela vem.
function parar(motivo) {
  const linhas = [];
  // Quebra em até 64 colunas; um \n no motivo força uma linha nova.
  for (const paragrafo of motivo.split('\n')) {
    linhas.push('');
    for (const palavra of paragrafo.split(' ')) {
      // Endereço comprido não tem onde quebrar: corta em pedaços.
      const atual = linhas[linhas.length - 1];
      if (atual !== '' && atual.length + palavra.length >= 64) linhas.push(palavra);
      else linhas[linhas.length - 1] = atual === '' ? palavra : `${atual} ${palavra}`;
    }
  }
  const pedacos = linhas.join('\n').match(/.{1,64}/g);
  exec.test.abort(pedacos.join('\n  ').replace(/[^\x20-\x7e\n]/g, '?'));
}

export function setup() {
  if (problemas.length > 0) parar(problemas.join('; '));
  const vivo = pedir('GET', `${URL_BASE}/health/liveliness`, null, { timeout: '10s' });
  if (vivo.status !== 200) {
    parar(`o gateway nao respondeu em ${URL_BASE} (status ${vivo.status})`);
  }
  const modelos = pedir('GET', `${URL_BASE}/v1/models`, null, {
    headers: cabecalhos(),
    timeout: '10s',
  });
  // 429 aqui quer dizer chave válida com o limite já estourado: a carga segue.
  if (modelos.status === 401 || modelos.status === 403) {
    parar(`o gateway recusou a chave ${mascara(CHAVE)} (status ${modelos.status})`);
  }
  if (modelos.status !== 200 && modelos.status !== 429) {
    parar(`o gateway falhou ao conferir a chave (status ${modelos.status}); veja o log dele`);
  }
}

// --- A carga ----------------------------------------------------------------
function agora() {
  return (Date.now() - exec.scenario.startTime) / 1000;
}

export default function () {
  const pedido = {
    model: MODELO,
    max_tokens: MAX_TOKENS,
    messages: [{ role: 'user', content: 'Pedido ficticio da Acme: qual o prazo de troca?' }],
  };
  // Em streaming o k6 espera a resposta inteira; o uso de tokens vem no último pedaço.
  if (STREAM === '1') Object.assign(pedido, { stream: true, stream_options: { include_usage: true } });
  const corpo = JSON.stringify(pedido);
  const inicio = Date.now();
  const envio = agora();
  instanteEnvio.add(envio);
  enviadas.add(1);
  const resposta = pedir('POST', `${URL_BASE}/v1/chat/completions`, corpo, {
    headers: cabecalhos(),
    timeout: TIMEOUT.texto,
    responseType: 'none',
  });
  const duracao = Date.now() - inicio;
  latenciaTodas.add(duracao);
  instanteFim.add(agora());
  // Alimenta os painéis "Checks" do k6. Falha não muda o código de saída.
  // https://grafana.com/docs/k6/latest/using-k6/checks/
  check(resposta, { 'status 200': (r) => r.status === 200 });
  if (resposta.status === 200) {
    porCodigo[200].add(1);
    latenciaSucesso.add(duracao);
    return;
  }
  instanteErro.add(agora());
  envioComErro.add(envio);
  if (resposta.status === 0) semResposta.add(1);
  else if (porCodigo[resposta.status]) porCodigo[resposta.status].add(1);
  else outros.add(1);
}

// --- O resumo ---------------------------------------------------------------
function mascara(chave) {
  if (chave.length < 12) return '(chave curta)';
  return `${chave.slice(0, 3)}...`; // só o prefixo: o resumo aparece em vídeo
}

function numero(valor, casas) {
  const [inteira, decimal] = valor.toFixed(casas).split('.');
  const milhares = inteira.replace(/\B(?=([0-9]{3})+(?![0-9]))/g, '.');
  return decimal === undefined ? milhares : `${milhares},${decimal}`;
}

function direita(valor, largura) {
  return String(valor).padStart(largura);
}

// Corta o que passar de 80 colunas e tira o que não for ASCII (nome de modelo).
function ajustar(linha) {
  const ascii = linha.replace(/[^\x20-\x7e]/g, '?').trimEnd();
  return ascii.length <= LARGURA ? ascii : `${ascii.slice(0, LARGURA - 3)}...`;
}

export function handleSummary(data) {
  const valores = (nome) => (data.metrics[nome] ? data.metrics[nome].values : null);
  const conta = (nome) => (valores(nome) ? valores(nome).count : 0);

  const total = conta('carga_enviadas');
  const naoEnviadas = conta('dropped_iterations');
  if (total === 0) {
    return { stdout: 'Nenhum pedido enviado. Veja o motivo acima.\n' };
  }

  let modo = `${TAXA} req/s por ${DURACAO.texto}`;
  if (RAMPA) modo = `${TAXA} a ${TAXA_FINAL} req/s em ${DURACAO.texto}`;
  if (FIXA) modo = `${SIMULTANEOS} simultaneos por ${DURACAO.texto}`;
  const fluxo = STREAM === '1' ? ', streaming' : '';
  const pedido = `${modo}${fluxo}, chave ${mascara(CHAVE)}`;
  const titulo = `carga: ${MODELO}, ${pedido}`;
  const linhas = [''].concat(titulo.length <= LARGURA ? [titulo] : [`carga: ${MODELO}`, `  ${pedido}`]);

  // Contada do primeiro envio. Vale também no Ctrl-C.
  const envio = valores('carga_instante_envio');
  const ultimaResposta = valores('carga_instante_fim');
  const concluidas = ['carga_codigo_200', 'carga_outros', 'carga_sem_resposta']
    .concat(CODIGOS.map((codigo) => `carga_codigo_${codigo}`))
    .reduce((soma, nome) => soma + conta(nome), 0);
  let janela;
  let ritmo;
  if (FIXA) {
    // Quem dita o ritmo é a resposta: conta as concluídas até a última delas.
    janela = ultimaResposta ? ultimaResposta.max - envio.min : 0;
    ritmo = janela > 0 ? `${numero(concluidas / janela, 1)} respostas/s` : '';
  } else if (RAMPA) {
    // Entre o primeiro e o último envio há um intervalo a menos que envios.
    janela = envio.max - envio.min;
    ritmo = janela > 0 ? `media de ${numero((total - 1) / janela, 1)} req/s` : '';
  } else {
    janela = envio.max - envio.min + 1 / TAXA;
    ritmo = `${numero(total / janela, 1)} req/s; pedido ${TAXA}`;
  }
  const resultado =
    ritmo === ''
      ? `Resultado: ${numero(total, 0)} enviadas, curto demais para medir o ritmo`
      : `Resultado: ${numero(total, 0)} enviadas em ${numero(janela, 1)} s (${ritmo})`;
  // Na concorrência fixa não há envio perdido: o k6 só envia quando há VU livre.
  if (FIXA) {
    linhas.push(resultado);
  } else {
    const faltaram = `${numero(naoEnviadas, 0)} nao enviadas`;
    const junto = `${resultado}, ${faltaram}`;
    linhas.push(...(junto.length <= LARGURA ? [junto] : [resultado, `  ${faltaram}`]));
  }

  const grupos = [['sucesso', conta('carga_codigo_200'), '']];
  for (const codigo of CODIGOS) {
    grupos.push([String(codigo), conta(`carga_codigo_${codigo}`), '']);
  }
  grupos.push(['outros', conta('carga_outros'), '']);
  grupos.push(['sem resposta', conta('carga_sem_resposta'), `timeout ${TIMEOUT.texto}/conexao`]);
  const comDesfecho = grupos.reduce((soma, grupo) => soma + grupo[1], 0);
  grupos.push(['interrompidas', total - comDesfecho, 'sem esperar a resposta']);

  for (const [nome, quantos, nota] of grupos) {
    if (quantos <= 0 && nome !== 'sucesso') continue;
    const fracao = quantos / total;
    const largura = nota === '' ? BARRA : 10;
    const barra = '#'.repeat(quantos > 0 ? Math.max(1, Math.round(fracao * largura)) : 0);
    linhas.push(
      `  ${nome.padEnd(13)} ${direita(numero(quantos, 0), 7)} ` +
        `${direita(`${numero(fracao * 100, 1)}%`, 6)}  ${barra}` +
        (nota === '' ? '' : ` (${nota})`),
    );
  }

  linhas.push(`${'Latencia (ms)'.padEnd(18)}${['p50', 'p95', 'p99', 'max'].map((t) => direita(t, 8)).join('')}`);
  for (const [nome, metrica] of [['sucessos', 'carga_latencia_sucesso'], ['todas', 'carga_latencia_todas']]) {
    const v = valores(metrica);
    const colunas = ['med', 'p(95)', 'p(99)', 'max'].map((t) => direita(v ? numero(v[t], 0) : '-', 8));
    linhas.push(`  ${nome.padEnd(16)}${colunas.join('')}`);
  }

  const erro = valores('carga_instante_erro');
  if (erro) {
    linhas.push(
      `Erros vistos entre ${numero(erro.min, 1)} s e ${numero(erro.max, 1)} s ` +
        `(janela de ${numero(erro.max - erro.min, 1)} s)`,
    );
  } else {
    linhas.push('Nenhum erro visto pelo cliente.');
  }
  // Na rampa, a taxa pedida quando saiu o primeiro pedido que deu erro.
  const falhou = valores('carga_envio_com_erro');
  if (RAMPA && falhou) {
    const parte = Math.min(Math.max(falhou.min / DURACAO.valor, 0), 1);
    const taxa = TAXA + (TAXA_FINAL - TAXA) * parte;
    linhas.push(`Primeiro pedido com erro saiu aos ${numero(falhou.min, 1)} s, perto de ${numero(taxa, 0)} req/s`);
  }

  return { stdout: `${linhas.map(ajustar).join('\n')}\n` };
}
