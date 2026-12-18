import { createError } from 'h3'
import { toAccount } from './accounts'
import { fromTrEvents, fromTrPositions, type TrEvent, type TrPosition } from '../../shared/utils/tradeRepublic'

// Trade Republic through the pytr sidecar (traderepublic/server.py): unofficial, read-only. A user logs in with their
// phone and PIN and approves it in TR's app; the sidecar keeps the session cookies (about a day), never the PIN. The
// connection is a `BankConnection` with provider `traderepublic`, synced by banking.ts sync() like a bank's: its
// portfolio (an Account of type brokerage) gets the positions and the securities events. TR's cash account comes
// through Enable Banking, so nothing here reads cash.

const DAY = 86_400_000
const day = (ms = Date.now()) => new Date(ms).toISOString().slice(0, 10)
const owner = (userId: string) => ({ __type: 'Pointer', className: '_User', objectId: userId })
const acl = (userId: string) => ({ [userId]: { read: true, write: true } })

export const trConfigured = () => Boolean(process.env.TR_SIDECAR_URL && process.env.TR_SIDECAR_SECRET)

export class TrError extends Error {
  constructor(public status: number, message: string) { super(message) }
  /** The TR session is over: only the user logging in again helps. */
  get expired() { return this.status === 401 }
}

/** One request to the sidecar, as the user (their id names their cookie file there). */
async function call<T>(path: string, body: Record<string, unknown>, timeout = 60_000): Promise<T> {
  if (!trConfigured()) throw createError({ statusCode: 503, statusMessage: 'Trade Republic no está activado en este servidor' })
  const res = await fetch(`${process.env.TR_SIDECAR_URL!.replace(/\/+$/, '')}${path}`, {
    method: 'POST',
    headers: { 'authorization': `Bearer ${process.env.TR_SIDECAR_SECRET}`, 'content-type': 'application/json' },
    body: JSON.stringify(body),
    signal: AbortSignal.timeout(timeout)
  }).catch(() => { throw new TrError(502, 'El conector de Trade Republic no responde') })
  const data = await res.json().catch(() => ({})) as any
  if (!res.ok) throw new TrError(res.status, String(data?.error || `El conector de Trade Republic respondió ${res.status}`))
  return data as T
}

/** A phone as people write it → +<country><number>; a bare 9-digit number is taken as Spanish. */
export function trPhone(s: string) {
  let p = String(s || '').replace(/[\s().-]/g, '')
  if (p.startsWith('00')) p = `+${p.slice(2)}`
  if (/^\d{9}$/.test(p)) p = `+34${p}`
  return /^\+\d{8,15}$/.test(p) ? p : null
}

/** Start logging in: TR asks for approval in its app (or, for some, a code from an authenticator). */
export async function trLoginStart(userId: string, phone: string, pin: string) {
  const r = await call<{ countdown: number, authenticator: boolean }>('/login/start', { user: userId, phone, pin }, 30_000)
    .catch((e) => { throw createError({ statusCode: e instanceof TrError && e.status < 500 ? 400 : 502, statusMessage: e.message }) })
  return { countdown: r.countdown, authenticator: r.authenticator }
}

/**
 * Finish logging in (waits up to 2 minutes for the approval in TR's app), then the connection: the user's one
 * reactivated, or a new one with its portfolio. Its first sync starts in the background. → the connection's id.
 */
export async function trLoginComplete(userId: string, code?: string) {
  await call('/login/complete', { user: userId, ...(code && { code }) }, 150_000)
    .catch((e) => { throw createError({ statusCode: e instanceof TrError && e.status < 500 ? 400 : 502, statusMessage: e.message }) })
  const now = { __type: 'Date', iso: new Date().toISOString() }
  const live = { status: 'active', failures: 0, lastError: null, nextSyncAt: now }
  const [old] = await ownedAll('BankConnection', userId, { provider: 'traderepublic' })
  let id: string
  if (old) {
    id = old.objectId
    await parseRequest(`/classes/BankConnection/${id}`, { method: 'PUT', master: true, body: live })
  } else {
    id = (await parseRequest<{ objectId: string }>('/classes/BankConnection', {
      master: true,
      body: { ...live, provider: 'traderepublic', institution: { name: 'Trade Republic', country: 'DE' }, runs: [], owner: owner(userId), ACL: acl(userId) }
    })).objectId
  }
  const [portfolio] = await ownedAll('Account', userId, { connection: id, type: 'brokerage' }, 'objectId')
  if (!portfolio) await newPortfolio(userId, { provider: 'traderepublic', name: 'Trade Republic', connection: id, institution: { name: 'Trade Republic' } })
  sync(userId, id)?.catch(e => console.warn(`[traderepublic] first sync: ${e?.message || e}`))
  return id
}

/** Forget the user's TR session (disconnecting, deleting the account). */
export const trLogout = (userId: string) => call('/logout', { user: userId }, 15_000)

/**
 * A TR connection's sync (banking.ts sync() calls it): for its portfolio, the positions (replacing the stored ones)
 * and the securities events since 10 days before the last read (all of them the first time), then its value. A TR
 * that answers with no positions while some are stored, and no sale explains it, leaves them as they were.
 */
export async function syncTradeRepublic(userId: string, connection: string, run: { at: string, inserted: number, updated: number, removed: number }) {
  const accounts = await ownedAll('Account', userId, { connection, type: 'brokerage', archived: { $ne: true } })
  if (!accounts.length) throw new Error('No hay cartera de Trade Republic: vuelve a conectarla desde Inversiones')
  for (const a of accounts) {
    const done = await withLock(`account:${a.objectId}`, 10 * 60_000, async () => {
      const from = a.syncedAt ? day(Date.parse(a.syncedAt) - 10 * DAY) : undefined
      const { positions } = await call<{ positions: TrPosition[] }>('/portfolio', { user: userId }, 120_000)
      const { events } = await call<{ events: TrEvent[] }>('/timeline', { user: userId, ...(from && { since: from }) }, 300_000)
      const incoming = fromTrEvents(events)
      const holdings = fromTrPositions(positions, run.at)
      const stored = await ownedAll('Holding', userId, { account: a.objectId }, 'isin,asOf')
      const soldAll = stored.every(o => incoming.some(t => t.kind === 'sell' && t.isin === o.isin && t.bookingDate >= o.asOf))
      if (holdings.length || soldAll) await replaceHoldings(userId, a.objectId, holdings)
      else console.warn(`[traderepublic] ${a.objectId}: no positions from TR, keeping the ${stored.length} stored`)
      const first = incoming.reduce((d, t) => t.bookingDate < d ? t.bookingDate : d, day())
      const n = await saveIncoming(userId, a.objectId, incoming, from || first, { source: 'bank' })
      run.inserted += n.inserted
      run.updated += n.updated
      run.removed += n.removed
      await parseRequest(`/classes/Account/${a.objectId}`, { method: 'PUT', master: true, body: { syncedAt: run.at } })
      await revalue(userId, toAccount(a), { yahoo: true })
    })
    if (done === null) throw new Error('La cartera se está actualizando: se leerá en la próxima')
  }
}
