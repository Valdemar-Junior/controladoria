<script setup lang="ts">
useHead({
  title: 'Relatórios · Controladoria Lojão',
  // folha A4 em pé (o fechamento mensal usa paisagem; por isso a regra vai aqui e sai junto com a página)
  style: [{ key: 'impressao', innerHTML: '@media print { @page { size: A4 portrait; margin: 0 } html, body { -webkit-print-color-adjust: exact; print-color-adjust: exact; background: #fff } }' }],
})

// Relatório semanal e mensal de pagamentos, no modelo do "Resumo dos Pagamentos" do financeiro.
// Regras: semana de segunda a domingo pelo vencimento; mês = semanas inteiras cuja quinta-feira
// cai no mês (dez/2026 = 30/11 a 03/01/2027). Previsto = pendente na foto de sábado 23h.

type Situacao = 'pago' | 'pago_antes' | 'a_pagar' | 'cancelado' | 'adiado' | 'imprevisto' | 'veio_adiado' | 'sem_foto'
interface Linha {
  semana: string
  data_ref: string
  situacao: Situacao
  projecao: boolean
  foto_semana: string | null
  titulo_id: number
  numero_titulo: string | null
  filial_id: number | null
  historico_erp: string
  grupo: string | null
  categoria: string | null
  fornecedor_nome: string | null
  venc_foto: string | null
  venc_atual: string | null
  valor_foto: number | null
  valor_atual: number
  valor_pago: number
  valor_pendente: number
  data_pagamento: string | null
}

const supabase = useSupabaseClient()

// ---------- datas ----------
const pad = (n: number) => String(n).padStart(2, '0')
const iso = (d: Date) => `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`
function parse(s: string) { const [a, m, d] = s.split('-').map(Number); return new Date(a!, m! - 1, d!) }
function addDias(s: string, n: number) { const d = parse(s); d.setDate(d.getDate() + n); return iso(d) }
function segundaDe(s: string) { const d = parse(s); d.setDate(d.getDate() - ((d.getDay() + 6) % 7)); return iso(d) }
const dm = (s: string) => parse(s).toLocaleDateString('pt-BR', { day: '2-digit', month: '2-digit' })
const dma = (s: string) => parse(s).toLocaleDateString('pt-BR')
function nomeMes(mes: string) {
  const t = parse(`${mes}-01`).toLocaleDateString('pt-BR', { month: 'long', year: 'numeric' })
  return t.charAt(0).toUpperCase() + t.slice(1)
}
// mês de relatório: semanas inteiras (seg→dom) cuja quinta-feira cai no mês
function limitesDoMes(mes: string) {
  const primeiro = parse(`${mes}-01`)
  const primeiraQuinta = new Date(primeiro); primeiraQuinta.setDate(1 + ((4 - primeiro.getDay() + 7) % 7))
  const ultimo = new Date(primeiro.getFullYear(), primeiro.getMonth() + 1, 0)
  const ultimaQuinta = new Date(ultimo); ultimaQuinta.setDate(ultimo.getDate() - ((ultimo.getDay() - 4 + 7) % 7))
  return { de: addDias(iso(primeiraQuinta), -3), ate: addDias(iso(ultimaQuinta), 3) }
}
const mesDaSemana = (segunda: string) => addDias(segunda, 3).slice(0, 7)

const brl = new Intl.NumberFormat('pt-BR', { style: 'currency', currency: 'BRL' })
const moeda = (v: number) => brl.format(v)
const pct = (v: number) => `${v >= 0 ? '' : '−'}${Math.abs(v * 100).toLocaleString('pt-BR', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}%`
const soma = <T,>(l: T[], f: (x: T) => number) => l.reduce((s, x) => s + f(x), 0)

// ---------- período ----------
const hoje = iso(new Date())
const tipo = ref<'semanal' | 'mensal'>('semanal')
const semana = ref(addDias(segundaDe(hoje), -7)) // padrão: última semana fechada
const mes = ref(mesDaSemana(segundaDe(hoje)))

const periodo = computed(() => tipo.value === 'semanal'
  ? { de: semana.value, ate: addDias(semana.value, 6) }
  : limitesDoMes(mes.value))
const titulo = computed(() => tipo.value === 'semanal'
  ? `Semana de ${dm(periodo.value.de)} a ${dma(periodo.value.ate)}`
  : `${nomeMes(mes.value)} · ${dm(periodo.value.de)} a ${dma(periodo.value.ate)}`)

function andar(passo: number) {
  if (tipo.value === 'semanal') semana.value = addDias(semana.value, 7 * passo)
  else { const d = parse(`${mes.value}-01`); d.setMonth(d.getMonth() + passo); mes.value = iso(d).slice(0, 7) }
}

// ---------- carregar ----------
const linhas = ref<Linha[]>([])
const carregando = ref(true)
const erro = ref('')
const fotos = ref<{ semana_inicio: string, tirada_em: string }[]>([])

async function carregar() {
  carregando.value = true
  erro.value = ''
  const todas: Linha[] = []
  for (let de = 0; ; de += 1000) {
    const { data, error } = await supabase
      .rpc('previsao_titulos', { p_de: periodo.value.de, p_ate: periodo.value.ate })
      .range(de, de + 999)
    if (error) { erro.value = `Não foi possível carregar: ${error.message}`; break }
    todas.push(...(data as Linha[]).map(l => ({
      ...l,
      valor_foto: l.valor_foto === null ? null : Number(l.valor_foto),
      valor_atual: Number(l.valor_atual ?? 0),
      valor_pago: Number(l.valor_pago ?? 0),
      valor_pendente: Number(l.valor_pendente ?? 0),
    })))
    if (data.length < 1000) break
  }
  linhas.value = todas
  const { data: f } = await supabase.from('fotos').select('semana_inicio, tirada_em')
  fotos.value = f ?? []
  carregando.value = false
}
watch(periodo, carregar, { immediate: true })

// ---------- análise (mesma lógica da tela de Previsão) ----------
const PREVISTO: Situacao[] = ['pago', 'a_pagar', 'cancelado', 'adiado']
const NA_SEMANA: Situacao[] = ['pago', 'a_pagar', 'imprevisto', 'veio_adiado', 'sem_foto']
const NAO_PREVISTO: Situacao[] = ['imprevisto', 'veio_adiado', 'sem_foto']
const MUDANCAS: Situacao[] = ['adiado', 'cancelado', 'veio_adiado', 'pago_antes']

interface Grupo { nome: string, qtd: number, previsto: number, pago: number, diferenca: number, tipos: Set<string> }
function agrupar(ls: Linha[], valor: (l: Linha) => { previsto: number, pago: number }, nome: (l: Linha) => string) {
  const m = new Map<string, Grupo>()
  for (const l of ls) {
    const k = nome(l)
    const g = m.get(k) ?? { nome: k, qtd: 0, previsto: 0, pago: 0, diferenca: 0, tipos: new Set<string>() }
    const v = valor(l)
    g.tipos.add(l.categoria ?? l.historico_erp)
    g.qtd++; g.previsto += v.previsto; g.pago += v.pago; g.diferenca += v.pago - v.previsto
    m.set(k, g)
  }
  return [...m.values()]
}
// os 3 maiores (pelo tamanho do valor) + "Demais" somado
function top3(gs: Grupo[], chave: (g: Grupo) => number) {
  const ord = [...gs].sort((a, b) => Math.abs(chave(b)) - Math.abs(chave(a)))
  const resto = ord.slice(3)
  if (!resto.length) return ord
  return [...ord.slice(0, 3), {
    // tipos de despesa (categoria) dos demais, sem repetir, na mesma linha
    nome: `Demais (${resto.reduce((s, g) => s + g.qtd, 0)} títulos): ${[...new Set(resto.flatMap(g => [...g.tipos]))].sort((a, b) => a.localeCompare(b, 'pt-BR')).join(', ')}`,
    qtd: resto.reduce((s, g) => s + g.qtd, 0),
    previsto: soma(resto, g => g.previsto),
    pago: soma(resto, g => g.pago),
    diferenca: soma(resto, g => g.diferenca),
    tipos: new Set<string>(),
  }]
}
const tipoDespesa = (l: Linha) => l.historico_erp
const fornecedorTipo = (l: Linha) => `${l.fornecedor_nome ?? '—'} | ${l.historico_erp}`

function analisar(ls: Linha[]) {
  const previstos = ls.filter(l => PREVISTO.includes(l.situacao))
  const naSemana = ls.filter(l => NA_SEMANA.includes(l.situacao))
  const naoPrev = ls.filter(l => NAO_PREVISTO.includes(l.situacao) && l.valor_pago > 0)
  // previsto e não quitado: em aberto (o que falta do valor da foto), adiado e cancelado
  const semQuit = previstos
    .map(l => ({ l, valor: l.situacao === 'a_pagar' ? (l.valor_foto ?? 0) - l.valor_pago : (l.situacao === 'pago' ? 0 : l.valor_foto ?? 0) }))
    .filter(x => x.valor > 0.005)
  // pagos com valor diferente do previsto
  const dif = (l: Linha) => l.valor_pago - (l.valor_foto ?? 0)
  const pagosDif = ls.filter(l => l.situacao === 'pago' && Math.abs(dif(l)) >= 0.01)
  const faixa = (acima: boolean) => {
    const ts = pagosDif.filter(l => ((Math.abs(dif(l)) / (l.valor_foto || 1)) > 0.1) === acima)
    const valor = (l: Linha) => ({ previsto: l.valor_foto ?? 0, pago: l.valor_pago })
    const mais = ts.filter(l => dif(l) > 0)
    const menos = ts.filter(l => dif(l) < 0)
    return {
      qtd: ts.length,
      previsto: soma(ts, l => l.valor_foto ?? 0),
      pago: soma(ts, l => l.valor_pago),
      saldo: soma(ts, dif),
      mais: { qtd: mais.length, total: soma(mais, dif), linhas: top3(agrupar(mais, valor, tipoDespesa), g => g.diferenca) },
      menos: { qtd: menos.length, total: soma(menos, dif), linhas: top3(agrupar(menos, valor, tipoDespesa), g => g.diferenca) },
    }
  }
  const r = {
    previsto: soma(previstos, l => l.valor_foto ?? 0),
    qtdPrevisto: previstos.length,
    pago: soma(naSemana, l => l.valor_pago),
    naoPrevistos: soma(naoPrev, l => l.valor_pago),
    qtdNaoPrevistos: naoPrev.length,
    principaisNaoPrevistos: top3(agrupar(naoPrev, l => ({ previsto: 0, pago: l.valor_pago }), fornecedorTipo), g => g.pago),
    semQuitacao: soma(semQuit, x => x.valor),
    listaSemQuitacao: semQuit.filter(x => x.l.situacao === 'a_pagar').sort((a, b) => b.valor - a.valor),
    reducoes: soma(pagosDif, dif),
    acima: faixa(true),
    ate: faixa(false),
    mudancas: ls.filter(l => MUDANCAS.includes(l.situacao)).sort((a, b) => a.data_ref.localeCompare(b.data_ref)),
    pagoAntes: soma(ls.filter(l => l.situacao === 'pago_antes'), l => l.valor_pago),
  }
  const diferenca = r.pago - r.previsto
  // a ponte tem que fechar: não previstos − sem quitação ± valores diferentes = diferença
  const ponte = r.naoPrevistos - r.semQuitacao + r.reducoes
  return { ...r, diferenca, variacao: r.previsto ? diferenca / r.previsto : 0, fecha: Math.abs(ponte - diferenca) < 0.05 }
}

const rel = computed(() => analisar(linhas.value))

// mensal: uma linha por semana
const semanas = computed(() => {
  const m = new Map<string, Linha[]>()
  for (const l of linhas.value) m.set(l.semana, [...(m.get(l.semana) ?? []), l])
  const lista: string[] = []
  for (let s = periodo.value.de; s <= periodo.value.ate; s = addDias(s, 7)) lista.push(s)
  return lista.map((s) => {
    const a = analisar(m.get(s) ?? [])
    const fotoPropria = fotos.value.some(f => f.semana_inicio === s)
    const fim = addDias(s, 6)
    return { semana: s, fim, a, fotoPropria, emAndamento: fim >= hoje }
  })
})
const semanaPendente = computed(() => semanas.value.some(s => s.emAndamento || !s.fotoPropria))

const fotoDaSemana = computed(() => fotos.value.find(f => f.semana_inicio === semana.value))
const semanaEmAndamento = computed(() => tipo.value === 'semanal' && addDias(semana.value, 6) >= hoje)

const SITUACAO: Record<string, string> = {
  adiado: 'Adiado',
  cancelado: 'Cancelado',
  veio_adiado: 'Veio adiado',
  pago_antes: 'Pago antes da foto',
}
function rotuloMudanca(l: Linha) {
  if (l.situacao === 'adiado' && l.venc_atual && l.venc_foto && l.venc_atual < l.venc_foto) return 'Antecipado'
  if (l.situacao === 'adiado' && l.venc_atual === l.venc_foto) return 'Não pago'
  return SITUACAO[l.situacao] ?? l.situacao
}
function detalheMudanca(l: Linha) {
  if (l.situacao === 'adiado' && l.venc_atual === l.venc_foto) return `venceu ${dm(l.venc_foto!)}, foi para a semana seguinte`
  if (l.situacao === 'adiado') return `${dm(l.venc_foto!)} → ${l.venc_atual ? dm(l.venc_atual) : '—'}`
  if (l.situacao === 'veio_adiado') return `agora vence ${dm(l.venc_atual!)}`
  if (l.situacao === 'pago_antes') return l.data_pagamento ? `pago em ${dm(l.data_pagamento)}` : 'pago antes'
  return `vencia ${dm(l.venc_foto ?? l.data_ref)}`
}
const valorMudanca = (l: Linha) => (l.situacao === 'veio_adiado' ? l.valor_atual : l.situacao === 'pago_antes' ? l.valor_pago : l.valor_foto ?? 0)

const faixas = computed(() => [
  { titulo: 'Variações superiores a 10%', f: rel.value.acima },
  { titulo: 'Variações de até 10%', f: rel.value.ate },
])

function imprimir() { window.print() }
</script>

<template>
  <div class="relatorio mx-auto max-w-[210mm]">
    <!-- controles (não saem no PDF) -->
    <div class="mb-5 flex flex-wrap items-center gap-2 text-sm print:hidden">
      <h1 class="mr-4 text-2xl font-semibold">Relatórios</h1>
      <div class="flex rounded-lg border border-neutro-linha bg-superficie p-0.5">
        <button
          v-for="t in (['semanal', 'mensal'] as const)"
          :key="t"
          class="rounded-md px-3 py-1.5 font-medium"
          :class="tipo === t ? 'bg-lojao-claro text-lojao-escuro' : 'text-neutro-texto hover:text-tinta'"
          @click="tipo = t"
        >
          {{ t === 'semanal' ? 'Semanal' : 'Mensal' }}
        </button>
        <NuxtLink to="/previsao-semana" class="rounded-md px-3 py-1.5 font-medium text-neutro-texto hover:text-tinta">Previsão da semana</NuxtLink>
        <NuxtLink to="/fechamento" class="rounded-md px-3 py-1.5 font-medium text-neutro-texto hover:text-tinta">Fechamento mensal</NuxtLink>
      </div>
      <div class="flex items-center rounded-lg border border-neutro-linha bg-superficie">
        <button class="px-3 py-2 text-neutro-texto hover:text-tinta" aria-label="Anterior" @click="andar(-1)">‹</button>
        <span class="min-w-56 text-center font-semibold">{{ titulo }}</span>
        <button class="px-3 py-2 text-neutro-texto hover:text-tinta" aria-label="Próximo" @click="andar(1)">›</button>
      </div>
      <button class="ml-auto rounded-lg bg-lojao px-4 py-2 font-semibold text-white hover:bg-lojao-escuro" @click="imprimir">
        Baixar PDF
      </button>
    </div>

    <p v-if="erro" class="mb-4 rounded-lg bg-lojao-claro px-4 py-3 text-sm text-lojao-escuro print:hidden">{{ erro }}</p>
    <div v-if="carregando" class="rounded-xl border border-neutro-linha bg-superficie px-4 py-16 text-center text-neutro-texto print:hidden">Carregando…</div>

    <template v-else-if="!erro">
      <p v-if="semanaEmAndamento || (tipo === 'mensal' && semanaPendente)" class="mb-4 rounded-lg border border-amber-200 bg-amber-50 px-4 py-2 text-sm text-amber-900 print:hidden">
        Atenção: há semana ainda em andamento ou sem foto própria neste período; os números ainda vão mudar.
      </p>

      <!-- ===================== SEMANAL ===================== -->
      <template v-if="tipo === 'semanal'">
        <!-- página 1 -->
        <section class="pagina">
          <header class="cabecalho">
            <h2>RESUMO DOS PAGAMENTOS</h2>
            <p>{{ titulo }} | Lojão dos Móveis</p>
          </header>

          <h3 class="secao">RESULTADO DA SEMANA</h3>
          <div class="grid grid-cols-2 gap-3">
            <div class="cartao"><span>TOTAL PREVISTO</span><strong>{{ moeda(rel.previsto) }}</strong></div>
            <div class="cartao"><span>TOTAL PAGO</span><strong>{{ moeda(rel.pago) }}</strong></div>
          </div>
          <div class="mt-3 grid grid-cols-4 gap-3">
            <div class="cartao"><span>{{ rel.diferenca >= 0 ? 'ACIMA DA PREVISÃO' : 'ABAIXO DA PREVISÃO' }}</span><strong class="text-lojao">{{ moeda(Math.abs(rel.diferenca)) }}</strong></div>
            <div class="cartao"><span>NÃO PREVISTOS</span><strong class="text-lojao">{{ moeda(rel.naoPrevistos) }}</strong></div>
            <div class="cartao"><span>PREVISTOS SEM QUITAÇÃO</span><strong class="text-lojao">{{ moeda(rel.semQuitacao) }}</strong></div>
            <div class="cartao"><span>{{ rel.reducoes <= 0 ? 'REDUÇÕES LÍQUIDAS' : 'ACRÉSCIMOS LÍQUIDOS' }}</span><strong class="text-lojao">{{ moeda(Math.abs(rel.reducoes)) }}</strong></div>
          </div>

          <!-- ponte -->
          <div class="ponte">
            <div><strong>{{ moeda(rel.naoPrevistos) }}</strong><span>Não previstos</span></div>
            <b>−</b>
            <div><strong>{{ moeda(rel.semQuitacao) }}</strong><span>Previstos sem quitação</span></div>
            <b>{{ rel.reducoes <= 0 ? '−' : '+' }}</b>
            <div><strong>{{ moeda(Math.abs(rel.reducoes)) }}</strong><span>{{ rel.reducoes <= 0 ? 'Reduções líquidas' : 'Acréscimos líquidos' }} nos valores pagos</span></div>
            <b>=</b>
            <div><strong class="text-lojao">{{ rel.diferenca >= 0 ? '+' : '−' }} {{ moeda(Math.abs(rel.diferenca)) }}</strong><span>Diferença final</span></div>
          </div>

          <h3 class="secao">PREVISTOS SEM QUITAÇÃO</h3>
          <div class="cartao mb-3"><span>{{ rel.listaSemQuitacao.length }} TÍTULOS EM ABERTO</span><strong>{{ moeda(soma(rel.listaSemQuitacao, x => x.valor)) }}</strong></div>
          <table v-if="rel.listaSemQuitacao.length" class="tabela">
            <thead><tr><th>Fornecedor / descrição</th><th>Vencimento</th><th class="num">Valor</th></tr></thead>
            <tbody>
              <tr v-for="x in rel.listaSemQuitacao" :key="x.l.titulo_id">
                <td>{{ x.l.fornecedor_nome ?? '—' }} <span class="mudo">| {{ x.l.historico_erp }}</span></td>
                <td>{{ dm(x.l.data_ref) }}</td>
                <td class="num">{{ moeda(x.valor) }}</td>
              </tr>
            </tbody>
          </table>
          <p v-else class="mudo text-sm">Nenhum título previsto ficou em aberto.</p>
          <p v-if="rel.semQuitacao - soma(rel.listaSemQuitacao, x => x.valor) > 0.005" class="mudo mt-2 text-xs">
            + {{ moeda(rel.semQuitacao - soma(rel.listaSemQuitacao, x => x.valor)) }} de adiados e cancelados (detalhe na última página).
          </p>

          <h3 class="secao">PRINCIPAIS NÃO PREVISTOS</h3>
          <div class="cartao mb-3"><span>{{ rel.qtdNaoPrevistos }} LANÇAMENTOS</span><strong>{{ moeda(rel.naoPrevistos) }}</strong></div>
          <table v-if="rel.principaisNaoPrevistos.length" class="tabela">
            <thead><tr><th>Fornecedor / descrição</th><th class="num">Valor</th></tr></thead>
            <tbody>
              <tr v-for="g in rel.principaisNaoPrevistos" :key="g.nome"><td>{{ g.nome }}</td><td class="num">{{ moeda(g.pago) }}</td></tr>
            </tbody>
          </table>

          <p class="rodape-nota">
            Base: vencimentos de {{ dm(periodo.de) }} a {{ dma(periodo.ate) }} (segunda a domingo). Previsto = valor pendente na foto
            <template v-if="fotoDaSemana">de {{ new Date(fotoDaSemana.tirada_em).toLocaleString('pt-BR', { dateStyle: 'short', timeStyle: 'short' }) }}</template>
            <template v-else>(semana sem foto própria)</template>.
            <template v-if="rel.pagoAntes"> {{ moeda(rel.pagoAntes) }} já pagos antes da foto ficam fora do previsto e do pago.</template>
            <template v-if="!rel.fecha"> Atenção: a conta não fechou; confira na tela de Previsão.</template>
          </p>
          <footer class="rodape"><span>CONTROLADORIA | Resumo semanal</span><span>1/4</span></footer>
        </section>

        <!-- páginas 2 e 3: faixas de variação -->
        <section v-for="(fx, i) in faixas" :key="fx.titulo" class="pagina">
          <header class="cabecalho">
            <h2>RESUMO DOS PAGAMENTOS</h2>
            <p>{{ titulo }} | Lojão dos Móveis</p>
          </header>
          <h3 class="secao">VALORES DIFERENTES DA PREVISÃO</h3>
          <p class="mudo -mt-2 mb-4">{{ fx.titulo }}</p>
          <div class="cartao"><span>SALDO LÍQUIDO DA FAIXA | {{ fx.f.qtd }} TÍTULOS</span>
            <strong class="text-lojao">{{ moeda(Math.abs(fx.f.saldo)) }} {{ fx.f.saldo > 0 ? 'a mais' : fx.f.saldo < 0 ? 'a menos' : '' }}</strong>
          </div>
          <div class="mt-3 grid grid-cols-2 gap-3">
            <div class="cartao"><span>TOTAL PREVISTO</span><strong>{{ moeda(fx.f.previsto) }}</strong></div>
            <div class="cartao"><span>TOTAL PAGO</span><strong>{{ moeda(fx.f.pago) }}</strong></div>
          </div>

          <template v-for="lado in ([{ rot: 'PAGOS A MAIS', d: fx.f.mais }, { rot: 'PAGOS A MENOS', d: fx.f.menos }])" :key="lado.rot">
            <h3 class="secao">{{ lado.rot }}</h3>
            <table v-if="lado.d.linhas.length" class="tabela">
              <thead><tr><th>Tipo de despesa</th><th class="num">Previsto</th><th class="num">Pago</th></tr></thead>
              <tbody>
                <tr v-for="g in lado.d.linhas" :key="g.nome">
                  <td>{{ g.nome }} <span v-if="!g.nome.startsWith('Demais') && g.qtd > 1" class="mudo">({{ g.qtd }} títulos)</span></td>
                  <td class="num">{{ moeda(g.previsto) }}</td>
                  <td class="num">{{ moeda(g.pago) }}</td>
                </tr>
              </tbody>
            </table>
            <p v-else class="mudo text-sm">Nenhum título identificado nesta faixa.</p>
            <p class="total-faixa">Total {{ lado.rot.toLowerCase() }} | {{ lado.d.qtd }} títulos | {{ moeda(Math.abs(lado.d.total)) }}</p>
          </template>
          <footer class="rodape"><span>CONTROLADORIA | Resumo semanal</span><span>{{ i + 2 }}/4</span></footer>
        </section>

        <!-- página 4: adiados, cancelados e antecipados -->
        <section class="pagina">
          <header class="cabecalho">
            <h2>RESUMO DOS PAGAMENTOS</h2>
            <p>{{ titulo }} | Lojão dos Móveis</p>
          </header>
          <h3 class="secao">ADIADOS, CANCELADOS E ANTECIPADOS</h3>
          <table v-if="rel.mudancas.length" class="tabela">
            <thead><tr><th>Situação</th><th>Fornecedor / descrição</th><th>Detalhe</th><th class="num">Valor</th></tr></thead>
            <tbody>
              <tr v-for="l in rel.mudancas" :key="`${l.titulo_id}-${l.situacao}`">
                <td class="whitespace-nowrap font-medium">{{ rotuloMudanca(l) }}</td>
                <td>{{ l.fornecedor_nome ?? '—' }} <span class="mudo">| {{ l.historico_erp }}</span></td>
                <td class="whitespace-nowrap">{{ detalheMudanca(l) }}</td>
                <td class="num">{{ moeda(valorMudanca(l)) }}</td>
              </tr>
            </tbody>
          </table>
          <p v-else class="mudo text-sm">Nenhum título adiado, cancelado ou antecipado nesta semana.</p>
          <footer class="rodape"><span>CONTROLADORIA | Resumo semanal</span><span>4/4</span></footer>
        </section>
      </template>

      <!-- ===================== MENSAL ===================== -->
      <template v-else>
        <section class="pagina">
          <header class="cabecalho">
            <h2>RESUMO MENSAL DOS PAGAMENTOS</h2>
            <p>{{ titulo }} | Lojão dos Móveis</p>
          </header>

          <h3 class="secao">RESULTADO DO MÊS</h3>
          <div class="grid grid-cols-3 gap-3">
            <div class="cartao"><span>PREVISTO</span><strong>{{ moeda(rel.previsto) }}</strong></div>
            <div class="cartao"><span>REALIZADO</span><strong>{{ moeda(rel.pago) }}</strong></div>
            <div class="cartao"><span>{{ rel.diferenca >= 0 ? 'ACIMA DA PREVISÃO' : 'ABAIXO DA PREVISÃO' }}</span><strong class="text-lojao">{{ rel.diferenca >= 0 ? '+' : '−' }} {{ moeda(Math.abs(rel.diferenca)) }}</strong></div>
          </div>
          <div class="ponte">
            <div><strong>{{ moeda(rel.naoPrevistos) }}</strong><span>Não previstos</span></div>
            <b>−</b>
            <div><strong>{{ moeda(rel.semQuitacao) }}</strong><span>Previstos sem quitação</span></div>
            <b>{{ rel.reducoes <= 0 ? '−' : '+' }}</b>
            <div><strong>{{ moeda(Math.abs(rel.reducoes)) }}</strong><span>{{ rel.reducoes <= 0 ? 'Reduções líquidas' : 'Acréscimos líquidos' }}</span></div>
            <b>=</b>
            <div><strong class="text-lojao">{{ rel.diferenca >= 0 ? '+' : '−' }} {{ moeda(Math.abs(rel.diferenca)) }}</strong><span>Diferença final</span></div>
          </div>

          <h3 class="secao">PREVISTO × PAGO POR SEMANA</h3>
          <table class="tabela">
            <thead><tr><th>Semana</th><th class="num">Previsto</th><th class="num">Pago</th><th class="num">Diferença</th><th class="num">Variação</th></tr></thead>
            <tbody>
              <tr v-for="s in semanas" :key="s.semana">
                <td class="whitespace-nowrap">
                  {{ dm(s.semana) }} a {{ dm(s.fim) }}
                  <span v-if="!s.fotoPropria" class="mudo"> (sem foto)</span>
                  <span v-else-if="s.emAndamento" class="mudo"> (em andamento)</span>
                </td>
                <td class="num">{{ moeda(s.a.previsto) }}</td>
                <td class="num">{{ moeda(s.a.pago) }}</td>
                <td class="num">{{ s.a.diferenca >= 0 ? '+' : '−' }}{{ moeda(Math.abs(s.a.diferenca)) }}</td>
                <td class="num">{{ s.a.previsto ? pct(s.a.variacao) : '—' }}</td>
              </tr>
            </tbody>
            <tfoot>
              <tr>
                <td>Total</td>
                <td class="num">{{ moeda(rel.previsto) }}</td>
                <td class="num">{{ moeda(rel.pago) }}</td>
                <td class="num">{{ rel.diferenca >= 0 ? '+' : '−' }}{{ moeda(Math.abs(rel.diferenca)) }}</td>
                <td class="num">{{ rel.previsto ? pct(rel.variacao) : '—' }}</td>
              </tr>
            </tfoot>
          </table>

          <h3 class="secao">PRINCIPAIS NÃO PREVISTOS DO MÊS</h3>
          <table class="tabela">
            <thead><tr><th>Fornecedor / descrição ({{ rel.qtdNaoPrevistos }} lançamentos)</th><th class="num">Valor</th></tr></thead>
            <tbody>
              <tr v-for="g in rel.principaisNaoPrevistos" :key="g.nome"><td>{{ g.nome }}</td><td class="num">{{ moeda(g.pago) }}</td></tr>
            </tbody>
          </table>

          <p class="rodape-nota">
            Mês de relatório = semanas inteiras de segunda a domingo cuja quinta-feira cai no mês ({{ dm(periodo.de) }} a {{ dma(periodo.ate) }}).
            Por isso o total não coincide com o mês do calendário da tela Despesas.
          </p>
          <footer class="rodape"><span>CONTROLADORIA | Resumo mensal</span><span>1/2</span></footer>
        </section>

        <section class="pagina">
          <header class="cabecalho">
            <h2>RESUMO MENSAL DOS PAGAMENTOS</h2>
            <p>{{ titulo }} | Lojão dos Móveis</p>
          </header>
          <template v-for="fx in faixas" :key="fx.titulo">
            <h3 class="secao">{{ fx.titulo.toUpperCase() }} | SALDO {{ moeda(Math.abs(fx.f.saldo)) }} {{ fx.f.saldo > 0 ? 'A MAIS' : fx.f.saldo < 0 ? 'A MENOS' : '' }}</h3>
            <table class="tabela">
              <thead><tr><th>Tipo de despesa</th><th class="num">Previsto</th><th class="num">Pago</th></tr></thead>
              <tbody>
                <tr v-if="!fx.f.qtd"><td colspan="3" class="mudo">Nenhum título nesta faixa.</td></tr>
                <tr v-for="g in fx.f.mais.linhas" :key="`m${g.nome}`"><td>▲ {{ g.nome }}</td><td class="num">{{ moeda(g.previsto) }}</td><td class="num">{{ moeda(g.pago) }}</td></tr>
                <tr v-for="g in fx.f.menos.linhas" :key="`n${g.nome}`"><td>▼ {{ g.nome }}</td><td class="num">{{ moeda(g.previsto) }}</td><td class="num">{{ moeda(g.pago) }}</td></tr>
              </tbody>
            </table>
            <p class="total-faixa">
              Pagos a mais: {{ fx.f.mais.qtd }} títulos | {{ moeda(fx.f.mais.total) }} · Pagos a menos: {{ fx.f.menos.qtd }} títulos | {{ moeda(Math.abs(fx.f.menos.total)) }}
            </p>
          </template>

          <h3 class="secao">ADIADOS, CANCELADOS E ANTECIPADOS NO MÊS</h3>
          <p class="text-sm">
            {{ rel.mudancas.length }} títulos:
            {{ rel.mudancas.filter(l => l.situacao === 'adiado').length }} adiados/antecipados,
            {{ rel.mudancas.filter(l => l.situacao === 'cancelado').length }} cancelados,
            {{ rel.mudancas.filter(l => l.situacao === 'veio_adiado').length }} vieram de outra semana,
            {{ rel.mudancas.filter(l => l.situacao === 'pago_antes').length }} pagos antes da foto.
            O detalhe título a título está no relatório de cada semana.
          </p>
          <footer class="rodape"><span>CONTROLADORIA | Resumo mensal</span><span>2/2</span></footer>
        </section>
      </template>
    </template>
  </div>
</template>

<style scoped>
.pagina {
  @apply relative mb-6 flex min-h-[297mm] flex-col rounded-xl bg-superficie px-[16mm] pb-[22mm] pt-[14mm] shadow-sm ring-1 ring-neutro-linha;
}
.cabecalho { @apply mb-6 border-b-2 border-lojao pb-4; }
.cabecalho h2 { @apply text-3xl font-bold tracking-tight text-tinta; }
.cabecalho p { @apply mt-1 text-sm text-neutro-texto; }
.secao { @apply mb-3 mt-6 text-sm font-bold uppercase tracking-wide text-lojao; }
.cartao { @apply flex flex-col rounded-xl bg-slate-100 px-4 py-3; }
.cartao span { @apply text-[10px] font-semibold uppercase tracking-wide text-neutro-texto; }
.cartao strong { @apply mt-1 text-xl font-bold tabular-nums; }
.ponte { @apply mt-5 flex items-start justify-between gap-2 rounded-xl border border-neutro-linha px-4 py-4 text-center; }
.ponte div { @apply flex flex-col; }
.ponte div strong { @apply text-base font-bold tabular-nums; }
.ponte div span { @apply mt-1 text-[11px] leading-tight text-neutro-texto; }
.ponte b { @apply pt-0.5 text-lg text-neutro-texto; }
.tabela { @apply w-full overflow-hidden rounded-lg text-sm; }
.tabela thead th { @apply bg-grafite px-3 py-2 text-left text-[11px] font-semibold uppercase tracking-wide text-white; }
.tabela tbody td { @apply px-3 py-2 align-top; }
.tabela tbody tr:nth-child(odd) td { @apply bg-slate-50; }
.tabela tfoot td { @apply border-t-2 border-grafite/30 bg-slate-100 px-3 py-2 font-bold; }
.tabela .num { @apply whitespace-nowrap text-right tabular-nums; }
.mudo { @apply text-neutro-texto; }
.total-faixa { @apply mt-2 px-3 text-sm font-semibold text-lojao; }
.rodape-nota { @apply mt-6 text-xs leading-relaxed text-neutro-texto; }
.rodape { @apply absolute inset-x-[16mm] bottom-[10mm] flex justify-between border-t border-neutro-linha pt-2 text-[10px] text-neutro-texto; }

@media print {
  .pagina { @apply m-0 min-h-0 rounded-none shadow-none ring-0; height: 297mm; break-after: page; }
  .pagina:last-child { break-after: auto; }
  .relatorio { max-width: none; }
}
</style>

