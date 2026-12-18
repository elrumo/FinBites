import { createError } from 'h3'
import { bucketOf, namedTxnIds, profilesNamed, similarTxns } from '../../shared/utils/analysis'
import { cleanAccount, foreign, inEuros, inOut, inOutEuros, mergeTransactions, type Account, type Incoming, type Txn } from '../../shared/utils/money'

// Accounts and their movements in Parse: `Account`, `Transaction` and `BalanceSnapshot` (a balance the bank or a
// statement gave on a day; the net worth's history is made of these and nothing else). Each object is owned by a
// user (pointer + owner-only ACL) and the app reads them with the master key, so every query here filters by owner:
// that filter is the access control, as in payslips.ts. Amounts are integer minor units (money.ts).

const owner = (userId: string) => ({ __type: 'Pointer', className: '_User', objectId: userId })
const acl = (userId: string) => ({ [userId]: { read: true, write: true } })
const where = (w: object) => encodeURIComponent(JSON.stringify(w))
const ID = /^[\w-]{1,32}$/

export const toAccount = (o: any): Account => ({
  id: o.objectId, connection: o.connection || undefined, provider: o.provider || 'manual', name: o.name || '', customName: o.customName || undefined,
  type: o.type || 'checking', currency: o.currency || 'EUR', mask: o.mask || undefined, institution: o.institution || undefined,
  balance: o.balance ?? null, available: o.available ?? null, balances: o.balances || undefined, balanceAt: o.balanceAt || undefined,
  inNetWorth: o.inNetWorth !== false, hidden: Boolean(o.hidden), archived: Boolean(o.archived), cashAccount: o.cashAccount || undefined,
  typeByUser: o.typeByUser || undefined, repay: o.repay || undefined, imports: o.imports || [], updatedAt: o.updatedAt
})

export const toTxn = (o: any): Txn => ({
  id: o.objectId, account: o.account, externalId: o.externalId, kind: o.kind || 'payment', status: o.status || 'booked',
  amount: o.amount, currency: o.currency || 'EUR', original: o.original || undefined, bookingDate: o.bookingDate, bookedAt: o.bookedAt || undefined, valueDate: o.valueDate || undefined,
  description: o.description || '', counterparty: o.counterparty || '', isin: o.isin || undefined, quantity: o.quantity ?? undefined, price: o.price ?? undefined,
  category: o.category || undefined, categorySource: o.categorySource || undefined, subcategories: o.subcategories?.length ? o.subcategories : undefined, tags: o.tags || [], note: o.note || '', importId: o.importId || undefined, source: o.source || undefined, updatedAt: o.updatedAt
})

/** One object of `className` that `userId` owns, as Parse has it; 404 otherwise (someone else's looks the same as none). */
export async function ownedObject(className: string, userId: string, id: string, what = 'No encontrado') {
  const o = ID.test(id) ? await parseRequest(`/classes/${className}/${id}`, { master: true }).catch(() => null) : null
  if (!o || o.owner?.objectId !== userId) throw createError({ statusCode: 404, statusMessage: what })
  return o
}
export const ownedAccount = async (userId: string, id: string) => toAccount(await ownedObject('Account', userId, id, 'Cuenta no encontrada'))

/** Every object of a class the user owns that matches `w`, page by page (`keys` to fetch fewer fields). */
export async function ownedAll(className: string, userId: string, w: object = {}, keys?: string, order = 'objectId') {
  const out: any[] = []
  for (let skip = 0; ; skip += 1000) {
    const { results } = await parseRequest<{ results: any[] }>(`/classes/${className}?where=${where({ ...w, owner: owner(userId) })}&limit=1000&skip=${skip}&order=${order}${keys ? `&keys=${keys}` : ''}`, { master: true })
    out.push(...results)
    if (results.length < 1000) return out
  }
}

export const listAccounts = async (userId: string) => (await ownedAll('Account', userId, {}, undefined, 'createdAt')).map(toAccount)

/**
 * Many writes in few requests (Parse's /batch, 50 at a time). Each request: { method, path: '/classes/…', body }.
 * Throws with the first error after sending them all, so what worked stays done and a retry finishes the rest.
 */
export async function parseBatch(requests: { method: 'POST' | 'PUT' | 'DELETE', path: string, body?: object }[]) {
  const mount = new URL(parseEndpoints()[0]!).pathname.replace(/\/+$/, '')
  let failed: string | undefined
  const results: any[] = []
  for (let i = 0; i < requests.length; i += 50) {
    const res = await parseRequest<any[]>('/batch', { master: true, body: { requests: requests.slice(i, i + 50).map(r => ({ ...r, path: mount + r.path })) } })
    for (const r of res) if (r.error) failed ??= String(r.error.error || r.error.code)
    results.push(...res)
  }
  if (failed) throw createError({ statusCode: 502, statusMessage: `No se pudieron guardar todos los cambios (${failed})` })
  return results
}

/** A new account of the user's (kept by hand, or from a connection with `extra`). */
export async function newAccount(userId: string, data: ReturnType<typeof cleanAccount>, extra: Record<string, unknown> = {}) {
  const { objectId } = await parseRequest<{ objectId: string }>('/classes/Account', {
    master: true, body: { inNetWorth: true, hidden: false, archived: false, provider: 'manual', balance: null, ...data, ...extra, owner: owner(userId), ACL: acl(userId) }
  })
  return ownedAccount(userId, objectId)
}

export async function editAccount(userId: string, id: string, patch: Record<string, unknown>) {
  await ownedAccount(userId, id)
  await parseRequest(`/classes/Account/${id}`, { method: 'PUT', master: true, body: patch })
  return ownedAccount(userId, id)
}

/** An account and everything in it: movements, holdings and balances. */
export async function dropAccount(userId: string, id: string) {
  await ownedAccount(userId, id)
  for (const className of ['Transaction', 'Holding', 'BalanceSnapshot']) {
    const objs = await ownedAll(className, userId, { account: id }, 'objectId')
    await parseBatch(objs.map(o => ({ method: 'DELETE' as const, path: `/classes/${className}/${o.objectId}` })))
  }
  await parseRequest(`/classes/Account/${id}`, { method: 'DELETE', master: true })
}

/**
 * The balance an account had on a day, as its bank or a statement said it: one per account and day, the latest wins.
 * A multi-currency account's is `balances`, one per currency (`balance` null). A portfolio's also says what its
 * holdings were worth (`holdingsValue`).
 */
export async function saveSnapshot(userId: string, account: string, date: string, balance: number | null, balances?: Account['balances'], extra: { holdingsValue?: number } = {}) {
  const body = { balance, balances: balances || null, ...extra }
  const [old] = await ownedAll('BalanceSnapshot', userId, { account, date }, 'objectId')
  if (old) return parseRequest(`/classes/BalanceSnapshot/${old.objectId}`, { method: 'PUT', master: true, body })
  return parseRequest('/classes/BalanceSnapshot', { master: true, body: { account, date, ...body, owner: owner(userId), ACL: acl(userId) } })
}

const shift = (date: string, days: number) => new Date(Date.parse(date) + days * 86_400_000).toISOString().slice(0, 10)

/**
 * A provider's or a statement's movements for one account, merged into what's stored (mergeTransactions): new ones
 * added, changed ones updated, stale pending ones removed. `from`: the first day the provider was asked about.
 * Callers hold the account's (or its connection's) lock, so two runs never add the same movement twice.
 */
export async function saveIncoming(userId: string, account: string, incoming: Incoming[], from: string, extra: { importId?: string, source?: Txn['source'] } = {}) {
  if (!incoming.length) return { inserted: 0, updated: 0, removed: 0 }
  // What the user deleted (transactions/delete) stays deleted.
  const gone = new Set((await parseRequest<{ dropped?: string[] }>(`/classes/Account/${account}?keys=dropped`, { master: true })).dropped)
  incoming = incoming.filter(t => !gone.has(t.externalId))
  const earliest = incoming.reduce((d, t) => t.bookingDate < d ? t.bookingDate : d, from)
  // A few days before: a provider may move a movement's date a little between fetches.
  const stored = (await ownedAll('Transaction', userId, { account, bookingDate: { $gte: shift(earliest, -7) } })).map(toTxn)
  const { insert, update, remove } = mergeTransactions(stored, incoming, from)
  await parseBatch([
    ...insert.map(t => ({ method: 'POST' as const, path: '/classes/Transaction', body: { tags: [], note: '', ...t, ...extra, account, owner: owner(userId), ACL: acl(userId) } })),
    ...update.map(u => ({ method: 'PUT' as const, path: `/classes/Transaction/${u.id}`, body: u.patch })),
    ...remove.map(id => ({ method: 'DELETE' as const, path: `/classes/Transaction/${id}` }))
  ])
  return { inserted: insert.length, updated: update.length, removed: remove.length }
}

/** `named`: the movements of the payees `q` names by who they are (withNamed). */
export type TxnQuery = { accounts?: string[], from?: string, to?: string, q?: string, named?: string[], dir?: 'in' | 'out', status?: 'booked' | 'pending', kind?: string, category?: string, importId?: string }

/** A query's `where` from the movements page's filters (already checked by readTxnQuery). */
function txnWhere(f: TxnQuery) {
  const w: Record<string, any> = {}
  if (f.accounts) w.account = { $in: f.accounts }
  if (f.from || f.to) w.bookingDate = { ...(f.from && { $gte: f.from }), ...(f.to && { $lte: f.to }) }
  if (f.dir) w.amount = f.dir === 'in' ? { $gt: 0 } : { $lt: 0 }
  if (f.status) w.status = f.status
  if (f.kind) w.kind = f.kind
  if (f.importId) w.importId = f.importId
  // A category is the main one or a secondary one; none ('') is no main one.
  const any: object[][] = []
  if (f.category) any.push([{ category: f.category }, { subcategories: f.category }])
  else if (f.category === '') w.category = { $in: ['', null] }
  if (f.q) {
    const re = { $regex: f.q.replace(/[.*+?^${}()|[\]\\]/g, '\\$&'), $options: 'i' }
    any.push([{ description: re }, { counterparty: re }, { note: re }, ...(f.named?.length ? [{ objectId: { $in: f.named } }] : [])])
  }
  if (any.length) w.$and = any.map($or => ({ $or }))
  return w
}

/**
 * A search with the movements of the payees it names by who they are too («carrefour» finds «CARREF AUGUSTA», named
 * Carrefour): read only when a profile's name or website has the text. ponytail: the newest 500 of them (the ids go
 * in the query's URL, as chosenTxns's do); a lookup by stored payee key if a search ever names more.
 */
async function withNamed(userId: string, f: TxnQuery): Promise<TxnQuery> {
  if (!f.q) return f
  const profiles = await listPayeeProfiles(userId)
  const named = profilesNamed(profiles, f.q)
  if (!named.length) return f
  const ts = (await ownedAll('Transaction', userId, {}, 'counterparty,description,bookingDate')).map(o => ({ ...o, id: o.objectId }))
  return { ...f, named: namedTxnIds(ts, named, profiles).slice(0, 500) }
}

/** The movements page's query string → filters, checked. */
export function readTxnQuery(q: Record<string, any>, accountIds: string[]): TxnQuery {
  const day = (v: unknown) => typeof v === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(v) ? v : undefined
  const asked = String(q.account || '').split(',').filter(id => accountIds.includes(id))
  return {
    accounts: asked.length ? asked : accountIds,
    from: day(q.from), to: day(q.to),
    q: typeof q.q === 'string' && q.q.trim() ? q.q.trim().slice(0, 100) : undefined,
    dir: q.dir === 'in' || q.dir === 'out' ? q.dir : undefined,
    status: q.status === 'booked' || q.status === 'pending' ? q.status : undefined,
    kind: typeof q.kind === 'string' && /^[a-z]{1,20}$/.test(q.kind) ? q.kind : undefined,
    category: typeof q.category === 'string' ? q.category.slice(0, 40) : undefined,
    importId: typeof q.import === 'string' && /^[\w-]{1,40}$/.test(q.import) ? q.import : undefined
  }
}

/**
 * One page of movements, newest first, with how many match and what they add up to: money in and out without what
 * moved between the user's own accounts (filed Transferencias or a transfer: shared/utils/analysis.ts bucketOf), which
 * `moved` adds up apart.
 */
export async function queryTxns(userId: string, f: TxnQuery, skip = 0, limit = 100) {
  const w = where({ ...txnWhere(await withNamed(userId, f)), owner: owner(userId) })
  const [page, sums] = await Promise.all([
    parseRequest<{ results: any[], count: number }>(`/classes/Transaction?where=${w}&order=-bookingDate,-createdAt&skip=${skip}&limit=${limit}&count=1`, { master: true }),
    // ponytail: the sums read up to 10 000 matching amounts; use Parse's /aggregate if someone filters more than that.
    parseRequest<{ results: Pick<Txn, 'amount' | 'currency' | 'original' | 'bookingDate' | 'kind' | 'category'>[] }>(`/classes/Transaction?where=${w}&keys=amount,currency,original,bookingDate,kind,category&limit=10000`, { master: true })
  ])
  // Movements in other currencies, in euros at their own day's rate (or the euros the bank says they cost).
  const other = sums.results.filter(t => foreign(t.currency))
  const rates = await eurHistory(other.map(t => t.currency), other.reduce((d, t) => t.bookingDate < d ? t.bookingDate : d, new Date().toISOString().slice(0, 10)))
  const items = page.results.map(toTxn).map(t => t.currency === 'EUR' ? t : { ...t, eur: inEuros(t, rates) })
  const moving = sums.results.filter(t => bucketOf(t, t.category || undefined) === 'transfer')
  const counted = sums.results.filter(t => !moving.includes(t))
  return { items, total: page.count, sums: inOut(counted), eur: inOutEuros(counted, rates), moved: { ...inOutEuros(moving, rates), count: moving.length } }
}

/** Every matching movement (exports). */
export const allTxns = async (userId: string, f: TxnQuery) => (await ownedAll('Transaction', userId, txnWhere(await withNamed(userId, f)), undefined, '-bookingDate')).map(toTxn)

/** The movements a request names (`ids`: 1–500, all the user's, else a 404), with `keys`. */
export async function chosenTxns(userId: string, ids: unknown, keys: string) {
  const list = Array.isArray(ids) ? [...new Set(ids.map(String))] : []
  if (!list.length || list.length > 500 || !list.every(id => ID.test(id))) throw createError({ statusCode: 400, statusMessage: 'Elige entre 1 y 500 movimientos' })
  const mine = await ownedAll('Transaction', userId, { objectId: { $in: list } }, keys)
  if (mine.length !== list.length) throw createError({ statusCode: 404, statusMessage: 'Movimiento no encontrado' })
  return mine
}

/** The same edit on several of the user's movements (one, or a selection): 404 if any isn't theirs. */
export async function editTxns(userId: string, ids: string[], patch: object) {
  if (!ids.length || ids.length > 500 || !ids.every(id => ID.test(id))) throw createError({ statusCode: 400, statusMessage: 'Elige entre 1 y 500 movimientos' })
  const mine = await ownedAll('Transaction', userId, { objectId: { $in: ids } }, 'objectId')
  if (mine.length !== new Set(ids).size) throw createError({ statusCode: 404, statusMessage: 'Movimiento no encontrado' })
  await parseBatch(ids.map(id => ({ method: 'PUT' as const, path: `/classes/Transaction/${id}`, body: patch })))
  return ids.length
}

/**
 * After the user files `ids`: their other movements with the same payees (shared/utils/analysis.ts similarTxns) that
 * aren't filed that way yet, in accounts they see, newest first (up to 200).
 */
export async function similarFor(userId: string, ids: string[], change: { category?: string, subcategories?: string[] }) {
  const [accounts, ts, profiles] = await Promise.all([listAccounts(userId), allTxns(userId, {}), listPayeeProfiles(userId)])
  const hidden = new Set(accounts.filter(a => a.hidden).map(a => a.id))
  return similarTxns(ts, ids, change, profiles).filter(t => !hidden.has(t.account)).slice(0, 200)
}
