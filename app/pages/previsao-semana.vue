<script setup lang="ts">
// Relatório de previsão da semana: o que a foto de sábado 23h congelou, no formato do
// "Relatório Contas a Pagar" (Situação: Pendente) que o financeiro manda ao diretor.
// Base: títulos em aberto na foto com vencimento de 30 dias antes da segunda até o domingo da semana.

useHead({
  title: 'Previsão da semana · Controladoria Lojão',
  style: [{ key: 'impressao', innerHTML: '@media print { @page { size: A4 landscape; margin: 10mm } html, body { -webkit-print-color-adjust: exact; print-color-adjust: exact; background: #fff } }' }],
})

interface Item {
  titulo_id: number
  filial_id: number | null
  historico_id: number | null
  fornecedor_nome: string | null
  numero_titulo: string | null
  data_vencimento: string
  valor_pendente: number
  complemento?: string | null
  observacao?: string | null
}

const supabase = useSupabaseClient()
const FILIAIS: Record<number, string> = { 5: 'LOJA ASSU', 6: 'DEPOSITO', 9: 'LOJA MOSSORÓ' }

// ---------- datas ----------
const pad = (n: number) => String(n).padStart(2, '0')
const iso = (d: Date) => `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`
function parse(s: string) { const [a, m, d] = s.split('-').map(Number); return new Date(a!, m! - 1, d!) }
function addDias(s: string, n: number) { const d = parse(s); d.setDate(d.getDate() + n); return iso(d) }
function segundaDe(s: string) { const d = parse(s); d.setDate(d.getDate() - ((d.getDay() + 6) % 7)); return iso(d) }
const dma = (s: string | null | undefined) => (s ? parse(s.slice(0, 10)).toLocaleDateString('pt-BR') : '—')
const brl = new Intl.NumberFormat('pt-BR', { minimumFractionDigits: 2, maximumFractionDigits: 2 })
const num = (v: number) => brl.format(v)

// ---------- semana ----------
const semana = ref(segundaDe(iso(new Date())))
const periodo = computed(() => ({ de: addDias(semana.value, -30), ate: addDias(semana.value, 6) }))
function andar(passo: number) { semana.value = addDias(semana.value, 7 * passo) }

// ---------- carregar ----------
const foto = ref<{ id: number, tirada_em: string } | null>(null)
const itens = ref<Item[]>([])
const historicos = ref(new Map<number, string>())
const classificacao = ref(new Map<number, string>())
const carregando = ref(true)
const erro = ref('')

async function carregar() {
  carregando.value = true
  erro.value = ''
  itens.value = []
  const { data: f, error: ef } = await supabase.from('fotos').select('id, tirada_em').eq('semana_inicio', semana.value).maybeSingle()
  if (ef) { erro.value = ef.message; carregando.value = false; return }
  foto.value = f as typeof foto.value
  if (!foto.value) { carregando.value = false; return }

  const lista: Item[] = []
  for (let i = 0; ; i += 1000) {
    const { data, error } = await supabase.from('foto_itens')
      .select('titulo_id, filial_id, historico_id, fornecedor_nome, numero_titulo::text, data_vencimento, valor_pendente')
      .eq('foto_id', foto.value.id)
      .gt('valor_pendente', 0)
      .gte('data_vencimento', periodo.value.de)
      .lte('data_vencimento', periodo.value.ate)
      .order('titulo_id')
      .range(i, i + 999)
    if (error) { erro.value = error.message; break }
    lista.push(...(data as Item[]).map(x => ({ ...x, valor_pendente: Number(x.valor_pendente) })))
    if (data.length < 1000) break
  }

  // complemento e observação (vêm da cópia dos títulos)
  const ids = lista.map(x => x.titulo_id)
  const extra = new Map<number, { complemento: string | null, observacao: string | null }>()
  for (let i = 0; i < ids.length; i += 150) {
    const { data } = await supabase.from('titulos_pagar').select('id, complemento, observacao').in('id', ids.slice(i, i + 150))
    for (const t of data ?? []) extra.set(t.id as number, { complemento: t.complemento as string | null, observacao: t.observacao as string | null })
  }
  lista.forEach((x) => {
    x.complemento = extra.get(x.titulo_id)?.complemento ?? null
    x.observacao = extra.get(x.titulo_id)?.observacao ?? null
  })

  if (!historicos.value.size) {
    const { data: h } = await supabase.from('de_para_historicos').select('historico_id, historico_erp, situacao, grupo, categoria')
    historicos.value = new Map((h ?? []).map(x => [x.historico_id as number, x.historico_erp as string]))
    classificacao.value = new Map((h ?? []).filter(x => x.situacao === 'classificado')
      .map(x => [x.historico_id as number, [x.grupo, x.categoria].filter(Boolean).join(' › ')]))
  }
  itens.value = lista
  carregando.value = false
}
watch(semana, carregar, { immediate: true })

// ---------- relatório ----------
// "vencido" como no ERP: vencimento antes do dia da foto (sábado)
const diaFoto = computed(() => (foto.value ? new Date(foto.value.tirada_em).toLocaleDateString('sv-SE', { timeZone: 'America/Fortaleza' }) : ''))
const fornecedores = computed(() => {
  const m = new Map<string, Item[]>()
  for (const x of itens.value) {
    const k = x.fornecedor_nome ?? '(sem fornecedor)'
    m.set(k, [...(m.get(k) ?? []), x])
  }
  return [...m]
    .sort((a, b) => a[0].localeCompare(b[0], 'pt-BR'))
    .map(([nome, ls]) => ({
      nome,
      itens: ls.sort((a, b) => a.data_vencimento.localeCompare(b.data_vencimento) || (a.numero_titulo ?? '').localeCompare(b.numero_titulo ?? '')),
      pendente: ls.reduce((s, x) => s + x.valor_pendente, 0),
    }))
})
const totais = computed(() => {
  const venc = itens.value.filter(x => x.data_vencimento < diaFoto.value)
  const aVencer = itens.value.filter(x => x.data_vencimento >= diaFoto.value)
  const soma = (l: Item[], k: 'valor_pendente') => l.reduce((s, x) => s + x[k], 0)
  return {
    pendente: soma(itens.value, 'valor_pendente'),
    qtd: itens.value.length,
    vencidos: { qtd: venc.length, valor: soma(venc, 'valor_pendente') },
    aVencer: { qtd: aVencer.length, valor: soma(aVencer, 'valor_pendente') },
  }
})

function imprimir() { window.print() }
</script>

<template>
  <div class="mx-auto max-w-[297mm]">
    <!-- controles (não saem no PDF) -->
    <div class="mb-5 flex flex-wrap items-center gap-2 text-sm print:hidden">
      <h1 class="mr-4 text-2xl font-semibold">Relatórios</h1>
      <div class="flex rounded-lg border border-neutro-linha bg-superficie p-0.5">
        <NuxtLink to="/relatorios" class="rounded-md px-3 py-1.5 font-medium text-neutro-texto hover:text-tinta">Semanal / Mensal</NuxtLink>
        <span class="rounded-md bg-lojao-claro px-3 py-1.5 font-medium text-lojao-escuro">Previsão da semana</span>
        <NuxtLink to="/fechamento" class="rounded-md px-3 py-1.5 font-medium text-neutro-texto hover:text-tinta">Fechamento mensal</NuxtLink>
      </div>
      <div class="flex items-center rounded-lg border border-neutro-linha bg-superficie">
        <button class="px-3 py-2 text-neutro-texto hover:text-tinta" aria-label="Semana anterior" @click="andar(-1)">‹</button>
        <span class="min-w-56 text-center font-semibold">seg {{ dma(semana) }} → dom {{ dma(addDias(semana, 6)) }}</span>
        <button class="px-3 py-2 text-neutro-texto hover:text-tinta" aria-label="Próxima semana" @click="andar(1)">›</button>
      </div>
      <button class="ml-auto rounded-lg bg-lojao px-4 py-2 font-semibold text-white hover:bg-lojao-escuro" :disabled="!foto" @click="imprimir">Baixar PDF</button>
    </div>

    <p v-if="erro" class="mb-4 rounded-lg bg-lojao-claro px-4 py-3 text-sm text-lojao-escuro print:hidden">{{ erro }}</p>
    <div v-if="carregando" class="rounded-xl border border-neutro-linha bg-superficie px-4 py-16 text-center text-neutro-texto print:hidden">Carregando…</div>
    <div v-else-if="!foto" class="rounded-xl border border-neutro-linha bg-superficie px-4 py-16 text-center text-neutro-texto">
      Esta semana ainda não tem foto. A foto é tirada no sábado anterior, às 23h.
    </div>

    <section v-else class="folha">
      <header class="flex items-end justify-between border-b-2 border-lojao pb-3">
        <div>
          <h2 class="text-2xl font-bold">Relatório Contas a Pagar · Previsão da semana</h2>
          <p class="mt-1 text-xs text-neutro-texto">
            <strong>Período de Vencimento:</strong> {{ dma(periodo.de) }} - {{ dma(periodo.ate) }}
            &nbsp; <strong>Filiais:</strong> Todas &nbsp; <strong>Situação:</strong> Pendente
          </p>
        </div>
        <div class="text-right text-xs text-neutro-texto">
          Foto de {{ new Date(foto.tirada_em).toLocaleString('pt-BR', { dateStyle: 'short', timeStyle: 'short' }) }}
        </div>
      </header>

      <div v-for="f in fornecedores" :key="f.nome" class="bloco">
        <div class="fornecedor">Cliente/Fornecedor: {{ f.nome }}</div>
        <table class="tabela">
          <thead>
            <tr><th>Filial</th><th>Histórico</th><th>Classificação</th><th>Complemento</th><th>Observação</th><th>Nº Título</th><th>Vencimento</th><th class="num">Pendente</th></tr>
          </thead>
          <tbody>
            <tr v-for="x in f.itens" :key="x.titulo_id" :class="x.data_vencimento < diaFoto ? 'vencido' : ''">
              <td class="whitespace-nowrap">{{ x.filial_id ? (FILIAIS[x.filial_id] ?? x.filial_id) : '—' }}</td>
              <td>{{ historicos.get(x.historico_id ?? -1) ?? `Histórico ${x.historico_id}` }}</td>
              <td>{{ classificacao.get(x.historico_id ?? -1) ?? 'sem classificação' }}</td>
              <td>{{ x.complemento ?? '' }}</td>
              <td class="max-w-[60mm]">{{ x.observacao ?? '' }}</td>
              <td class="whitespace-nowrap font-mono text-[11px]">{{ x.numero_titulo ?? '—' }}</td>
              <td class="whitespace-nowrap">{{ dma(x.data_vencimento) }}</td>
              <td class="num">{{ num(x.valor_pendente) }}</td>
            </tr>
          </tbody>
          <tfoot>
            <tr><td colspan="7">TOTAL</td><td class="num">{{ num(f.pendente) }}</td></tr>
          </tfoot>
        </table>
      </div>

      <div class="bloco mt-6 flex flex-wrap items-start justify-between gap-6">
        <table class="resumo">
          <thead><tr><th colspan="3">TÍTULOS VENCIDOS</th><th colspan="2">TÍTULOS A VENCER</th></tr></thead>
          <tbody>
            <tr><td>Até 30 dias</td><td class="num">{{ totais.vencidos.qtd }}</td><td class="num">{{ num(totais.vencidos.valor) }}</td><td class="num">{{ totais.aVencer.qtd }}</td><td class="num">{{ num(totais.aVencer.valor) }}</td></tr>
          </tbody>
          <tfoot><tr><td>TOTAL</td><td class="num">{{ totais.vencidos.qtd }}</td><td class="num">R$ {{ num(totais.vencidos.valor) }}</td><td class="num">{{ totais.aVencer.qtd }}</td><td class="num">R$ {{ num(totais.aVencer.valor) }}</td></tr></tfoot>
        </table>
        <div class="text-right text-sm leading-6">
          <div>TOTAL PENDENTE A PAGAR: <strong>R$ {{ num(totais.pendente) }}</strong></div>
          <div>{{ totais.qtd }} títulos</div>
        </div>
      </div>
      <p class="mt-4 text-[10px] text-neutro-texto">
        Títulos congelados na foto de sábado às 23h: em aberto, com vencimento de 30 dias antes da segunda até o domingo da semana.
        Vencido = vencimento antes do dia da foto. Linhas destacadas são vencidas.
      </p>
    </section>
  </div>
</template>

<style scoped>
.folha { @apply rounded-xl bg-superficie p-[10mm] shadow-sm ring-1 ring-neutro-linha; }
.bloco { @apply mt-3; break-inside: avoid; }
.fornecedor { @apply rounded-t bg-slate-200 px-2 py-1 text-xs font-semibold; }
.tabela { @apply w-full text-[11px]; }
.tabela thead th { @apply bg-slate-100 px-2 py-1 text-left font-semibold; }
.tabela tbody td { @apply border-b border-neutro-linha px-2 py-0.5 align-top; }
.tabela tbody tr.vencido td { @apply bg-amber-50; }
.tabela tfoot td { @apply bg-slate-100 px-2 py-1 font-bold; }
.tabela .num { @apply whitespace-nowrap text-right tabular-nums; }
.resumo { @apply text-xs; }
.resumo thead th { @apply bg-[#2a78d6] px-3 py-1 text-white; }
.resumo td { @apply px-3 py-1; }
.resumo tfoot td { @apply font-bold; }
.resumo .num { @apply text-right tabular-nums; }
@media print {
  .folha { @apply rounded-none p-0 shadow-none ring-0; }
}
</style>
