import * as Sentry from '@sentry/vue'

// Optional front-end error tracking (Sentry, Bugsink, GlitchTip): on when a DSN is set.
export default defineNuxtPlugin((nuxtApp) => {
  const { sentryDsn } = useRuntimeConfig().public
  if (!sentryDsn) return
  Sentry.init({ app: nuxtApp.vueApp, dsn: sentryDsn, environment: import.meta.dev ? 'development' : 'production', tracesSampleRate: 0 })
  const { user } = useAuth()
  watch(user, u => Sentry.setUser(u ? { id: u.objectId } : null), { immediate: true })
})
