import { createCipheriv, createDecipheriv, createHash, randomBytes } from 'node:crypto'
import { getRequestURL, setResponseStatus, type H3Event } from 'h3'

// OAuth 2.1 for the MCP server (/mcp, server/utils/mcp.ts), as MCP clients sign in (Claude Code's /mcp, claude.ai's
// connectors): they find this server's endpoints (/.well-known/oauth-*), register (api/oauth/register), send the
// person to the consent page (pages/oauth/authorize.vue), where someone signed in to the web allows it
// (api/oauth/authorize), and swap the code they get back for the token (api/oauth/token), with PKCE.
// - The access token is a Parse session token of its own (POST /sessions with the browser's one), like the native
//   app's: the MCP route signs in with it as the native routes do, signing out of the browser doesn't end it, and
//   it lasts PARSE_SERVER_SESSION_LENGTH (30 days). No refresh token: Parse only makes sessions for a live one, so
//   the client asks the person again.
// - The code is that token sealed (AES-GCM, a key from PARSE_MASTER_KEY) with the PKCE challenge and the
//   redirect, for 5 minutes: no storage, and useless without the verifier, which never leaves the client.
// - Codes only go back to this computer (http://localhost, 127.0.0.1) or Claude's own callback, so a link can't
//   send someone's code elsewhere. ponytail: a fixed list; add another client's callback when one is used.

const CALLBACKS = ['https://claude.ai/api/mcp/auth_callback', 'https://claude.com/api/mcp/auth_callback']
const CODE_SECONDS = 300

/** This server's public address: APP_URL's, else this request's own (as banking.ts). */
export const appOrigin = (event: H3Event) =>
  (process.env.APP_URL || getRequestURL(event, { xForwardedHost: true, xForwardedProto: true }).origin).replace(/\/+$/, '')

/** A redirect URI a code may go back to: a loopback one (any port and path) or Claude's callback. */
export function allowedRedirect(uri: unknown) {
  let url: URL
  try { url = new URL(String(uri)) } catch { return false }
  if (url.hash || url.username || url.password) return false
  if (url.protocol === 'http:') return ['localhost', '127.0.0.1', '[::1]'].includes(url.hostname)
  return CALLBACKS.includes(url.origin + url.pathname)
}

/** Who the consent page says is asking, from where its code goes. */
export const redirectLabel = (uri: string) => new URL(uri).protocol === 'http:' ? 'local' : 'claude'

type Grant = { token: string, challenge: string, redirect: string, expiresAt?: string, until: number }

const key = () => {
  if (!process.env.PARSE_MASTER_KEY) throw new Error('PARSE_MASTER_KEY is not set')
  return createHash('sha256').update(`finbites-oauth-code:${process.env.PARSE_MASTER_KEY}`).digest()
}

/** A grant → its authorization code. */
export function sealCode(g: Omit<Grant, 'until'>, now = Date.now()) {
  const iv = randomBytes(12)
  const cipher = createCipheriv('aes-256-gcm', key(), iv)
  const body = Buffer.concat([cipher.update(JSON.stringify({ ...g, until: now + CODE_SECONDS * 1000 })), cipher.final()])
  return Buffer.concat([iv, cipher.getAuthTag(), body]).toString('base64url')
}

/** An authorization code → its grant, or null when it's forged, damaged or expired. */
export function openCode(code: unknown, now = Date.now()): Grant | null {
  try {
    const raw = Buffer.from(String(code), 'base64url')
    const decipher = createDecipheriv('aes-256-gcm', key(), raw.subarray(0, 12))
    decipher.setAuthTag(raw.subarray(12, 28))
    const g = JSON.parse(Buffer.concat([decipher.update(raw.subarray(28)), decipher.final()]).toString()) as Grant
    return g.until > now ? g : null
  } catch {
    return null
  }
}

/** PKCE S256: the verifier the client kept hashes to the challenge it sent first. */
export const pkceMatches = (verifier: unknown, challenge: string) =>
  typeof verifier === 'string' && /^[\w.~-]{43,128}$/.test(verifier) && createHash('sha256').update(verifier).digest('base64url') === challenge

/** An OAuth error answer (RFC 6749 §5.2), which clients read instead of an HTTP error's message. */
export function oauthError(event: H3Event, error: string, description?: string, status = 400) {
  setResponseStatus(event, status)
  return { error, ...(description && { error_description: description }) }
}
