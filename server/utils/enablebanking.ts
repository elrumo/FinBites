import { createSign } from 'node:crypto'
import type { EbAccount, EbBalance, EbTransaction } from '../../shared/utils/enableBanking'

// Enable Banking's API (https://enablebanking.com/docs/api/reference/): read-only account information under PSD2.
// Every call carries a JWT signed with the application's private key (RS256, kid = application id, at most 1 h).
// Nothing here can move money: there are no payment calls in this file, on purpose.

export type EbApp = { appId: string, key: string }
const base = () => (process.env.ENABLE_BANKING_URL || 'https://api.enablebanking.com').replace(/\/+$/, '')
const b64url = (v: object) => Buffer.from(JSON.stringify(v)).toString('base64url')

/** The JWT for one request (valid 1 h). */
export function ebJwt(app: EbApp, now = Date.now()) {
  const iat = Math.floor(now / 1000)
  const head = `${b64url({ typ: 'JWT', alg: 'RS256', kid: app.appId })}.${b64url({ iss: 'enablebanking.com', aud: 'api.enablebanking.com', iat, exp: iat + 3600 })}`
  return `${head}.${createSign('RSA-SHA256').update(head).sign(app.key).toString('base64url')}`
}

export class EbError extends Error {
  constructor(public status: number, message: string, public code?: string) { super(message) }
  /** The bank's consent is over (expired, revoked, the session closed): only the user authorising again helps. */
  get expired() { return this.status === 401 || this.status === 403 || /EXPIRED|REVOKED|CLOSED|INVALID_SESSION|SESSION/i.test(this.code || '') }
}

/** The user's browser, when they asked for this (PSD2 "PSU present": banks don't count it in the 4 reads a day). */
export type Psu = { ip: string, userAgent: string }

async function eb<T>(app: EbApp, path: string, o: { method?: string, body?: object, psu?: Psu } = {}): Promise<T> {
  const headers: Record<string, string> = { 'Authorization': `Bearer ${ebJwt(app)}`, 'Accept': 'application/json' }
  if (o.body) headers['Content-Type'] = 'application/json'
  if (o.psu) Object.assign(headers, { 'Psu-Ip-Address': o.psu.ip, 'Psu-User-Agent': o.psu.userAgent.slice(0, 300) })
  const res = await fetch(base() + path, { method: o.method || (o.body ? 'POST' : 'GET'), headers, body: o.body && JSON.stringify(o.body), signal: AbortSignal.timeout(60_000) })
    .catch((e) => { throw new EbError(502, `No se pudo conectar con Enable Banking (${(e as Error).message})`) })
  const data = await res.json().catch(() => ({})) as any
  if (!res.ok) throw new EbError(res.status, String(data.message || data.error || data.detail || `Enable Banking respondió ${res.status}`).slice(0, 300), data.code || data.error)
  return data as T
}

export type EbAspsp = { name: string, country: string, logo?: string, beta?: boolean, psu_types?: string[], maximum_consent_validity?: number }

// ponytail: per-process memo of a day; the list is the same for every user of an app.
const aspsps = new Map<string, { at: number, list: Promise<EbAspsp[]> }>()
/** The banks of a country this application can reach. */
export function ebAspsps(app: EbApp, country: string) {
  const k = `${app.appId}:${country}`
  const hit = aspsps.get(k)
  if (hit && Date.now() - hit.at < 86_400_000) return hit.list
  const list = eb<{ aspsps: EbAspsp[] }>(app, `/aspsps?country=${encodeURIComponent(country)}`).then(r => r.aspsps || [])
  aspsps.set(k, { at: Date.now(), list })
  list.catch(() => aspsps.delete(k))
  return list
}

/** Start authorising at a bank → the URL to send the user to. */
export const ebStartAuth = (app: EbApp, b: { aspsp: { name: string, country: string }, state: string, redirectUrl: string, validUntil: string, psuType: 'personal' | 'business' }) =>
  eb<{ url: string, authorization_id: string }>(app, '/auth', { body: { access: { valid_until: b.validUntil }, aspsp: b.aspsp, state: b.state, redirect_url: b.redirectUrl, psu_type: b.psuType } })

export type EbSession = { session_id: string, accounts: EbAccount[], access?: { valid_until?: string }, aspsp?: { name: string, country: string } }
/** The code the bank sent back → a session with the accounts the user shared. */
export const ebCreateSession = (app: EbApp, code: string) => eb<EbSession>(app, '/sessions', { body: { code } })
export const ebGetSession = (app: EbApp, id: string) => eb<{ status: string, accounts?: string[], access?: { valid_until?: string } }>(app, `/sessions/${encodeURIComponent(id)}`)
/** End a session: the bank's consent is closed where the bank allows it. */
export const ebDeleteSession = (app: EbApp, id: string) => eb(app, `/sessions/${encodeURIComponent(id)}`, { method: 'DELETE' })
export const ebBalances = (app: EbApp, uid: string, psu?: Psu) => eb<{ balances: EbBalance[] }>(app, `/accounts/${encodeURIComponent(uid)}/balances`, { psu }).then(r => r.balances || [])

/**
 * An account's movements since `from` (YYYY-MM-DD), or as far back as the bank goes without it (strategy=longest),
 * every page of them (continuation_key).
 */
export async function ebTransactions(app: EbApp, uid: string, o: { from?: string, psu?: Psu }) {
  const out: EbTransaction[] = []
  let key: string | undefined
  for (let page = 0; page < 200; page++) {
    const q = new URLSearchParams(o.from ? { date_from: o.from } : { strategy: 'longest' })
    if (key) q.set('continuation_key', key)
    const r = await eb<{ transactions?: EbTransaction[], continuation_key?: string | null }>(app, `/accounts/${encodeURIComponent(uid)}/transactions?${q}`, { psu: o.psu })
    out.push(...(r.transactions || []))
    key = r.continuation_key || undefined
    if (!key) return out
  }
  throw new EbError(502, 'El banco devolvió demasiadas páginas de movimientos')
}
