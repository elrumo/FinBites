// Public on purpose: `{ user: null }` when signed out, so the app can ask without a 401.
export default defineEventHandler(async (event) => ({ user: await currentUser(event) }))
