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
export async function currentUser(event: H3Event): Promise<SessionUser | null> {
  const token = sessionToken(event)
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
