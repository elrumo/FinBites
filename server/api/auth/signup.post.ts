const EMAIL = /^[^\s@]+@[^\s@]+\.[^\s@]+$/

export default defineEventHandler(async (event) => {
  if (process.env.AUTH_ALLOW_SIGNUP === 'false') throw createError({ statusCode: 403, statusMessage: 'Sign-ups are closed' })
  await rateLimit(`signup:${clientIp(event)}`, 10, 600)

  const body = await readBody<{ email?: string, password?: string, name?: string }>(event).catch(() => ({} as any))
  const email = String(body?.email || '').trim().toLowerCase()
  const password = String(body?.password || '')
  const name = String(body?.name || '').trim().slice(0, 120)
  if (!EMAIL.test(email) || email.length > 200) throw createError({ statusCode: 400, statusMessage: 'Enter a valid email address' })
  // AUTH_SIGNUP_EMAILS (comma separated) = only these addresses may create an account.
  const allowed = (process.env.AUTH_SIGNUP_EMAILS || '').split(',').map(e => e.trim().toLowerCase()).filter(Boolean)
  if (allowed.length && !allowed.includes(email)) throw createError({ statusCode: 403, statusMessage: 'Sign-ups are invite only' })
  if (password.length < 8 || password.length > 200) throw createError({ statusCode: 400, statusMessage: 'Password must be 8 to 200 characters' })

  try {
    // The email is the Parse username: one identity, no separate handle to forget.
    const created = await parseRequest<{ objectId: string, sessionToken: string }>('/users', { body: { username: email, email, password, name } })
    setSession(event, created.sessionToken)
    return { user: serializeUser({ objectId: created.objectId, email, username: email, name }) }
  } catch (error) {
    throw parseErrorToHttp(error)
  }
})
