import { mkdir, readFile, rename, writeFile } from 'node:fs/promises'
import { dirname } from 'node:path'
import { createError } from 'h3'

// Sign in with ChatGPT, for the lite image: AI requests then use the user's ChatGPT plan.
// Flow and rules: developers.openai.com/siwc/token-sharing-open-source. OpenAI wants these tokens kept
// out of browser storage, so unlike the rest of lite they stay in this container, in .data/chatgpt.json
// (mount a volume on /app/.data to keep them across new containers). The browser only sees the status.
// ponytail: one ChatGPT account per container; keep a list of registrations if people need to switch.
const ISSUER = process.env.SIWC_ISSUER || 'https://auth.openai.com' // tests point both at a fake
export const CHATGPT_API = process.env.SIWC_API || 'https://api.openai.com/v1'
const FILE = `${process.env.FB_DATA_DIR || '.data'}/chatgpt.json`
const PLAN = 'chatgpt.tokens.use.direct'
const SCOPE = `openid profile email offline_access resource.invoke ${PLAN}`

type Saved = {
  hostId: string, clientId?: string, sub?: string, email?: string,
  idToken?: string, accessToken?: string, refreshToken?: string, expiresAt?: number, scopes?: string[]
}

let saved: Saved | undefined
async function load(): Promise<Saved> {
  saved ??= await readFile(FILE, 'utf8').then(JSON.parse).catch(() => ({ hostId: `urn:uuid:${crypto.randomUUID()}` }))
  return saved!
}
async function save(s: Saved) {
  saved = s
  await mkdir(dirname(FILE), { recursive: true })
  await writeFile(`${FILE}.tmp`, JSON.stringify(s), { mode: 0o600 })
  await rename(`${FILE}.tmp`, FILE)
}

/**
 * The port, when the app is open on this machine. The sign-in returns to 127.0.0.1, and a page on another
 * site that resolves to this machine (DNS rebinding) must not spend the plan.
 */
export function loopback(host: string) {
  const m = /^(?:localhost|127\.0\.0\.1|\[::1\])(?::(\d+))?$/.exec(host)
  if (!m) throw createError({ statusCode: 403, statusMessage: 'ChatGPT solo funciona con la app abierta en este ordenador (http://localhost:…)' })
  return m[1] || '80'
}

const b64url = (b: ArrayBuffer | Uint8Array) => Buffer.from(b as Uint8Array).toString('base64url')
const random = () => b64url(crypto.getRandomValues(new Uint8Array(32)))
const pending = new Map<string, { nonce: string, verifier: string, redirectUri: string, clientId?: string, back: string, at: number }>()

/** Where to send the browser to sign in. `fresh` registers anew (another account) instead of reusing the saved client. */
export async function chatgptLoginUrl(host: string, fresh = false) {
  const port = loopback(host)
  const s = await load()
  await save(s) // the host id is kept from before the first sign-in
  const clientId = fresh ? undefined : s.clientId
  const state = random(), nonce = random(), verifier = random()
  const redirectUri = `http://127.0.0.1:${port}/auth/callback`
  for (const [k, p] of pending) if (Date.now() - p.at > 600_000) pending.delete(k)
  pending.set(state, { nonce, verifier, redirectUri, clientId, back: `http://${host}`, at: Date.now() })
  const q = new URLSearchParams({
    client_id: clientId || 'dynamic_agent_client',
    ...(!clientId && { agent_name_hint: 'financeBites' }),
    ext_agent_host_id: s.hostId,
    ...(clientId && s.email && { login_hint: s.email }),
    ...(clientId && s.idToken && { id_token_hint: s.idToken }),
    response_type: 'code',
    redirect_uri: redirectUri,
    scope: SCOPE,
    resource: CHATGPT_API,
    state,
    nonce,
    code_challenge_method: 'S256',
    code_challenge: b64url(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(verifier)))
  })
  return `${ISSUER}/api/accounts/authorize?${q}`
}

let discovery: Promise<{ jwks_uri: string, revocation_endpoint?: string }> | undefined
const oidc = () => discovery ??= fetch(`${ISSUER}/.well-known/openid-configuration`)
  .then(r => r.ok ? r.json() : Promise.reject(new Error(`openid-configuration ${r.status}`)))
  .catch((e) => { discovery = undefined; throw e })

async function verifyIdToken(token: unknown, clientId: string, nonce: string) {
  const [h, p, sig] = String(token || '').split('.')
  if (!sig) throw new Error('ChatGPT no devolvió un ID token')
  const header = JSON.parse(Buffer.from(h!, 'base64url').toString())
  const claims = JSON.parse(Buffer.from(p!, 'base64url').toString())
  const { keys } = await (await fetch((await oidc()).jwks_uri)).json() as { keys: (JsonWebKey & { kid?: string })[] }
  const jwk = keys.find(k => k.kid === header.kid)
  if (header.alg !== 'RS256' || !jwk) throw new Error('ID token firmado con una clave desconocida')
  const key = await crypto.subtle.importKey('jwk', jwk, { name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256' }, false, ['verify'])
  const signed = await crypto.subtle.verify('RSASSA-PKCS1-v1_5', key, Buffer.from(sig, 'base64url'), new TextEncoder().encode(`${h}.${p}`))
  if (!signed || claims.iss !== ISSUER || ![claims.aud].flat().includes(clientId) || claims.exp * 1000 < Date.now() || claims.nonce !== nonce) {
    throw new Error('El ID token de ChatGPT no es válido')
  }
  return claims as { sub: string, email?: string }
}

const token = (body: Record<string, string>) => fetch(`${ISSUER}/api/accounts/oauth/token`, { method: 'POST', body: new URLSearchParams(body) })

/** Finish the sign-in at /auth/callback; returns where to send the browser (Ajustes, with ?chatgpt=new|ok|noplan|denied|error). */
export async function chatgptCallback(q: Record<string, unknown>): Promise<string> {
  const p = pending.get(String(q.state))
  if (!p) throw createError({ statusCode: 400, statusMessage: 'El inicio de sesión caducó: vuelve a intentarlo' })
  pending.delete(String(q.state))
  const back = (result: string, why?: string) => `${p.back}/ajustes?chatgpt=${result}${why ? `&why=${encodeURIComponent(why)}` : ''}`
  if (q.error) return back(q.error === 'access_denied' ? 'denied' : 'error', String(q.error))
  // A new registration gets its client id here; a returning one keeps the saved id.
  const issued = q.client_id ? String(q.client_id) : undefined
  if (p.clientId && issued && issued !== p.clientId) return back('error', 'ChatGPT devolvió otro cliente')
  const clientId = p.clientId || issued
  if (!clientId || clientId === 'dynamic_agent_client') return back('error', 'Registro incompleto')
  try {
    const res = await token({ grant_type: 'authorization_code', client_id: clientId, code: String(q.code), code_verifier: p.verifier, redirect_uri: p.redirectUri, resource: CHATGPT_API })
    const t = await res.json().catch(() => ({})) as any
    if (!res.ok) return back('error', `ChatGPT respondió ${res.status}${t.error ? `: ${t.error.code || t.error}` : ''}`)
    const claims = await verifyIdToken(t.id_token, clientId, p.nonce)
    const s = await load()
    if (p.clientId && s.sub && claims.sub !== s.sub) return back('error', 'Es otra cuenta de ChatGPT: usa «Otra cuenta»')
    const scopes = String(t.scope ?? q.scope ?? '').split(/[ +]/).filter(Boolean)
    await save({
      hostId: s.hostId, clientId, sub: claims.sub, email: claims.email, idToken: t.id_token,
      accessToken: t.access_token, refreshToken: t.refresh_token, expiresAt: Date.now() + (t.expires_in || 3600) * 1000, scopes
    })
    return back(!scopes.includes(PLAN) ? 'noplan' : p.clientId ? 'ok' : 'new')
  } catch (e: any) {
    console.error('[chatgpt] sign-in', e)
    return back('error', e?.message)
  }
}

// Refresh-token errors that mean: sign in again.
const DEAD = ['invalid_grant', 'invalid_refresh_token', 'token_expired', 'refresh_token_expired', 'refresh_token_invalidated', 'refresh_token_reused']
let refreshing: Promise<string> | undefined

/** A live access token for the user's ChatGPT plan, refreshed near expiry. */
export async function chatgptToken(): Promise<string> {
  const s = await load()
  if (!s.refreshToken) throw createError({ statusCode: 401, statusMessage: 'Conecta tu cuenta de ChatGPT en Ajustes' })
  if (!s.scopes?.includes(PLAN)) throw createError({ statusCode: 403, statusMessage: 'Tu cuenta de ChatGPT no deja usar tu plan aquí: vuelve a conectar en Ajustes y acéptalo' })
  if (s.accessToken && Date.now() < (s.expiresAt || 0) - 120_000) return s.accessToken
  // One refresh at a time: the refresh token rotates, so a second one in flight would be refused.
  return refreshing ??= (async () => {
    const res = await token({ grant_type: 'refresh_token', client_id: s.clientId!, refresh_token: s.refreshToken!, resource: CHATGPT_API }).catch(() => undefined)
    const t = await res?.json().catch(() => ({})) as any
    if (!res?.ok) {
      if (DEAD.includes(t?.error?.code || t?.error)) {
        await save({ ...s, accessToken: undefined, refreshToken: undefined })
        throw createError({ statusCode: 401, statusMessage: 'Tu sesión de ChatGPT caducó: vuelve a conectar en Ajustes' })
      }
      throw createError({ statusCode: 502, statusMessage: 'No se pudo renovar la sesión de ChatGPT' }) // keep the tokens: may pass
    }
    await save({
      ...s, accessToken: t.access_token, refreshToken: t.refresh_token || s.refreshToken, idToken: t.id_token || s.idToken,
      expiresAt: Date.now() + (t.expires_in || 3600) * 1000, scopes: t.scope ? String(t.scope).split(' ') : s.scopes
    })
    return t.access_token as string
  })().finally(() => { refreshing = undefined })
}

export async function chatgptStatus() {
  const s = await load()
  return { connected: Boolean(s.refreshToken), plan: Boolean(s.scopes?.includes(PLAN)), email: s.email, registered: Boolean(s.clientId) }
}

/** Sign out: revoke the session at OpenAI, drop the tokens, keep the registration for the next sign-in. */
export async function chatgptLogout() {
  const s = await load()
  let revoked = true
  if (s.refreshToken) {
    // ponytail: one try; the user is told when it isn't confirmed (they can disconnect the app in ChatGPT).
    const url = await oidc().then(c => c.revocation_endpoint, () => undefined)
    revoked = Boolean(url) && await fetch(url!, { method: 'POST', body: new URLSearchParams({ token: s.refreshToken, token_type_hint: 'refresh_token', client_id: s.clientId! }) }).then(r => r.ok, () => false)
  }
  await save({ hostId: s.hostId, clientId: s.clientId, sub: s.sub, email: s.email })
  return { revoked }
}
