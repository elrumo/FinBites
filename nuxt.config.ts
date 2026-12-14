// Everything optional is switched on by env vars (see .env.example and
// `bun startbites status`); nothing here needs editing to enable a feature.
const env = process.env

export default defineNuxtConfig({
  compatibilityDate: '2026-01-01',
  modules: ['@nuxt/ui', '@vite-pwa/nuxt'],
  css: ['~/assets/css/main.css'],
  devtools: { enabled: false },

  app: {
    head: {
      title: env.APP_NAME || 'start-bites',
      link: [{ rel: 'icon', type: 'image/svg+xml', href: '/favicon.svg' }],
      meta: [{ name: 'theme-color', content: '#10b981' }]
    }
  },

  // Public values can be overridden at runtime with NUXT_PUBLIC_* (the compose
  // file maps SENTRY_DSN / PLAUSIBLE_* onto them), so one image serves any deploy.
  runtimeConfig: {
    public: {
      appName: env.APP_NAME || 'start-bites',
      sentryDsn: env.NUXT_PUBLIC_SENTRY_DSN || env.SENTRY_DSN_PUBLIC || env.SENTRY_DSN || '',
      plausibleDomain: env.NUXT_PUBLIC_PLAUSIBLE_DOMAIN || env.PLAUSIBLE_DOMAIN || '',
      plausibleScriptUrl: env.NUXT_PUBLIC_PLAUSIBLE_SCRIPT_URL || env.PLAUSIBLE_SCRIPT_URL || 'https://plausible.io/js/script.js',
    }
  },

  nitro: { preset: 'bun' },

  // Installable PWA. Pages are server-rendered, so there is no offline app
  // shell to fall back to: the service worker caches build assets only.
  pwa: {
    registerType: 'autoUpdate',
    manifest: {
      name: env.APP_NAME || 'start-bites',
      short_name: env.APP_NAME || 'start-bites',
      description: 'Built from the StartBites boilerplate',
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
