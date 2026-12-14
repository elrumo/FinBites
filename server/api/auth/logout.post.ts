export default defineEventHandler(async (event) => {
  const token = sessionToken(event)
  if (token) {
    await forgetSession(token)
    // Revoke it in Parse too; an already-dead session is fine.
    await parseRequest('/logout', { method: 'POST', body: {}, sessionToken: token }).catch(() => {})
  }
  clearSession(event)
  return { ok: true }
})
