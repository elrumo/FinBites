import { createHash, createPrivateKey, randomBytes } from 'node:crypto'
import { createError, getHeader, getRequestURL, type H3Event } from 'h3'
import { cardLike, fromEbAccount, fromEbBalances, fromEbTransactions } from '../../shared/utils/enableBanking'
import { owes } from '../../shared/utils/money'
import { ebAspsps, ebBalances, ebCreateSession, ebDeleteSession, ebStartAuth, ebTransactions, EbError, type EbApp, type Psu } from './enablebanking'

// Bank connections through Enable Banking. A `BankConnection` is one consent at one bank: its session id (sealed:
// with the app's key it reads the accounts) and the accounts the user shared, each an `Account` with
// `connection` = its id. Connecting: connect() → the bank → /banking/callback → finishConnect(). Then sync() every
// 6 h (PSD2 lets an app read 4 times a day without the user there) and whenever the user asks. A Trade Republic login
// (tradeRepublic.ts, provider `traderepublic`) is a connection too, synced the same way but read through its sidecar.

const DAY = 86_400_000
const SYNC_EVERY = 6 * 3_600_000
const owner = (userId: string) => ({ __type: 'Pointer', className: '_User', objectId: userId })
const acl = (userId: string) => ({ [userId]: { read: true, write: true } })
const hash = (s: string) => createHash('sha256').update(s).digest('hex')
const day = (ms = Date.now()) => new Date(ms).toISOString().slice(0, 10)
const message = (e: unknown) => String((e as any)?.statusMessage || (e as any)?.message || e).slice(0, 300)

// --- Which Enable Banking application ---

/** A private key and app id, checked: the PEM must be an RSA private key. */
export function readApp(body: any): EbApp {
  const appId = String(body?.appId || '').trim()
  const key = String(body?.key || '').trim()
  if (!/^[\w-]{8,64}$/.test(appId)) throw createError({ statusCode: 400, statusMessage: 'El Application ID de Enable Banking no es válido' })
  try {
    if (createPrivateKey(key).asymmetricKeyType !== 'rsa') throw new Error()
  } catch {
    throw createError({ statusCode: 400, statusMessage: 'La clave debe ser la clave privada RSA (.pem) de la aplicación' })
  }
  return { appId, key }
}

/** The user's own application (Cuenta), sealed in a master-key-only object. */
const ownApp = async (userId: string) => (await ownedAll('BankingApp', userId))[0] as { objectId: string, appId: string, key: string } | undefined

export async function saveOwnApp(userId: string, app: EbApp) {
  const old = await ownApp(userId)
  const body = { appId: app.appId, key: seal(app.key) }
  if (old) await parseRequest(`/classes/BankingApp/${old.objectId}`, { method: 'PUT', master: true, body })
  else await parseRequest('/classes/BankingApp', { master: true, body: { ...body, owner: owner(userId), ACL: {} } })
}
export async function dropOwnApp(userId: string) {
  const old = await ownApp(userId)
  if (old) await parseRequest(`/classes/BankingApp/${old.objectId}`, { method: 'DELETE', master: true })
}

/** The application new connections go through: the user's own, else the server's; null when there's neither. */
export async function bankingApp(userId: string, appId?: string): Promise<EbApp | null> {
  const own = await ownApp(userId)
  const server = (await settings()).banking
  for (const a of [own, server]) if (a && (!appId || a.appId === appId)) return { appId: a.appId, key: unseal(a.key) }
  return null
}

/** What the Cuenta page may show: never a key. */
export async function bankingAppInfo(userId: string) {
  const own = await ownApp(userId)
  return { own: own ? { appId: own.appId } : null, server: Boolean((await settings()).banking) }
}

const requireApp = async (userId: string, appId?: string) => {
  const app = await bankingApp(userId, appId)
  if (app) return app
  throw createError({
    statusCode: appId ? 409 : 400,
    statusMessage: appId ? 'La aplicación de Enable Banking con la que conectaste este banco ya no está configurada: conéctalo de nuevo' : 'Conectar bancos no está configurado en este servidor'
  })
}

export const institutions = async (userId: string, country: string) => {
  if (!/^[A-Z]{2}$/.test(country)) throw createError({ statusCode: 400, statusMessage: 'País no válido' })
  return (await ebAspsps(await requireApp(userId), country)).map(a => ({ name: a.name, country: a.country, logo: a.logo, beta: Boolean(a.beta) }))
}

// --- Connections ---

export type Connection = {
  id: string, provider: string, status: 'active' | 'error' | 'expired'
  institution: { name: string, country: string, logo?: string }
  validUntil?: string, lastSyncAt?: string, nextSyncAt?: string, lastError?: string, runs: Run[]
}
type Run = { at: string, ok: boolean, inserted: number, updated: number, removed: number, error?: string }

const toConnection = (o: any): Connection => ({
  id: o.objectId, provider: o.provider, status: o.status, institution: o.institution, validUntil: o.validUntil?.iso,
  lastSyncAt: o.lastSyncAt?.iso, nextSyncAt: o.nextSyncAt?.iso, lastError: o.lastError || undefined, runs: o.runs || []
})
const date = (ms: number) => ({ __type: 'Date', iso: new Date(ms).toISOString() })

export const listConnections = async (userId: string) =>
  (await ownedAll('BankConnection', userId, { status: { $ne: 'pending' } }, undefined, 'createdAt')).map(toConnection)

/** Where the bank sends the user back: APP_URL's, else this request's own address. Must be in the app's allowed redirect URLs. */
const callbackUrl = (event: H3Event) =>
  `${(process.env.APP_URL || getRequestURL(event, { xForwardedHost: true, xForwardedProto: true }).origin).replace(/\/+$/, '')}/banking/callback`

/**
 * Start a connection (or a new consent for `reauthOf`): a pending BankConnection keeps the hash of the `state` the
 * bank sends back, for 15 min, bound to this user. Returns the bank's URL.
 */
export async function connect(event: H3Event, userId: string, aspsp: { name: string, country: string }, reauthOf?: string) {
  const app = await requireApp(userId, reauthOf && (await ownedObject('BankConnection', userId, reauthOf, 'Conexión no encontrada')).appId)
  const bank = (await ebAspsps(app, aspsp.country)).find(a => a.name === aspsp.name)
  if (!bank) throw createError({ statusCode: 400, statusMessage: 'Ese banco no está disponible' })
  const state = randomBytes(24).toString('base64url')
  // The longest consent the bank gives, up to PSD2's 180 days.
  const validUntil = Date.now() + Math.min(180 * DAY, (bank.maximum_consent_validity || 90 * 86_400) * 1000)
  await parseRequest('/classes/BankConnection', {
    master: true,
    body: {
      provider: 'enablebanking', status: 'pending', appId: app.appId, institution: { name: bank.name, country: bank.country, logo: bank.logo },
      stateHash: hash(state), stateUntil: date(Date.now() + 15 * 60_000), reauthOf: reauthOf || null, runs: [],
      owner: owner(userId), ACL: acl(userId)
    }
  })
  const psuType = bank.psu_types?.includes('personal') || !bank.psu_types?.length ? 'personal' : 'business'
  const { url } = await ebStartAuth(app, { aspsp: { name: bank.name, country: bank.country }, state, redirectUrl: callbackUrl(event), validUntil: new Date(validUntil).toISOString(), psuType })
  return url
}

/** The bank sent the user back: check the state, open the session and link its accounts. Returns the connection's id. */
export async function finishConnect(userId: string, q: { state?: string, code?: string, error?: string, error_description?: string }) {
  const [pending] = q.state ? await ownedAll('BankConnection', userId, { stateHash: hash(String(q.state)), status: 'pending' }) : []
  if (!pending || Date.parse(pending.stateUntil?.iso) < Date.now()) throw createError({ statusCode: 400, statusMessage: 'El enlace del banco ha caducado o no es tuyo: vuelve a empezar' })
  const drop = () => parseRequest(`/classes/BankConnection/${pending.objectId}`, { method: 'DELETE', master: true })
  if (q.error || !q.code) {
    await drop()
    throw createError({ statusCode: 400, statusMessage: q.error_description || q.error || 'El banco no dio acceso' })
  }
  const app = await requireApp(userId, pending.appId)
  const session = await ebCreateSession(app, String(q.code))
  const validUntil = session.access?.valid_until ? Date.parse(session.access.valid_until) : Date.now() + 90 * DAY
  const live = {
    status: 'active', secret: seal(session.session_id), validUntil: date(validUntil), failures: 0, nextSyncAt: date(Date.now()),
    lastError: null, stateHash: null, stateUntil: null
  }

  let id = pending.objectId
  if (pending.reauthOf) {
    // A new consent for an old connection: the old session goes, the connection and its accounts stay.
    const old = await ownedObject('BankConnection', userId, pending.reauthOf)
    if (old.secret) await ebDeleteSession(app, unseal(old.secret)).catch(() => {})
    await parseRequest(`/classes/BankConnection/${old.objectId}`, { method: 'PUT', master: true, body: { ...live, appId: app.appId } })
    await drop()
    id = old.objectId
  } else {
    await parseRequest(`/classes/BankConnection/${id}`, { method: 'PUT', master: true, body: { ...live, reauthOf: null } })
  }

  // Each shared account: the one the user already has with that identification_hash (an earlier consent, or one kept
  // after disconnecting), else a new one.
  const mine = await ownedAll('Account', userId, { matchKey: { $in: session.accounts.map(a => a.identification_hash || a.uid) } })
  for (const a of session.accounts.map(x => fromEbAccount(x, pending.institution?.name))) {
    const link = { connection: id, provider: 'enablebanking', externalId: a.externalId, matchKey: a.matchKey, institution: { name: pending.institution.name, logo: pending.institution.logo } }
    const known = mine.find(m => m.matchKey === a.matchKey)
    if (known) await parseRequest(`/classes/Account/${known.objectId}`, { method: 'PUT', master: true, body: { ...link, ...(a.type === 'card' && known.type === 'checking' && !known.typeByUser && { type: 'card' }) } })
    else await newAccount(userId, { name: a.name, type: a.type, currency: a.currency }, { ...link, mask: a.mask })
  }
  // An account the new consent left out can't be read any more: it stays, as a manual one.
  const shared = new Set(session.accounts.map(a => a.identification_hash || a.uid))
  for (const a of await ownedAll('Account', userId, { connection: id }, 'matchKey')) {
    if (!shared.has(a.matchKey)) await parseRequest(`/classes/Account/${a.objectId}`, { method: 'PUT', master: true, body: { connection: null, provider: 'manual', externalId: null } })
  }
  return id
}

/** The user's browser, for a sync they asked for (PSD2 "PSU present"). */
export const psuOf = (event: H3Event): Psu => ({ ip: clientIp(event), userAgent: getHeader(event, 'user-agent') || '' })

/**
 * Read a connection's balances and movements and merge them in. One account failing doesn't stop the others; a
 * consent the bank no longer honours marks the connection expired (the user authorises again); anything else is
 * retried later, 15 min × 2ⁿ up to 6 h. Null when another run holds the connection.
 */
export function sync(userId: string, id: string, psu?: Psu) {
  return withLock(`bank:${id}`, 20 * 60_000, async () => {
    const c = await ownedObject('BankConnection', userId, id)
    const run: Run = { at: new Date().toISOString(), ok: true, inserted: 0, updated: 0, removed: 0 }
    const errors: string[] = []
    let synced = 0
    let patch: Record<string, unknown>
    try {
      if (c.provider === 'traderepublic') {
        await syncTradeRepublic(userId, id, run)
        synced++
      } else {
        if (c.status === 'pending' || !c.secret) throw new EbError(401, 'La conexión no está autorizada')
        if (Date.parse(c.validUntil?.iso) < Date.now()) throw new EbError(401, 'El permiso del banco ha caducado')
        const app = await requireApp(userId, c.appId)
        const accounts = await ownedAll('Account', userId, { connection: id, archived: { $ne: true } })
        for (const a of accounts) {
          const done = await withLock(`account:${a.objectId}`, 10 * 60_000, async () => {
            // An issuer that only issues cards (Amex) connected before it was known as one: a card, unless the user chose.
            const type = a.type === 'checking' && !a.typeByUser && cardLike(c.institution?.name) ? 'card' : a.type
            const bal = fromEbBalances(await ebBalances(app, a.externalId, psu), undefined, owes(type))
            const edit: Record<string, unknown> = { syncedAt: run.at, ...(type !== a.type && { type }) }
            // A multi-currency account (PayPal says XXX) keeps each currency's balance, never one of them as if it were all.
            if (a.currency === 'XXX' || bal.balances.some(b => b.currency !== a.currency)) {
              Object.assign(edit, { balance: null, available: null, balances: bal.balances, balanceAt: bal.balanceAt })
              await saveSnapshot(userId, a.objectId, day(), null, bal.balances)
            } else if (bal.balance != null) {
              Object.assign(edit, { balance: bal.balance, available: bal.available, balances: null, balanceAt: bal.balanceAt })
              await saveSnapshot(userId, a.objectId, day(), bal.balance)
            }
            // The first time as far back as the bank goes; then from 10 days before the last read (late bookings).
            const from = a.syncedAt ? day(Date.parse(a.syncedAt) - 10 * DAY) : undefined
            const incoming = fromEbTransactions(await ebTransactions(app, a.externalId, { from, psu }))
            const first = incoming.reduce((d, t) => t.bookingDate < d ? t.bookingDate : d, day())
            const n = await saveIncoming(userId, a.objectId, incoming, from || first, { source: 'bank' })
            run.inserted += n.inserted
            run.updated += n.updated
            run.removed += n.removed
            await parseRequest(`/classes/Account/${a.objectId}`, { method: 'PUT', master: true, body: edit })
            synced++
          }).catch((e) => {
            if (e instanceof EbError && e.expired) throw e
            errors.push(`${a.customName || a.name}: ${message(e)}`)
            return true
          })
          if (done === null) errors.push(`${a.customName || a.name}: se está importando, se leerá en la próxima`)
        }
        if (errors.length) throw new Error(errors.join(' · '))
      }
      patch = { status: 'active', failures: 0, lastError: null, lastSyncAt: date(Date.now()), nextSyncAt: date(Date.now() + SYNC_EVERY) }
    } catch (e) {
      run.ok = false
      run.error = message(e)
      if ((e as EbError | TrError)?.expired === true) patch = { status: 'expired', lastError: run.error, nextSyncAt: null }
      else {
        const failures = (c.failures || 0) + 1
        patch = {
          status: 'error', failures, lastError: run.error, nextSyncAt: date(Date.now() + Math.min(SYNC_EVERY, 15 * 60_000 * 2 ** (failures - 1))),
          ...(synced && { lastSyncAt: date(Date.now()) }) // some accounts did read
        }
      }
    }
    await parseRequest(`/classes/BankConnection/${id}`, { method: 'PUT', master: true, body: { ...patch, lastAttemptAt: date(Date.now()), runs: [run, ...(c.runs || [])].slice(0, 20) } })
    if (run.inserted || run.updated) await categoriseQuietly(userId)
    return run
  })
}

/** End the consent at the bank (best effort: a session already gone is fine). */
async function revoke(userId: string, c: any) {
  if (c.provider === 'traderepublic') return trLogout(userId).then(() => true, () => false)
  if (!c.secret) return true
  const app = await bankingApp(userId, c.appId)
  return app ? ebDeleteSession(app, unseal(c.secret)).then(() => true, e => e instanceof EbError && e.status === 404) : false
}

/**
 * Disconnect a bank: the consent is revoked upstream, then the accounts are kept as manual ones (history and all,
 * re-linked if the same account is connected again) or deleted with everything in them.
 */
export async function disconnect(userId: string, id: string, keep: boolean) {
  const c = await ownedObject('BankConnection', userId, id, 'Conexión no encontrada')
  return lockedOr409(`bank:${id}`, 10 * 60_000, async () => {
    const revoked = await revoke(userId, c)
    for (const a of await ownedAll('Account', userId, { connection: id }, 'objectId')) {
      if (keep) await parseRequest(`/classes/Account/${a.objectId}`, { method: 'PUT', master: true, body: { connection: null, provider: 'manual', externalId: null } })
      else await dropAccount(userId, a.objectId)
    }
    await parseRequest(`/classes/BankConnection/${id}`, { method: 'DELETE', master: true })
    return { revoked }
  })
}

/** Every consent of a user's, revoked upstream (the account is being deleted; the objects go with it). */
export async function revokeConnections(userId: string) {
  for (const c of await ownedAll('BankConnection', userId)) await revoke(userId, c).catch(() => false)
  await dropOwnApp(userId)
}

/** The connections due a sync, any user's (the scheduler), and pending ones whose 15 minutes are over, deleted. */
export async function dueConnections(limit = 50) {
  const now = { __type: 'Date', iso: new Date().toISOString() }
  const q = (w: object, keys: string) => parseRequest<{ results: any[] }>(`/classes/BankConnection?where=${encodeURIComponent(JSON.stringify(w))}&keys=${keys}&limit=${limit}&order=nextSyncAt`, { master: true }).then(r => r.results)
  for (const p of await q({ status: 'pending', stateUntil: { $lt: now } }, 'objectId')) {
    await parseRequest(`/classes/BankConnection/${p.objectId}`, { method: 'DELETE', master: true }).catch(() => {})
  }
  return (await q({ status: { $in: ['active', 'error'] }, nextSyncAt: { $lte: now } }, 'owner')).map(c => ({ id: c.objectId as string, userId: c.owner.objectId as string }))
}
