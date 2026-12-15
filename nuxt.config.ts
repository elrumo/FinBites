// Everything optional is switched on by env vars (see .env.example and
// `bun startbites status`); nothing here needs editing to enable a feature.
const env = process.env

export default defineNuxtConfig({
  compatibilityDate: '2026-01-01',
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
    }
  },

  nitro: { preset: 'bun' },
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
