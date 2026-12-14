// Change the signed-in user's password. Parse ends every session when a
// password changes, so this signs in again and swaps the cookie.
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  await rateLimit(`password:${user.objectId}`, 5, 900)
  const body = await readBody<{ current?: string, next?: string }>(event).catch(() => ({} as any))
  const next = String(body?.next || '')
  if (next.length < 8 || next.length > 200) throw createError({ statusCode: 400, statusMessage: 'New password must be 8 to 200 characters' })

  try {
    const verified = await parseRequest<any>('/login', { method: 'POST', body: { username: user.username, password: String(body?.current || '') } })
    await parseRequest(`/users/${user.objectId}`, { method: 'PUT', body: { password: next }, sessionToken: verified.sessionToken })
    await forgetSession(sessionToken(event))
    const fresh = await parseRequest<any>('/login', { method: 'POST', body: { username: user.username, password: next } })
    setSession(event, fresh.sessionToken)
    return { ok: true }
  } catch (error) {
    throw parseErrorToHttp(error)
  }
})
