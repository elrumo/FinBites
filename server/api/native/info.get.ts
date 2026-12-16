// What the native app asks first, when someone types a server's address in onboarding: is it a financeBites server,
// which API versions it serves, and what it offers. Public and secret-free. The lite image answers too, with no API
// versions: it has no accounts, so the app can't use it (its data lives in the browser).
export default defineEventHandler(async (event) => {
  const { lite } = useRuntimeConfig(event).public
  const full = !lite && features().parse
  return {
    app: 'financeBites',
    mode: lite ? 'lite' : 'full',
    api: full ? NATIVE_API_VERSIONS : [],
    minimumBuild: NATIVE_MIN_BUILD,
    version: process.env.GIT_SHA || null,
    /** No account exists yet: the first one is made in the browser, at /setup. */
    setupNeeded: full ? await setupNeeded().catch(() => false) : false,
    signup: full ? signupMode() : 'closed',
    /** This server's AI (LiteLLM): reads payslips and answers the assistant when the app is set to use it. */
    ai: { server: full && llmConfigured() },
    serverTime: new Date().toISOString()
  }
})
