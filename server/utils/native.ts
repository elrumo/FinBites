import { createError, getHeader, type H3Event } from 'h3'
import { clean } from '../../shared/utils/payroll'
import { signupInvites, userFor, type SessionUser } from './session'

// The native apps' API (/api/native/*, the Swift app in apple/): the same data and AI as the web app, for a client
// that keeps its own copy of the data. Differences from the web's /api/*:
// - It signs in with a bearer token (the Parse session token its login returns, kept in the Keychain), never the
//   browser's cookie, so these routes can't be called from a web page with a visitor's session.
// - It asks what changed since its last sync (syncSince) instead of reading every list on every screen.
// - It may read payslips on the device (Apple Intelligence or the user's own AI) and send the readings with the
//   PDF, instead of having this server's AI read them. Either way the status comes from the arithmetic check here.
// - Edits can carry `baseUpdatedAt`, the version the edit was made on: an older one is a 409 with the current copy.
// The contract is documented in apple/docs/SERVER_API.md; change both together.

/** API versions this server serves (/api/native/v1, …). Bump for a change that would break an app already installed. */
export const NATIVE_API_VERSIONS = [1]
/** The oldest app build (CFBundleVersion) this server still works with: older ones ask to be updated. */
export const NATIVE_MIN_BUILD = 1

/** The bearer token of a native request: a Parse session token (r:…). The cookie is never read here. */
export const bearerToken = (event: H3Event) => /^Bearer\s+(r:[\w-]{8,200})$/i.exec(getHeader(event, 'authorization') || '')?.[1] || ''

/** The native app's signed-in user; 401 (the app signs in again) without a live token. */
export async function requireBearer(event: H3Event) {
  const user = await userFor(bearerToken(event))
  if (!user) throw createError({ statusCode: 401, statusMessage: 'Inicia sesión de nuevo' })
  return user
}

/** The AI rate limit the web's AI routes use (LLM_RATE_LIMIT_PER_MINUTE), per user. */
export const aiRateLimit = (userId: string) => rateLimit(`llm:${userId}`, Number(process.env.LLM_RATE_LIMIT_PER_MINUTE) || 20, 60)

/** A payslip as the native app stores it: the web's shape plus `updatedAt`, which syncs and edits compare. */
export const nativePayslip = (o: any) => ({ ...toPayslip(o), updatedAt: o.updatedAt as string })
export type NativePayslip = ReturnType<typeof nativePayslip>

/**
 * 409 when an edit was made on an older version than the stored one (`base` = the updatedAt the app had), with the
 * current copy in `data.current` so the app can show both. No `base`: last write wins.
 */
export function assertUnchanged(stored: { updatedAt?: string }, base: unknown, current: unknown = stored) {
  if (typeof base !== 'string' || !base || !stored.updatedAt) return
  if (Date.parse(base) !== Date.parse(stored.updatedAt)) {
    throw createError({ statusCode: 409, statusMessage: 'Se cambió en otro dispositivo mientras lo editabas', data: { current } })
  }
}

/** Readings made on the device, as the app sends them (JSON array) → the fields we store, each checked like the AI's. */
export function deviceReadings(json: string) {
  let list: unknown
  try { list = JSON.parse(json) } catch { throw createError({ statusCode: 400, statusMessage: 'readings no es JSON' }) }
  if (!Array.isArray(list) || !list.length || list.length > 50) throw createError({ statusCode: 400, statusMessage: 'readings debe ser una lista de 1 a 50 nóminas' })
  return list.map(r => clean(r))
}

/** Changed objects may come again: clocks of this server and Parse's database may differ a little. */
const OVERLAP_MS = 2 * 60_000
const owner = (userId: string) => ({ __type: 'Pointer', className: '_User', objectId: userId })

async function ownedObjects(className: string, userId: string, o: { after?: string, keys?: string, limit: number, order: string }) {
  const where = encodeURIComponent(JSON.stringify({ owner: owner(userId), ...(o.after && { updatedAt: { $gt: { __type: 'Date', iso: o.after } } }) }))
  const { results } = await parseRequest<{ results: any[] }>(`/classes/${className}?where=${where}&limit=${o.limit}&order=${o.order}${o.keys ? `&keys=${o.keys}` : ''}`, { master: true })
  return results
}

/** How far back a sync lists the movements there are: removals (pending ones replaced) happen in the last days. */
const TXN_WINDOW_DAYS = 90
const day = (t: number) => new Date(t).toISOString().slice(0, 10)
const toSnapshot = (o: any) => ({
  id: o.objectId as string, account: o.account as string, date: o.date as string, balance: (o.balance ?? null) as number | null,
  ...(o.balances?.length && { balances: o.balances as { currency: string, amount: number }[] }),
  ...(o.holdingsValue != null && { holdingsValue: o.holdingsValue as number })
})

/**
 * What changed for the user since `since` (the `serverTime` of the app's last sync; none = everything):
 * - payslips and dashboards: the ones created or changed since (`changed`) and the ids of all there are now (`ids`):
 *   anything the app has that isn't in `ids` was deleted;
 * - chats: every conversation's id, title and updatedAt (their messages: GET chats/:id when updatedAt moved);
 * - renta, cards, memories and the user: always whole (small);
 * - money: accounts and holdings whole; movements and balance snapshots changed since, plus the ids of the movements
 *   booked from `transactions.window` on (a movement is only ever removed there, or with its account): a cached one
 *   from that day on that isn't listed was removed; those of an account no longer listed went with it.
 */
export async function syncSince(user: SessionUser, since?: string) {
  const serverTime = new Date().toISOString()
  let after: string | undefined
  if (since) {
    const t = Date.parse(since)
    if (!Number.isFinite(t)) throw createError({ statusCode: 400, statusMessage: 'since debe ser una fecha ISO 8601' })
    after = new Date(t - OVERLAP_MS).toISOString()
  }
  const id = user.objectId
  const changedSince = after ? { updatedAt: { $gt: { __type: 'Date', iso: after } } } : {}
  // Back from the last sync, so an app that was away for long still hears of what went while it was.
  const txnFrom = after ? day(Math.min(Date.parse(after), Date.now()) - TXN_WINDOW_DAYS * 86_400_000) : undefined
  // ponytail: 1000 payslips and 100 dashboards, the limits the web's lists have; page with parseEach past them.
  const [payslips, payslipIds, dashboards, dashboardIds, chats, renta, cards, memories, accounts, holdings, txns, txnIds, snapshots] = await Promise.all([
    ownedObjects('Payslip', id, { after, limit: 1000, order: 'year,month,createdAt' }),
    after ? ownedObjects('Payslip', id, { keys: 'objectId', limit: 1000, order: 'year,month,createdAt' }) : undefined,
    ownedObjects('Dashboard', id, { after, limit: 100, order: '-updatedAt' }),
    after ? ownedObjects('Dashboard', id, { keys: 'objectId', limit: 100, order: '-updatedAt' }) : undefined,
    listChats(id),
    listProfiles(id),
    readCards(id),
    readMemories(id),
    listAccounts(id),
    listHoldings(id),
    ownedAll('Transaction', id, changedSince, undefined, 'bookingDate'),
    txnFrom ? ownedAll('Transaction', id, { bookingDate: { $gte: txnFrom } }, 'objectId') : undefined,
    ownedAll('BalanceSnapshot', id, changedSince, 'account,date,balance,balances,holdingsValue', 'date')
  ])
  return {
    serverTime,
    full: !after,
    user,
    payslips: { changed: payslips.map(nativePayslip), ids: (payslipIds ?? payslips).map(o => o.objectId as string) },
    dashboards: { changed: dashboards.map(toDashboard), ids: (dashboardIds ?? dashboards).map(o => o.objectId as string) },
    chats,
    renta,
    /** null: the default cards (shared/utils/cards.ts DEFAULT_CARDS). */
    cards,
    memories,
    accounts,
    holdings,
    transactions: { changed: txns.map(toTxn), ...(txnFrom && { window: txnFrom, ids: txnIds!.map(o => o.objectId as string) }) },
    snapshots: snapshots.map(toSnapshot)
  }
}

/**
 * Delete an account and everything in it: payslips and their PDFs, conversations, dashboards, renta profiles, bank
 * connections, accounts and movements, sessions and the user (App Store guideline 5.1.1(v): an app that creates accounts lets people delete them).
 * The admin made in /setup can't: nobody could change the server's settings after.
 */
export async function deleteAccount(user: SessionUser) {
  if ((await settings()).admin === user.objectId) {
    throw createError({ statusCode: 409, statusMessage: 'Esta es la cuenta de administración del servidor: no se puede borrar desde la app' })
  }
  const s3 = s3Client((await settings()).s3)
  const files = new Set<string>()
  const keys = new Set<string>()
  // Banks first: their consents are revoked upstream before the connections go (banking.ts).
  await revokeConnections(user.objectId)
  for (const className of ['Payslip', 'Chat', 'Dashboard', 'TaxProfile', 'BankConnection', 'Account', 'Transaction', 'Holding', 'BalanceSnapshot']) {
    for (;;) {
      const page = await ownedObjects(className, user.objectId, { keys: 'file,pdfKey', limit: 200, order: 'createdAt' })
      if (!page.length) break
      for (const o of page) {
        if (o.file?.name) files.add(o.file.name)
        if (o.pdfKey) keys.add(o.pdfKey)
        await parseRequest(`/classes/${className}/${o.objectId}`, { method: 'DELETE', master: true })
      }
    }
  }
  // Several payslips can share one PDF (a file with a year of them): each file goes once, and a missing one is fine.
  for (const name of files) await parseRequest(`/files/${encodeURIComponent(name)}`, { method: 'DELETE', master: true }).catch(() => {})
  for (const key of keys) await s3?.delete(key).catch(() => {})
  const where = encodeURIComponent(JSON.stringify({ user: owner(user.objectId) }))
  const { results: sessions } = await parseRequest<{ results: any[] }>(`/sessions?where=${where}&keys=sessionToken&limit=1000`, { master: true })
  for (const s of sessions) {
    if (s.sessionToken) await forgetSession(s.sessionToken)
    await parseRequest(`/sessions/${s.objectId}`, { method: 'DELETE', master: true }).catch(() => {})
  }
  await parseRequest(`/users/${user.objectId}`, { method: 'DELETE', master: true })
}

/** How sign-ups work here: open to anyone, to the AUTH_SIGNUP_EMAILS list, or closed. */
export const signupMode = () => process.env.AUTH_ALLOW_SIGNUP === 'false' ? 'closed' : signupInvites().length ? 'invite' : 'open'

/** 503 for an AI route when this server has no AI: the app reads and asks with Apple Intelligence or the user's own AI. */
export function requireServerAi() {
  if (!llmConfigured()) throw createError({ statusCode: 503, statusMessage: 'Este servidor no tiene IA configurada: usa Apple Intelligence o tu propia IA' })
}
