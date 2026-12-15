import { afterAll, expect, test } from 'bun:test'
import { mkdtemp, stat } from 'node:fs/promises'
import { tmpdir } from 'node:os'

// Sign in with ChatGPT against a fake OpenAI: authorize URL, code exchange, ID token check, token file,
// refresh, sign-out. The real flow needs a ChatGPT account, so this is what CI can check.
const SCOPE = 'openid profile email offline_access resource.invoke chatgpt.tokens.use.direct'
const { publicKey, privateKey } = await crypto.subtle.generateKey(
  { name: 'RSASSA-PKCS1-v1_5', modulusLength: 2048, publicExponent: new Uint8Array([1, 0, 1]), hash: 'SHA-256' }, true, ['sign', 'verify'])
const jwk = { ...await crypto.subtle.exportKey('jwk', publicKey), kid: 'k1', alg: 'RS256' }
const b64 = (o: unknown) => Buffer.from(JSON.stringify(o)).toString('base64url')
async function idToken(claims: object) {
  const data = `${b64({ alg: 'RS256', kid: 'k1' })}.${b64(claims)}`
  return `${data}.${Buffer.from(await crypto.subtle.sign('RSASSA-PKCS1-v1_5', privateKey, new TextEncoder().encode(data))).toString('base64url')}`
}

let nonce = '' // the nonce the next ID token carries
let refresh: 'ok' | 'dead' = 'ok'
const posts: Record<string, string>[] = []
const issuer = Bun.serve({
  port: 0,
  async fetch(req) {
    const url = new URL(req.url)
    const base = `http://localhost:${issuer.port}`
    if (url.pathname === '/.well-known/openid-configuration') return Response.json({ jwks_uri: `${base}/jwks`, revocation_endpoint: `${base}/revoke` })
    if (url.pathname === '/jwks') return Response.json({ keys: [jwk] })
    const form = Object.fromEntries(new URLSearchParams(await req.text()))
    posts.push({ path: url.pathname, ...form })
    if (url.pathname === '/revoke') return new Response(null)
    if (form.grant_type === 'refresh_token') {
      return refresh === 'dead' ? Response.json({ error: 'invalid_grant' }, { status: 400 }) : Response.json({ access_token: 'a2', refresh_token: 'r2', expires_in: 3600, scope: SCOPE })
    }
    const claims = { iss: base, aud: form.client_id, sub: 'user-1', email: 'u@example.com', exp: Date.now() / 1000 + 600, nonce }
    return Response.json({ id_token: await idToken(claims), access_token: 'a1', refresh_token: 'r1', expires_in: 60, scope: SCOPE })
  }
})
afterAll(() => issuer.stop())
process.env.SIWC_ISSUER = `http://localhost:${issuer.port}`
process.env.FB_DATA_DIR = await mkdtemp(`${tmpdir()}/fb-chatgpt-`)
const c = await import('../server/utils/chatgpt')

async function signIn(host = 'localhost:3000') {
  const q = new URL(await c.chatgptLoginUrl(host)).searchParams
  nonce = q.get('nonce')!
  return { q, back: await c.chatgptCallback({ state: q.get('state'), code: 'c1', client_id: 'oaiapp_1' }) }
}

test('sign in: registers, checks the ID token, keeps the tokens in a private file, refreshes, signs out', async () => {
  expect(() => c.loopback('evil.example:3000')).toThrow()
  const { q, back } = await signIn()
  expect(q.get('client_id')).toBe('dynamic_agent_client')
  expect(q.get('agent_name_hint')).toBe('financeBites')
  expect(q.get('ext_agent_host_id')).toStartWith('urn:uuid:')
  expect(q.get('redirect_uri')).toBe('http://127.0.0.1:3000/auth/callback')
  expect(q.get('scope')).toBe(SCOPE)
  expect(q.get('resource')).toBe('https://api.openai.com/v1')
  expect(back).toBe('http://localhost:3000/ajustes?chatgpt=new')

  const exchange = posts.at(-1)!
  expect(exchange).toMatchObject({ grant_type: 'authorization_code', client_id: 'oaiapp_1', code: 'c1', redirect_uri: 'http://127.0.0.1:3000/auth/callback', resource: 'https://api.openai.com/v1' })
  const challenge = Buffer.from(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(exchange.code_verifier))).toString('base64url')
  expect(challenge).toBe(q.get('code_challenge')!)
  expect(await c.chatgptStatus()).toEqual({ connected: true, plan: true, email: 'u@example.com', registered: true })
  expect((await stat(`${process.env.FB_DATA_DIR}/chatgpt.json`)).mode & 0o777).toBe(0o600)

  // expires_in 60 is inside the 2-minute margin: refreshed, once for two callers at the same time.
  expect(await Promise.all([c.chatgptToken(), c.chatgptToken()])).toEqual(['a2', 'a2'])
  expect(posts.filter(p => p.grant_type === 'refresh_token')).toHaveLength(1)

  expect(await c.chatgptLogout()).toEqual({ revoked: true })
  expect(posts.at(-1)).toMatchObject({ path: '/revoke', token: 'r2', token_type_hint: 'refresh_token', client_id: 'oaiapp_1' })
  await expect(c.chatgptToken()).rejects.toMatchObject({ statusCode: 401 })

  // The next sign-in reuses the registration and host id; only the port may differ.
  const again = new URL(await c.chatgptLoginUrl('127.0.0.1:3001')).searchParams
  expect(again.get('client_id')).toBe('oaiapp_1')
  expect(again.get('agent_name_hint')).toBeNull()
  expect(again.get('login_hint')).toBe('u@example.com')
  expect(again.get('ext_agent_host_id')).toBe(q.get('ext_agent_host_id'))
  expect(again.get('redirect_uri')).toBe('http://127.0.0.1:3001/auth/callback')
})

test('an ID token for another sign-in attempt is refused, and a state works once', async () => {
  const q = new URL(await c.chatgptLoginUrl('localhost:3000')).searchParams
  nonce = 'another-attempt'
  expect(await c.chatgptCallback({ state: q.get('state'), code: 'c2' })).toBe(`http://localhost:3000/ajustes?chatgpt=error&why=${encodeURIComponent('El ID token de ChatGPT no es válido')}`)
  await expect(c.chatgptCallback({ state: q.get('state'), code: 'c2' })).rejects.toMatchObject({ statusCode: 400 })
})

test('a dead refresh token means signing in again', async () => {
  expect((await signIn()).back).toBe('http://localhost:3000/ajustes?chatgpt=ok')
  refresh = 'dead'
  await expect(c.chatgptToken()).rejects.toMatchObject({ statusCode: 401, statusMessage: 'Tu sesión de ChatGPT caducó: vuelve a conectar en Ajustes' })
  expect((await c.chatgptStatus()).connected).toBe(false)
})
