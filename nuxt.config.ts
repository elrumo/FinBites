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
    ? ['app/pages/{login,signup,account,setup,welcome,self-hosting,sueldo}.vue', 'app/layouts/site.vue', 'app/middleware/auth.global.ts', 'app/plugins/auth.ts', 'app/pages/{cuentas,movimientos,analisis,inversiones,periodicos}.vue', 'app/pages/{movimiento,comercio,inversion}/**', 'app/components/{TradeRepublicConnect,BrokerImport}.vue', 'app/pages/legal/**', 'server/api/{auth,payslips,chats,renta,dashboards,cards,memories,accounts,transactions,imports,banking,investments,legal,analysis,categories,payees,workdocs,recurring,profiles}/**', 'server/routes/banking/**', 'server/plugins/{bankSync,reminders}.ts', 'server/api/native/v1/**', 'server/api/{ask.post,models.get,analysis.get}.ts']
    : ['app/pages/ajustes.vue', 'server/api/lite/**', 'server/routes/auth/**'],
  modules: ['@nuxt/ui', '@comark/vue', '@vite-pwa/nuxt'],
  css: ['@fontsource-variable/geist', '~/assets/css/main.css'],
  devtools: { enabled: false },

  app: {
    head: {
      title: 'FinBites',
      // viewport-fit=cover: edge to edge on phones; the navbar and the tab bar pad themselves by the safe-area insets.
      viewport: 'width=device-width, initial-scale=1, viewport-fit=cover',
      link: [
        { rel: 'icon', type: 'image/svg+xml', href: '/favicon.svg' },
        { rel: 'apple-touch-icon', href: '/pwa-192.png' }
      ],
      meta: [
        // theme-color: app.vue, which follows the colour mode picked in the app.
        { name: 'color-scheme', content: 'light dark' },
        // Installed on a phone, it opens like an app: full screen, the status bar over the canvas.
        { name: 'mobile-web-app-capable', content: 'yes' },
        { name: 'apple-mobile-web-app-capable', content: 'yes' },
        { name: 'apple-mobile-web-app-status-bar-style', content: 'black-translucent' },
        { name: 'apple-mobile-web-app-title', content: 'FinBites' },
        // Amounts and dates are not phone numbers to tap.
        { name: 'format-detection', content: 'telephone=no, date=no, address=no, email=no' }
      ]
    }
  },

  // Pages cross-fade as they change (skipped with reduced motion, and when the browser animates a swipe back itself).
  experimental: { viewTransition: true },

  runtimeConfig: {
    public: {
      appName: 'FinBites',
      lite
    }
  },

  nitro: { preset: 'bun' },
  // Icons from this server, never the public Iconify API (an SPA would default to it).
  icon: { provider: 'server', fallbackToApi: false },
  // Type is served with the app (@fontsource-variable/*, imported in `css` above): no font CDN, at build time or in
  // the browser, so no third party sees who opens it. The remote providers are off so nothing is fetched for them.
  fonts: {
    providers: { google: false, googleicons: false, bunny: false, fontshare: false, fontsource: false, adobe: false },
    families: [{ name: 'Geist Variable', provider: 'none' }]
  },

  // Installable PWA. Pages are server-rendered, so there is no offline app
  // shell to fall back to: the service worker caches build assets only.
  pwa: {
    registerType: 'autoUpdate',
    manifest: {
      name: 'FinBites',
      short_name: 'FinBites',
      description: 'Tus nóminas, analizadas',
      lang: 'es',
      theme_color: '#f5f7fa',
      background_color: '#f5f7fa',
      display: 'standalone',
      orientation: 'any',
      categories: ['finance', 'productivity'],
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
