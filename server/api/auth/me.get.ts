// Public on purpose: `{ user: null }` when signed out, so the app can ask without a 401.
// `setup`: no account exists yet, so every page leads to /setup.
export default defineEventHandler(async (event) => ({ user: await currentUser(event), setup: await setupNeeded().catch(() => false) }))
