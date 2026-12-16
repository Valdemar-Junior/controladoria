import type { Config } from 'tailwindcss'

// As cores que mudam no modo escuro apontam para variáveis CSS (app/assets/css/tailwind.css).
export default {
  content: ['./app/**/*.{vue,js,ts}'],
  darkMode: 'class',
  theme: {
    extend: {
      fontFamily: {
        sans: ['Outfit', 'system-ui', 'sans-serif'],
      },
      colors: {
        lojao: {
          DEFAULT: '#E30613', // vermelho da marca
          escuro: 'rgb(var(--c-lojao-escuro) / <alpha-value>)', // hover / texto de destaque
          claro: 'rgb(var(--c-lojao-claro) / <alpha-value>)',   // fundo de alerta
        },
        grafite: '#232327',             // barras escuras (cabeçalho de tabela, dica)
        branco: '#ffffff',              // texto sobre fundo colorido (não muda no escuro)
        superficie: 'rgb(var(--c-superficie) / <alpha-value>)',  // fundo de cartões e tabelas
        tinta: 'rgb(var(--c-tinta) / <alpha-value>)',            // texto principal
        neutro: {
          texto: 'rgb(var(--c-neutro-texto) / <alpha-value>)',
          linha: 'rgb(var(--c-neutro-linha) / <alpha-value>)',
        },
        slate: { 50: 'rgb(var(--c-slate-50) / <alpha-value>)', 100: 'rgb(var(--c-slate-100) / <alpha-value>)', 200: 'rgb(var(--c-slate-200) / <alpha-value>)', 300: 'rgb(var(--c-slate-300) / <alpha-value>)', 400: 'rgb(var(--c-slate-400) / <alpha-value>)', 500: 'rgb(var(--c-slate-500) / <alpha-value>)', 600: 'rgb(var(--c-slate-600) / <alpha-value>)', 700: 'rgb(var(--c-slate-700) / <alpha-value>)', 800: 'rgb(var(--c-slate-800) / <alpha-value>)', 900: 'rgb(var(--c-slate-900) / <alpha-value>)' },
        emerald: { 50: 'rgb(var(--c-emerald-50) / <alpha-value>)', 200: 'rgb(var(--c-emerald-200) / <alpha-value>)', 700: 'rgb(var(--c-emerald-700) / <alpha-value>)', 800: 'rgb(var(--c-emerald-800) / <alpha-value>)', 900: 'rgb(var(--c-emerald-900) / <alpha-value>)' },
        amber: { 50: 'rgb(var(--c-amber-50) / <alpha-value>)', 200: 'rgb(var(--c-amber-200) / <alpha-value>)', 300: 'rgb(var(--c-amber-300) / <alpha-value>)', 400: 'rgb(var(--c-amber-400) / <alpha-value>)', 700: 'rgb(var(--c-amber-700) / <alpha-value>)', 800: 'rgb(var(--c-amber-800) / <alpha-value>)', 900: 'rgb(var(--c-amber-900) / <alpha-value>)' },
        orange: { 50: 'rgb(var(--c-orange-50) / <alpha-value>)', 200: 'rgb(var(--c-orange-200) / <alpha-value>)', 800: 'rgb(var(--c-orange-800) / <alpha-value>)' },
        red: { 50: 'rgb(var(--c-red-50) / <alpha-value>)', 200: 'rgb(var(--c-red-200) / <alpha-value>)' },
        sky: { 50: 'rgb(var(--c-sky-50) / <alpha-value>)', 200: 'rgb(var(--c-sky-200) / <alpha-value>)', 900: 'rgb(var(--c-sky-900) / <alpha-value>)' },
      },
    },
  },
  plugins: [],
} satisfies Config
