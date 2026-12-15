// Apply what /setup stored (AI, sign-ups) before any route reads the env. Cached, so this is a Parse call
// every 30 s at most; when Parse is down the last values (or .env) stay in place.
export default defineEventHandler(async () => {
  if (process.env.PARSE_MASTER_KEY) await settings().catch(e => console.warn('[settings]', e.message))
})
