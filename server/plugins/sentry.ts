import * as Sentry from '@sentry/bun'

// Backend error tracking for Sentry, Bugsink, GlitchTip (anything Sentry-SDK compatible). Off without SENTRY_DSN.
export default defineNitroPlugin((nitroApp) => {
  const dsn = process.env.SENTRY_DSN
  if (!dsn) return
  Sentry.init({ dsn, environment: process.env.NODE_ENV, release: process.env.GIT_SHA || undefined, tracesSampleRate: Number(process.env.SENTRY_TRACES_SAMPLE_RATE) || 0 })
  nitroApp.hooks.hook('error', (error) => {
    // 4xx are the caller's mistakes (bad password, missing field), not bugs.
    const status = (error as any).statusCode
    if (!status || status >= 500) Sentry.captureException(error)
  })
})
