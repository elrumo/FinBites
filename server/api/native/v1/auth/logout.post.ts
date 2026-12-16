// Revoke the app's token. Always { ok: true }: a token that is already dead is signed out too.
export default defineEventHandler(async (event) => {
  await endSession(bearerToken(event))
  return { ok: true }
})
