export default defineEventHandler(async (event) => {
  await endSession(sessionToken(event))
  clearSession(event)
  return { ok: true }
})
