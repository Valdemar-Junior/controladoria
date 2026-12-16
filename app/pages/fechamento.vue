<script setup lang="ts">
// Fechamento mensal de pagamentos: só a VISÃO REAL (o que está no sistema), sem visões gerenciais.
// Mês = semanas inteiras de segunda a domingo cuja quinta-feira cai no mês (dez/2026 = 30/11 a 03/01/2027).
// Previsto = pendente na foto de sábado 23h. Para cada título da semana:
//   fora da previsão  = pago e não estava na foto
//   variações líquidas = pago − previsto, nos títulos previstos e pagos
//   sem quitação       = previsto e não pago (em aberto, adiado ou cancelado)
//   diferença (pago − previsto) = fora da previsão + variações líquidas − sem quitação

useHead({
  title: 'Fechamento mensal · Controladoria Lojão',
  style: [{ key: 'impressao', innerHTML: '@media print { @page { size: A4 landscape; margin: 0 } html, body { -webkit-print-color-adjust: exact; print-color-adjust: exact; background: #fff } }' }],
})

type Situacao = 'pago' | 'pago_antes' | 'a_pagar' | 'cancelado' | 'adiado' | 'imprevisto' | 'veio_adiado' | 'sem_foto'
interface Linha {
  semana: string
  data_ref: string
  situacao: Situacao
  foto_semana: string | null
  titulo_id: number
  historico_erp: string
  grupo: string | null
  categoria: string | null
  subcategoria: string | null
  fornecedor_nome: string | null
  valor_foto: number | null
  valor_pago: number
  valor_pendente: number
}

const supabase = useSupabaseClient()

// ---------- datas e números ----------
const pad = (n: number) => String(n).padStart(2, '0')
const iso = (d: Date) => `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`
function parse(s: string) { const [a, m, d] = s.split('-').map(Number); return new Date(a!, m! - 1, d!) }
function addDias(s: string, n: number) { const d = parse(s); d.setDate(d.getDate() + n); return iso(d) }
function segundaDe(s: string) { const d = parse(s); d.setDate(d.getDate() - ((d.getDay() + 6) % 7)); return iso(d) }
const dm = (s: string) => parse(s).toLocaleDateString('pt-BR', { day: '2-digit', month: '2-digit' })
const dma = (s: string) => parse(s).toLocaleDateString('pt-BR')
const nomeMes = (mes: string) => parse(`${mes}-01`).toLocaleDateString('pt-BR', { month: 'long' })
const anoMes = (mes: string) => mes.slice(0, 4)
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
const sinal = (v: number) => (Math.abs(v) < 0.005 ? moeda(0) : `${v > 0 ? '+' : '−'}${moeda(Math.abs(v))}`)
const pct = (v: number | null) => (v === null ? '—' : `${v > 0 ? '+' : v < 0 ? '−' : ''}${Math.abs(v * 100).toLocaleString('pt-BR', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}%`)
const cor = (v: number) => (v > 0.005 ? 'mais' : v < -0.005 ? 'menos' : 'zero')
const soma = <T,>(l: T[], f: (x: T) => number) => l.reduce((s, x) => s + f(x), 0)

// ---------- período ----------
const hoje = iso(new Date())
const mesAtual = mesDaSemana(segundaDe(hoje))
const mes = ref((() => { const d = parse(`${mesAtual}-01`); d.setMonth(d.getMonth() - 1); return iso(d).slice(0, 7) })()) // último mês fechado
const periodo = computed(() => limitesDoMes(mes.value))
const tituloMes = computed(() => `${nomeMes(mes.value)} de ${anoMes(mes.value)}`)
function andar(passo: number) { const d = parse(`${mes.value}-01`); d.setMonth(d.getMonth() + passo); mes.value = iso(d).slice(0, 7) }

// ---------- carregar ----------
const linhas = ref<Linha[]>([])
const fotos = ref<string[]>([])
const carregando = ref(true)
const erro = ref('')
async function carregar() {
  carregando.value = true
  erro.value = ''
  const todas: Linha[] = []
  for (let de = 0; ; de += 1000) {
    const { data, error } = await supabase.rpc('previsao_titulos', { p_de: periodo.value.de, p_ate: periodo.value.ate }).range(de, de + 999)
    if (error) { erro.value = `Não foi possível carregar: ${error.message}`; break }
    todas.push(...(data as Linha[]).map(l => ({
      ...l,
      valor_foto: l.valor_foto === null ? null : Number(l.valor_foto),
      valor_pago: Number(l.valor_pago ?? 0),
      valor_pendente: Number(l.valor_pendente ?? 0),
    })))
    if (data.length < 1000) break
  }
  linhas.value = todas
  const { data: f } = await supabase.from('fotos').select('semana_inicio')
  fotos.value = (f ?? []).map(x => x.semana_inicio as string)
  carregando.value = false
}
watch(periodo, carregar, { immediate: true })

// ---------- regras ----------
const PREVISTO: Situacao[] = ['pago', 'a_pagar', 'cancelado', 'adiado']
const NA_SEMANA: Situacao[] = ['pago', 'a_pagar', 'imprevisto', 'veio_adiado', 'sem_foto']
const FORA: Situacao[] = ['imprevisto', 'veio_adiado', 'sem_foto']

function nomeGrupo(g: string | null) {
  if (!g) return 'Sem classificação'
  const t = g.charAt(0) + g.slice(1).toLowerCase()
  return t.replace(/\bme\b/, 'ME')
}
// tipo de despesa: categoria (· subcategoria); fornecedor de mercadoria aparece pelo nome
function tipoDe(l: Linha) {
  if (l.categoria === 'Fornecedores') return `Fornecedor · ${l.fornecedor_nome ?? '—'}`
  const base = l.categoria ?? l.historico_erp
  return l.subcategoria ? `${base} · ${l.subcategoria}` : base
}

interface Item { l: Linha, previsto: number, pago: number }
interface LinhaTipo { tipo: string, previsto: number, pago: number, diferenca: number, variacao: number | null }
function porTipo(itens: Item[]): LinhaTipo[] {
  const m = new Map<string, LinhaTipo>()
  for (const it of itens) {
    const k = tipoDe(it.l)
    const r = m.get(k) ?? { tipo: k, previsto: 0, pago: 0, diferenca: 0, variacao: null }
    r.previsto += it.previsto; r.pago += it.pago; r.diferenca += it.pago - it.previsto
    m.set(k, r)
  }
  return [...m.values()]
    .map(r => ({ ...r, variacao: r.previsto ? r.diferenca / r.previsto : null }))
    .sort((a, b) => Math.abs(b.diferenca) - Math.abs(a.diferenca))
}

function analisar(ls: Linha[]) {
  const previstos = ls.filter(l => PREVISTO.includes(l.situacao))
  const previsto = soma(previstos, l => l.valor_foto ?? 0)
  const pago = soma(ls.filter(l => NA_SEMANA.includes(l.situacao)), l => l.valor_pago)
  const fora: Item[] = ls.filter(l => FORA.includes(l.situacao) && l.valor_pago > 0).map(l => ({ l, previsto: 0, pago: l.valor_pago }))
  const semQuit: Item[] = previstos
    .map(l => ({ l, previsto: l.situacao === 'a_pagar' ? (l.valor_foto ?? 0) - l.valor_pago : l.situacao === 'pago' ? 0 : l.valor_foto ?? 0, pago: 0 }))
    .filter(x => x.previsto > 0.005)
  const variacoes: Item[] = ls
    .filter(l => l.situacao === 'pago' && Math.abs(l.valor_pago - (l.valor_foto ?? 0)) >= 0.01)
    .map(l => ({ l, previsto: l.valor_foto ?? 0, pago: l.valor_pago }))
  const dif = (x: Item) => x.pago - x.previsto
  const acima10 = (x: Item) => x.previsto > 0 && Math.abs(dif(x)) / x.previsto > 0.1
  const mais10 = variacoes.filter(acima10)
  const ate10 = variacoes.filter(x => !acima10(x))
  const r = {
    previsto,
    pago,
    diferenca: pago - previsto,
    variacao: previsto ? (pago - previsto) / previsto : null,
    fora: soma(fora, x => x.pago),
    semQuitacao: soma(semQuit, x => x.previsto),
    variacoes: soma(variacoes, dif),
    mais10: {
      aumentos: soma(mais10.filter(x => dif(x) > 0), dif),
      reducoes: soma(mais10.filter(x => dif(x) < 0), dif),
    },
    ate10: {
      aumentos: soma(ate10.filter(x => dif(x) > 0), dif),
      reducoes: soma(ate10.filter(x => dif(x) < 0), dif),
    },
    // detalhe por tipo de despesa (páginas por grupo)
    secoes: [
      { titulo: 'Acima do previsto em mais de 10%', linhas: porTipo(mais10.filter(x => dif(x) > 0)), mostraVariacao: true },
      { titulo: 'Abaixo do previsto em mais de 10%', linhas: porTipo(mais10.filter(x => dif(x) < 0)), mostraVariacao: true },
      {
        titulo: 'Variações de até 10% para mais ou para menos',
        // separa acréscimo e desconto do mesmo tipo em linhas diferentes
        linhas: [...porTipo(ate10.filter(x => dif(x) > 0)), ...porTipo(ate10.filter(x => dif(x) < 0))].sort((a, b) => Math.abs(b.diferenca) - Math.abs(a.diferenca)),
        mostraVariacao: true,
      },
      { titulo: 'Fora da previsão', linhas: porTipo(fora), mostraVariacao: false, destaque: true },
      { titulo: 'Previstos sem quitação', linhas: porTipo(semQuit), mostraVariacao: false },
    ],
  }
  return { ...r, fecha: Math.abs(r.fora + r.variacoes - r.semQuitacao - r.diferenca) < 0.05 }
}

const total = computed(() => analisar(linhas.value))

const semanas = computed(() => {
  const lista: string[] = []
  for (let s = periodo.value.de; s <= periodo.value.ate; s = addDias(s, 7)) lista.push(s)
  return lista.map(s => ({
    semana: s,
    fim: addDias(s, 6),
    a: analisar(linhas.value.filter(l => l.semana === s)),
    temFoto: fotos.value.includes(s),
    emAndamento: addDias(s, 6) >= hoje,
  }))
})
const avisos = computed(() => ({
  semFoto: semanas.value.filter(s => !s.temFoto).length,
  emAndamento: semanas.value.some(s => s.emAndamento),
}))

const grupos = computed(() => {
  const m = new Map<string, Linha[]>()
  for (const l of linhas.value) {
    const g = nomeGrupo(l.grupo)
    m.set(g, [...(m.get(g) ?? []), l])
  }
  return [...m].map(([nome, ls]) => ({ nome, a: analisar(ls) }))
    .filter(g => g.a.previsto || g.a.pago || g.a.semQuitacao)
    .sort((a, b) => b.a.pago - a.a.pago)
})
const porFora = computed(() => [...grupos.value].filter(g => g.a.fora > 0.005).sort((a, b) => b.a.fora - a.a.fora))
const porSemQuit = computed(() => [...grupos.value].filter(g => g.a.semQuitacao > 0.005).sort((a, b) => b.a.semQuitacao - a.a.semQuitacao))
const porVariacao = computed(() => [...grupos.value].filter(g => Math.abs(g.a.variacoes) >= 0.01).sort((a, b) => b.a.variacoes - a.a.variacoes))
const faixas = computed(() => [
  { titulo: 'Variações de mais de 10% por grupo', chave: 'mais10' as const },
  { titulo: 'Variações de até 10% por grupo', chave: 'ate10' as const },
])

const indicadores = computed(() => {
  const t = total.value
  return [
    { rotulo: 'Previsto original', valor: moeda(t.previsto) },
    { rotulo: 'Total pago', valor: moeda(t.pago) },
    { rotulo: t.diferenca >= 0 ? 'Pago acima do previsto' : 'Pago abaixo do previsto', valor: sinal(t.diferenca), classe: 'linha-destaque' },
    { rotulo: 'Variação do total pago sobre o previsto', valor: pct(t.variacao) },
    { rotulo: 'Fora da previsão', valor: moeda(t.fora), classe: 'linha-fora' },
    { rotulo: 'Previsto sem quitação', valor: moeda(t.semQuitacao) },
    { rotulo: 'Variações líquidas', valor: sinal(t.variacoes), classe: 'linha-forte' },
    { rotulo: 'Mais de 10% · saldo líquido', valor: sinal(t.mais10.aumentos + t.mais10.reducoes), classe: 'linha-forte' },
    { rotulo: 'Aumentos de mais de 10%', valor: sinal(t.mais10.aumentos), classe: 'linha-sub' },
    { rotulo: 'Reduções de mais de 10%', valor: sinal(t.mais10.reducoes), classe: 'linha-sub' },
    { rotulo: 'Até 10% · saldo líquido', valor: sinal(t.ate10.aumentos + t.ate10.reducoes), classe: 'linha-forte' },
    { rotulo: 'Aumentos de até 10%', valor: sinal(t.ate10.aumentos), classe: 'linha-sub' },
    { rotulo: 'Reduções de até 10%', valor: sinal(t.ate10.reducoes), classe: 'linha-sub' },
  ]
})

function imprimir() { window.print() }

const rodape = computed(() => `${dm(periodo.value.de)} a ${dma(periodo.value.ate)} · Controladoria · visão real`)
</script>

<template>
  <div class="fechamento mx-auto max-w-[297mm]">
    <!-- controles (não saem no PDF) -->
    <div class="mb-5 flex flex-wrap items-center gap-2 text-sm print:hidden">
      <h1 class="mr-4 text-2xl font-semibold">Relatórios</h1>
      <div class="flex rounded-lg border border-neutro-linha bg-superficie p-0.5">
        <NuxtLink to="/relatorios" class="rounded-md px-3 py-1.5 font-medium text-neutro-texto hover:text-tinta">Semanal / Mensal</NuxtLink>
        <NuxtLink to="/previsao-semana" class="rounded-md px-3 py-1.5 font-medium text-neutro-texto hover:text-tinta">Previsão da semana</NuxtLink>
        <span class="rounded-md bg-lojao-claro px-3 py-1.5 font-medium text-lojao-escuro">Fechamento mensal</span>
      </div>
      <div class="flex items-center rounded-lg border border-neutro-linha bg-superficie">
        <button class="px-3 py-2 text-neutro-texto hover:text-tinta" aria-label="Mês anterior" @click="andar(-1)">‹</button>
        <span class="min-w-56 text-center font-semibold capitalize">{{ tituloMes }} · {{ dm(periodo.de) }} a {{ dma(periodo.ate) }}</span>
        <button class="px-3 py-2 text-neutro-texto hover:text-tinta" aria-label="Próximo mês" @click="andar(1)">›</button>
      </div>
      <button class="ml-auto rounded-lg bg-lojao px-4 py-2 font-semibold text-white hover:bg-lojao-escuro" @click="imprimir">Baixar PDF</button>
    </div>

    <p v-if="erro" class="mb-4 rounded-lg bg-lojao-claro px-4 py-3 text-sm text-lojao-escuro print:hidden">{{ erro }}</p>
    <div v-if="carregando" class="rounded-xl border border-neutro-linha bg-superficie px-4 py-16 text-center text-neutro-texto print:hidden">Carregando…</div>

    <template v-else-if="!erro">
      <p v-if="avisos.semFoto || avisos.emAndamento" class="mb-4 rounded-lg border border-amber-200 bg-amber-50 px-4 py-2 text-sm text-amber-900 print:hidden">
        Atenção:
        <template v-if="avisos.semFoto">{{ avisos.semFoto }} semana(s) deste mês não têm foto, então tudo o que foi pago nelas aparece como "fora da previsão". </template>
        <template v-if="avisos.emAndamento">O mês ainda não terminou; os números vão mudar.</template>
      </p>

      <!-- 1. capa + indicadores (modelo pág. 1 e 14) -->
      <section class="folha">
        <p class="marca">LOJÃO DOS MÓVEIS / CONTROLADORIA</p>
        <h2 class="titulo-grande">FECHAMENTO DE {{ nomeMes(mes).toUpperCase() }}</h2>
        <p class="subtitulo">{{ dm(periodo.de) }} a {{ dma(periodo.ate) }} · semanas de segunda a domingo · visão real</p>
        <div class="mt-6 grid grid-cols-3 gap-4">
          <div class="cartao cartao-escuro"><span>PREVISTO</span><strong>{{ moeda(total.previsto) }}</strong></div>
          <div class="cartao"><span>TOTAL PAGO</span><strong>{{ moeda(total.pago) }}</strong></div>
          <div class="cartao cartao-desvio"><span>DESVIO</span><strong>{{ sinal(total.diferenca) }} | {{ pct(total.variacao) }}</strong></div>
        </div>
        <table class="tabela mt-6">
          <thead><tr><th>Indicador</th><th class="num">Visão real</th></tr></thead>
          <tbody>
            <tr v-for="i in indicadores" :key="i.rotulo" :class="i.classe"><td>{{ i.rotulo }}</td><td class="num">{{ i.valor }}</td></tr>
          </tbody>
        </table>
        <p v-if="!total.fecha" class="mt-2 text-xs text-lojao-escuro">Atenção: a ponte fora da previsão + variações − sem quitação não fechou com a diferença.</p>
        <footer class="rodape">{{ rodape }}</footer>
      </section>

      <!-- 2. previsto x pago por semana (pág. 7) -->
      <section class="folha">
        <p class="marca">LOJÃO DOS MÓVEIS / CONTROLADORIA</p>
        <h2 class="titulo">Previsto × pago por semana</h2>
        <p class="subtitulo">Visão real · {{ tituloMes }}</p>
        <table class="tabela mt-4">
          <thead><tr><th>Semana</th><th class="num">Previsto</th><th class="num">Pago</th><th class="num">Diferença</th><th class="num">Variação</th></tr></thead>
          <tbody>
            <tr v-for="s in semanas" :key="s.semana">
              <td>{{ dm(s.semana) }} a {{ dm(s.fim) }} <span v-if="!s.temFoto" class="mudo">(sem foto)</span><span v-else-if="s.emAndamento" class="mudo">(em andamento)</span></td>
              <td class="num">{{ moeda(s.a.previsto) }}</td>
              <td class="num">{{ moeda(s.a.pago) }}</td>
              <td class="num" :class="cor(s.a.diferenca)">{{ sinal(s.a.diferenca) }}</td>
              <td class="num">{{ pct(s.a.variacao) }}</td>
            </tr>
          </tbody>
          <tfoot>
            <tr><td>Total</td><td class="num">{{ moeda(total.previsto) }}</td><td class="num">{{ moeda(total.pago) }}</td><td class="num">{{ sinal(total.diferenca) }}</td><td class="num">{{ pct(total.variacao) }}</td></tr>
          </tfoot>
        </table>
        <footer class="rodape">{{ rodape }}</footer>
      </section>

      <!-- 3. como se chega à diferença por grupo (pág. 8) -->
      <section class="folha">
        <p class="marca">LOJÃO DOS MÓVEIS / CONTROLADORIA</p>
        <h2 class="titulo">Visão real · Como se chega à diferença por grupo</h2>
        <p class="subtitulo">{{ tituloMes }} · {{ moeda(total.fora) }} fora da previsão · {{ sinal(total.diferenca) }} pagos em relação ao previsto</p>
        <table class="tabela mt-4">
          <thead>
            <tr><th>Grupo</th><th class="num">Previsto</th><th class="num">Total pago</th><th class="num">Fora da previsão</th><th class="num">Variações líquidas</th><th class="num">Previsto sem quitação</th><th class="num">Diferença real</th><th class="num">Variação %</th></tr>
          </thead>
          <tbody>
            <tr v-for="g in grupos" :key="g.nome">
              <td>{{ g.nome }}</td>
              <td class="num">{{ moeda(g.a.previsto) }}</td>
              <td class="num col-destaque">{{ moeda(g.a.pago) }}</td>
              <td class="num">{{ sinal(g.a.fora) }}</td>
              <td class="num">{{ sinal(g.a.variacoes) }}</td>
              <td class="num">{{ sinal(-g.a.semQuitacao) }}</td>
              <td class="num font-bold" :class="cor(g.a.diferenca)">{{ sinal(g.a.diferenca) }}</td>
              <td class="num">{{ pct(g.a.variacao) }}</td>
            </tr>
          </tbody>
          <tfoot>
            <tr>
              <td>Total</td><td class="num">{{ moeda(total.previsto) }}</td><td class="num">{{ moeda(total.pago) }}</td><td class="num">{{ sinal(total.fora) }}</td>
              <td class="num">{{ sinal(total.variacoes) }}</td><td class="num">{{ sinal(-total.semQuitacao) }}</td><td class="num">{{ sinal(total.diferenca) }}</td><td class="num">{{ pct(total.variacao) }}</td>
            </tr>
          </tfoot>
        </table>
        <footer class="rodape">{{ rodape }}</footer>
      </section>

      <!-- 4. fora da previsão / sem quitação / variações líquidas por grupo (págs. 10, 11 e 12) -->
      <section class="folha">
        <p class="marca">LOJÃO DOS MÓVEIS / CONTROLADORIA</p>
        <h2 class="titulo">Fora da previsão, sem quitação e variações por grupo</h2>
        <p class="subtitulo">Visão real · {{ tituloMes }}</p>
        <div class="mt-4 grid grid-cols-3 gap-4">
          <table class="tabela">
            <thead><tr><th>Pagamentos fora da previsão</th><th class="num">Valor</th></tr></thead>
            <tbody>
              <tr v-if="!porFora.length"><td colspan="2" class="mudo">Nenhum</td></tr>
              <tr v-for="g in porFora" :key="g.nome"><td>{{ g.nome }}</td><td class="num">{{ moeda(g.a.fora) }}</td></tr>
            </tbody>
            <tfoot><tr><td>Total</td><td class="num">{{ moeda(total.fora) }}</td></tr></tfoot>
          </table>
          <table class="tabela">
            <thead><tr><th>Previsto sem quitação</th><th class="num">Previsto</th><th class="num">Sem quitação</th></tr></thead>
            <tbody>
              <tr v-if="!porSemQuit.length"><td colspan="3" class="mudo">Nenhum</td></tr>
              <tr v-for="g in porSemQuit" :key="g.nome"><td>{{ g.nome }}</td><td class="num mudo">{{ moeda(g.a.previsto) }}</td><td class="num">{{ moeda(g.a.semQuitacao) }}</td></tr>
            </tbody>
            <tfoot><tr><td>Total</td><td class="num">{{ moeda(total.previsto) }}</td><td class="num">{{ moeda(total.semQuitacao) }}</td></tr></tfoot>
          </table>
          <table class="tabela">
            <thead><tr><th>Variações líquidas</th><th class="num">Previsto</th><th class="num">Variação</th></tr></thead>
            <tbody>
              <tr v-if="!porVariacao.length"><td colspan="3" class="mudo">Nenhuma</td></tr>
              <tr v-for="g in porVariacao" :key="g.nome"><td>{{ g.nome }}</td><td class="num mudo">{{ moeda(g.a.previsto) }}</td><td class="num" :class="cor(g.a.variacoes)">{{ sinal(g.a.variacoes) }}</td></tr>
            </tbody>
            <tfoot><tr><td>Total</td><td class="num">{{ moeda(total.previsto) }}</td><td class="num">{{ sinal(total.variacoes) }}</td></tr></tfoot>
          </table>
        </div>
        <footer class="rodape">{{ rodape }}</footer>
      </section>

      <!-- 5 e 6. variações de mais de 10% e até 10% por grupo (págs. 16 e 15) -->
      <section v-for="fx in faixas" :key="fx.chave" class="folha">
        <p class="marca">LOJÃO DOS MÓVEIS / CONTROLADORIA</p>
        <h2 class="titulo">{{ fx.titulo }}</h2>
        <p class="subtitulo">Visão real · {{ tituloMes }}</p>
        <table class="tabela mt-4">
          <thead><tr><th>Grupo</th><th class="num">Aumentos</th><th class="num">Reduções</th><th class="num">Saldo líquido</th></tr></thead>
          <tbody>
            <tr v-for="g in grupos" :key="g.nome">
              <td>{{ g.nome }}</td>
              <td class="num" :class="cor(g.a[fx.chave].aumentos)">{{ sinal(g.a[fx.chave].aumentos) }}</td>
              <td class="num" :class="cor(g.a[fx.chave].reducoes)">{{ sinal(g.a[fx.chave].reducoes) }}</td>
              <td class="num font-bold" :class="cor(g.a[fx.chave].aumentos + g.a[fx.chave].reducoes)">{{ sinal(g.a[fx.chave].aumentos + g.a[fx.chave].reducoes) }}</td>
            </tr>
          </tbody>
          <tfoot>
            <tr>
              <td>Total</td>
              <td class="num">{{ sinal(total[fx.chave].aumentos) }}</td>
              <td class="num">{{ sinal(total[fx.chave].reducoes) }}</td>
              <td class="num">{{ sinal(total[fx.chave].aumentos + total[fx.chave].reducoes) }}</td>
            </tr>
          </tfoot>
        </table>
        <footer class="rodape">{{ rodape }}</footer>
      </section>

      <!-- 7+. uma página por grupo (págs. 18 a 30) -->
      <section v-for="g in grupos" :key="`d-${g.nome}`" class="folha folha-livre">
        <h2 class="titulo">{{ g.nome }}</h2>
        <p class="subtitulo">Despesas que compõem a diferença entre o pago e o previsto</p>
        <div class="mb-3 mt-2 flex items-baseline justify-between text-sm font-bold">
          <span>Previsto {{ moeda(g.a.previsto) }} &nbsp;·&nbsp; Pago {{ moeda(g.a.pago) }}</span>
          <span class="text-lg" :class="cor(g.a.diferenca)">{{ sinal(g.a.diferenca) }} ({{ pct(g.a.variacao) }})</span>
        </div>
        <table class="tabela">
          <thead><tr><th>Tipo de despesa</th><th class="num">Previsto</th><th class="num">Pago</th><th class="num">Diferença</th><th class="num">Variação</th></tr></thead>
          <tbody v-for="sec in g.a.secoes" :key="sec.titulo">
            <tr class="linha-secao" :class="sec.destaque ? 'linha-fora' : ''">
              <td colspan="3">{{ sec.titulo }}</td>
              <td class="num" :class="cor(soma(sec.linhas, x => x.diferenca))">{{ sinal(soma(sec.linhas, x => x.diferenca)) }}</td>
              <td />
            </tr>
            <tr v-if="!sec.linhas.length"><td colspan="5" class="mudo">Sem despesas nesta faixa</td></tr>
            <tr v-for="r in sec.linhas" :key="`${sec.titulo}-${r.tipo}-${r.diferenca > 0}`">
              <td>{{ r.tipo }}</td>
              <td class="num">{{ moeda(r.previsto) }}</td>
              <td class="num">{{ moeda(r.pago) }}</td>
              <td class="num font-semibold" :class="cor(r.diferenca)">{{ sinal(r.diferenca) }}</td>
              <td class="num">{{ sec.mostraVariacao ? pct(r.variacao) : '—' }}</td>
            </tr>
          </tbody>
        </table>
        <footer class="rodape-livre">{{ rodape }}</footer>
      </section>
    </template>
  </div>
</template>

<style scoped>
.folha { @apply relative mb-6 flex min-h-[210mm] flex-col rounded-xl bg-superficie px-[14mm] pb-[18mm] pt-[12mm] shadow-sm ring-1 ring-neutro-linha; }
.folha-livre { min-height: auto; }
.marca { @apply text-xs font-bold tracking-wide text-lojao-escuro; }
.titulo-grande { @apply mt-8 text-5xl font-extrabold tracking-tight text-tinta; }
.titulo { @apply mt-2 text-3xl font-bold tracking-tight text-tinta; }
.subtitulo { @apply mt-1 text-sm text-neutro-texto; }
.cartao { @apply flex flex-col rounded-2xl bg-slate-200 px-5 py-4 text-tinta; }
.cartao span { @apply text-xs font-bold uppercase tracking-wide; }
.cartao strong { @apply mt-1 text-2xl font-bold tabular-nums; }
.cartao-escuro { @apply bg-grafite text-white; }
.cartao-desvio { @apply bg-[#1c5cab] text-white; }
.tabela { @apply w-full self-start text-[13px]; }
.tabela thead th { @apply bg-grafite px-3 py-2 text-left text-xs font-semibold text-white; }
.tabela tbody td { @apply px-3 py-1.5 align-top; }
.tabela tbody tr:nth-child(odd) td { @apply bg-slate-50; }
.tabela tfoot td { @apply bg-emerald-50 px-3 py-2 font-bold text-emerald-900; }
.tabela .num { @apply whitespace-nowrap text-right tabular-nums; }
.tabela .col-destaque { @apply bg-slate-200/70; }
.linha-secao td { @apply !bg-slate-200 font-bold; }
.linha-fora td { @apply !bg-emerald-50; }
.linha-destaque td { @apply !bg-red-50 font-bold text-lojao-escuro; }
.linha-forte td { @apply !bg-slate-100 font-bold; }
.linha-sub td:first-child { @apply pl-7 text-neutro-texto; }
.mais { @apply text-lojao-escuro; }
.menos { @apply text-emerald-700; }
.zero { @apply text-neutro-texto; }
.mudo { @apply text-neutro-texto; }
.rodape { @apply absolute inset-x-[14mm] bottom-[8mm] border-t border-neutro-linha pt-2 text-[10px] text-neutro-texto; }
.rodape-livre { @apply mt-6 border-t border-neutro-linha pt-2 text-[10px] text-neutro-texto; }

@media print {
  .folha { @apply m-0 rounded-none shadow-none ring-0; min-height: 210mm; break-after: page; }
  .folha-livre { min-height: 0; }
  .fechamento { max-width: none; }
  .tabela tr { break-inside: avoid; }
}
</style>
