import { createHash } from 'node:crypto'
import { createError, deleteCookie, getCookie, getRequestProtocol, getHeader, setCookie, type H3Event } from 'h3'

// The Parse session token lives in an httpOnly cookie: browser JavaScript
// never sees it. Looked up per request, cached briefly when the cache is on.

const COOKIE = 'sb_session'
const MAX_AGE = 60 * 60 * 24 * 30
const USER_CACHE_SECONDS = 30

export type SessionUser = { objectId: string, email: string, username: string, name: string }

export const serializeUser = (u: any): SessionUser => ({ objectId: u.objectId, email: u.email || '', username: u.username || '', name: u.name || u.username || '' })

export function setSession(event: H3Event, token: string) {
  const secure = getRequestProtocol(event, { xForwardedProto: true }) === 'https'
  setCookie(event, COOKIE, token, { httpOnly: true, sameSite: 'lax', secure, path: '/', maxAge: MAX_AGE })
}

export const clearSession = (event: H3Event) => deleteCookie(event, COOKIE, { path: '/' })
// Browsers send the cookie; other clients (a mobile app, a script) may send `Authorization: Bearer r:…`.
export const sessionToken = (event: H3Event) => getCookie(event, COOKIE) || (getHeader(event, 'authorization') || '').replace(/^Bearer\s+/i, '').replace(/^(?!r:).*$/, '')

const userKey = (token: string) => `session:${createHash('sha256').update(token).digest('hex').slice(0, 32)}`
export const forgetSession = (token: string) => cache.del(userKey(token))

/** The signed-in user, or null. */
export const currentUser = (event: H3Event) => userFor(sessionToken(event))

/** The user a Parse session token belongs to, or null when it's missing, expired or revoked. */
export async function userFor(token: string): Promise<SessionUser | null> {
  if (!token) return null
  const hit = await cache.get<SessionUser>(userKey(token))
  if (hit) return hit
  try {
    const user = serializeUser(await parseRequest('/users/me', { sessionToken: token }))
    await cache.set(userKey(token), user, USER_CACHE_SECONDS)
    return user
  } catch (error) {
    if (error instanceof ParseError && (error.code === 209 || error.status === 404)) return null
    throw parseErrorToHttp(error)
  }
}

/** Use at the top of any endpoint that needs a signed-in user. */
export async function requireUser(event: H3Event): Promise<SessionUser> {
  const user = await currentUser(event)
  if (!user) throw createError({ statusCode: 401, statusMessage: 'Sign in required' })
  return user
}

const EMAIL = /^[^\s@]+@[^\s@]+\.[^\s@]+$/

/**
 * Check an email and password with Parse → the Parse user, with its new `sessionToken`. Rate limited per address
 * and per account, for the web's login (which puts the token in the cookie) and the native app's (which keeps it).
 */
export async function passwordLogin(event: H3Event, body: { email?: unknown, password?: unknown }) {
  await rateLimit(`login:ip:${clientIp(event)}`, 10, 300)
  const email = String(body?.email || '').trim().toLowerCase()
  const password = String(body?.password || '')
  if (!email || !password) throw createError({ statusCode: 400, statusMessage: 'Email and password are required' })
  // Also capped per account, so guesses spread across many addresses still stop.
  await rateLimit(`login:user:${email}`, 20, 900)
  try {
    return await parseRequest<any>('/login', { method: 'POST', body: { username: email, password } })
  } catch (error) {
    throw parseErrorToHttp(error)
  }
}

/** A new account (when sign-ups are open to this address) → the user and its first session token. */
export async function createAccount(event: H3Event, body: { email?: unknown, password?: unknown, name?: unknown }) {
  if (process.env.AUTH_ALLOW_SIGNUP === 'false') throw createError({ statusCode: 403, statusMessage: 'Sign-ups are closed' })
  await rateLimit(`signup:${clientIp(event)}`, 10, 600)
  const email = String(body?.email || '').trim().toLowerCase()
  const password = String(body?.password || '')
  const name = String(body?.name || '').trim().slice(0, 120)
  if (!EMAIL.test(email) || email.length > 200) throw createError({ statusCode: 400, statusMessage: 'Enter a valid email address' })
  // AUTH_SIGNUP_EMAILS (comma separated) = only these addresses may create an account.
  if (!signupAllowed(email)) throw createError({ statusCode: 403, statusMessage: 'Sign-ups are invite only' })
  if (password.length < 8 || password.length > 200) throw createError({ statusCode: 400, statusMessage: 'Password must be 8 to 200 characters' })
  try {
    // The email is the Parse username: one identity, no separate handle to forget.
    const created = await parseRequest<{ objectId: string, sessionToken: string }>('/users', { body: { username: email, email, password, name } })
    return { user: serializeUser({ objectId: created.objectId, email, username: email, name }), token: created.sessionToken }
  } catch (error) {
    throw parseErrorToHttp(error)
  }
}

/** The addresses AUTH_SIGNUP_EMAILS lets in (none listed: anyone). */
export const signupInvites = () => (process.env.AUTH_SIGNUP_EMAILS || '').split(',').map(e => e.trim().toLowerCase()).filter(Boolean)
export const signupAllowed = (email: string) => !signupInvites().length || signupInvites().includes(email)

/**
 * Change a password: Parse ends the user's other sessions when it changes, so this signs in again with the new one
 * → the fresh session token (the web puts it in the cookie, the native app keeps it). The old token is forgotten.
 */
export async function changePassword(event: H3Event, user: SessionUser, body: { current?: unknown, next?: unknown }) {
  await rateLimit(`password:${user.objectId}`, 5, 900)
  const next = String(body?.next || '')
  if (next.length < 8 || next.length > 200) throw createError({ statusCode: 400, statusMessage: 'New password must be 8 to 200 characters' })
  try {
    const verified = await parseRequest<any>('/login', { method: 'POST', body: { username: user.username, password: String(body?.current || '') } })
    await parseRequest(`/users/${user.objectId}`, { method: 'PUT', body: { password: next }, sessionToken: verified.sessionToken })
    await forgetSession(sessionToken(event))
    const fresh = await parseRequest<any>('/login', { method: 'POST', body: { username: user.username, password: next } })
    // The session that checked the old password isn't needed any more.
    await parseRequest('/logout', { method: 'POST', body: {}, sessionToken: verified.sessionToken }).catch(() => {})
    return fresh.sessionToken as string
  } catch (error) {
    throw parseErrorToHttp(error)
  }
}

/** End a session: forgotten here and revoked in Parse (an already-dead one is fine). */
export async function endSession(token: string) {
  if (!token) return
  await forgetSession(token)
  await parseRequest('/logout', { method: 'POST', body: {}, sessionToken: token }).catch(() => {})
}
