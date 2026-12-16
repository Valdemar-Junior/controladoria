// https://nuxt.com/docs/api/configuration/nuxt-config
export default defineNuxtConfig({
  compatibilityDate: '2025-07-15',
  devtools: { enabled: true },

  modules: ['@nuxtjs/supabase', '@nuxtjs/tailwindcss'],

  app: {
    head: {
      htmlAttrs: { lang: 'pt-BR' },
      title: 'Controladoria Lojão',
      script: [{
        // tema salvo (claro/escuro) ou o do sistema, aplicado antes de desenhar a página
        innerHTML: "(function(){try{var t=localStorage.getItem('tema');if(t==='escuro'||(!t&&matchMedia('(prefers-color-scheme: dark)').matches))document.documentElement.classList.add('dark')}catch(e){}})()",
      }],
      link: [
        { rel: 'preconnect', href: 'https://fonts.googleapis.com' },
        { rel: 'preconnect', href: 'https://fonts.gstatic.com', crossorigin: '' },
        { rel: 'stylesheet', href: 'https://fonts.googleapis.com/css2?family=Outfit:wght@400;500;600;700&display=swap' },
      ],
    },
  },

  tailwindcss: {
    cssPath: '~/assets/css/tailwind.css',
  },

  postcss: {
    plugins: {
      // Tailwind 3.4 não exporta mais o plugin de nesting nesse caminho
      'tailwindcss/nesting': false,
    },
  },

  supabase: {
    // Rotas exigem login; quem não estiver autenticado vai para /login
    redirect: true,
    redirectOptions: {
      login: '/login',
      callback: '/confirm',
      exclude: [],
    },
  },
})
