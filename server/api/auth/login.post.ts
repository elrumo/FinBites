export default defineEventHandler(async (event) => {
  await rateLimit(`login:ip:${clientIp(event)}`, 10, 300)
  const body = await readBody<{ email?: string, password?: string }>(event).catch(() => ({} as any))
  const email = String(body?.email || '').trim().toLowerCase()
  const password = String(body?.password || '')
  if (!email || !password) throw createError({ statusCode: 400, statusMessage: 'Email and password are required' })
  // Also capped per account, so guesses spread across many addresses still stop.
  await rateLimit(`login:user:${email}`, 20, 900)

  try {
    const user = await parseRequest<any>('/login', { method: 'POST', body: { username: email, password } })
    setSession(event, user.sessionToken)
    return { user: serializeUser(user) }
  } catch (error) {
    throw parseErrorToHttp(error)
  }
})
