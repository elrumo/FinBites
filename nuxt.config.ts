// Everything optional is switched on by env vars (see .env.example and
// `bun startbites status`); nothing here needs editing to enable a feature.
const env = process.env
// The lite image (`docker build --build-arg LITE=1`): no accounts, no database. Payslips live in the
// browser (localStorage, PDFs in IndexedDB) and the AI is the user's own endpoint and key, used through
// this server's /api/lite/* per request. Each build leaves out the other one's pages and routes.
const lite = env.LITE === '1' || env.LITE === 'true'

export default defineNuxtConfig({
  compatibilityDate: '2026-01-01',
  // Lite renders in the browser: the data is there, not on the server.
  ssr: !lite,
  ignore: lite
    ? ['app/pages/{login,signup,account,setup}.vue', 'app/middleware/auth.global.ts', 'app/plugins/auth.ts', 'server/api/{auth,payslips,chats,renta,dashboards,cards}/**', 'server/api/{ask.post,models.get}.ts']
    : ['app/pages/ajustes.vue', 'server/api/lite/**', 'server/routes/auth/**'],
  modules: ['@nuxt/ui', '@comark/vue', '@vite-pwa/nuxt'],
  css: ['~/assets/css/main.css'],
  devtools: { enabled: false },

  app: {
    head: {
      title: 'financeBites',
      htmlAttrs: { lang: 'es' },
      link: [
        { rel: 'icon', type: 'image/svg+xml', href: '/favicon.svg' },
        { rel: 'apple-touch-icon', href: '/pwa-192.png' }
      ],
      meta: [{ name: 'theme-color', content: '#10b981' }]
    }
  },

  runtimeConfig: {
    public: {
      appName: 'financeBites',
      lite
    }
  },

  nitro: { preset: 'bun' },
  // Icons from this server, never the public Iconify API (an SPA would default to it).
  icon: { provider: 'server', fallbackToApi: false },
  fonts: { families: [{ name: 'IBM Plex Sans', provider: 'google', weights: [400, 500, 600, 700] }] },

  // Installable PWA. Pages are server-rendered, so there is no offline app
  // shell to fall back to: the service worker caches build assets only.
  pwa: {
    registerType: 'autoUpdate',
    manifest: {
      name: 'financeBites',
      short_name: 'financeBites',
      description: 'Tus nóminas, analizadas',
      lang: 'es',
      theme_color: '#10b981',
      background_color: '#ffffff',
      display: 'standalone',
      start_url: '/',
      icons: [
        { src: 'pwa-192.png', sizes: '192x192', type: 'image/png' },
        { src: 'pwa-512.png', sizes: '512x512', type: 'image/png' },
        { src: 'pwa-512.png', sizes: '512x512', type: 'image/png', purpose: 'maskable' }
      ]
    },
    workbox: {
      navigateFallback: null,
      globPatterns: ['**/*.{js,css,png,svg,ico,woff2}']
    },
    devOptions: { enabled: false }
  }
})
