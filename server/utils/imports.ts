import { randomUUID } from 'node:crypto'
import { createError, readMultipartFormData, type H3Event } from 'h3'
import { cleanAccount, type Account } from '../../shared/utils/money'
import { parseStatement, statementText, type CsvMapping } from '../../shared/utils/statements'

// A bank statement uploaded to an account (Cuentas › Importar): read with statements.ts, shown first (preview), then
// stored (commit) by sending the same file again, so what is stored is what this server read, never rows a client sent.

const MAX_BYTES = 5_000_000

/** The mapping a user chose for a CSV, checked against the file's columns. */
function readMapping(json: string): CsvMapping | undefined {
  if (!json) return undefined
  let m: any
  try { m = JSON.parse(json) } catch { throw createError({ statusCode: 400, statusMessage: 'mapping no es JSON' }) }
  const col = (v: unknown) => v === undefined || v === null || v === '' ? undefined : Number.isInteger(v) && (v as number) >= 0 && (v as number) < 100 ? v as number : NaN
  const out: CsvMapping = {
    header: col(m.header) ?? 0, date: col(m.date)!, valueDate: col(m.valueDate), description: col(m.description)!, counterparty: col(m.counterparty),
    amount: col(m.amount), debit: col(m.debit), credit: col(m.credit), currency: col(m.currency),
    decimal: m.decimal === ',' ? ',' : '.', dates: ['dmy', 'mdy', 'ymd'].includes(m.dates) ? m.dates : 'dmy',
    preset: m.preset === 'n26' || m.preset === 'degiro' ? m.preset : undefined
  }
  const cols = [out.header, out.date, out.valueDate, out.description, out.counterparty, out.amount, out.debit, out.credit, out.currency]
  if (cols.some(Number.isNaN) || out.date === undefined || out.description === undefined || (out.amount === undefined && out.debit === undefined && out.credit === undefined)) {
    throw createError({ statusCode: 400, statusMessage: 'Elige las columnas de fecha, concepto e importe' })
  }
  return out
}

/** The upload (multipart: `file`, and optionally `account`, `mapping`, `pick`) read into movements. */
export async function readStatement(event: H3Event, userId: string) {
  const form = await readMultipartFormData(event)
  const field = (name: string) => form?.find(f => f.name === name)?.data.toString() || ''
  const file = form?.find(f => f.name === 'file')
  if (!file?.data.length) throw createError({ statusCode: 400, statusMessage: 'Sube un extracto (CSV o Norma 43)' })
  if (file.data.length > MAX_BYTES) throw createError({ statusCode: 413, statusMessage: 'El fichero supera 5 MB' })
  const accountId = field('account')
  const account = accountId && accountId !== 'new' ? await ownedAccount(userId, accountId) : undefined
  const parsed = parseStatement(statementText(file.data), { mapping: readMapping(field('mapping')), account: field('pick') || undefined, currency: account?.currency })
  if (parsed.rows.length > 20_000) throw createError({ statusCode: 413, statusMessage: 'Demasiados movimientos en un fichero: divídelo por años' })
  const dates = parsed.rows.map(r => r.bookingDate).sort()
  const { account: statement, ...rest } = parsed
  // `statement`: what a Norma 43 file says about its account; `target`: the account it goes into (none: a new one).
  return { ...rest, statement, target: account, fileName: (file.filename || 'extracto').slice(0, 200), from: dates[0] || '', to: dates.at(-1) || '', field }
}
export type Statement = Awaited<ReturnType<typeof readStatement>>

/** How many of a statement's movements the account has already (importing it adds the rest). */
export async function alreadyThere(userId: string, s: Statement) {
  const account = s.target
  if (!account || !s.rows.length) return 0
  const stored = await ownedAll('Transaction', userId, { account: account.id, bookingDate: { $gte: s.from, $lte: s.to } }, 'externalId')
  const ids = new Set(stored.map(o => o.externalId))
  return s.rows.filter(r => ids.has(r.externalId)).length
}

/**
 * Store a statement's movements in an account (or a new one: field `account` = 'new', with `name`, `type`,
 * `currency`), one import at a time per account. A Norma 43 statement also brings the balance it ends with.
 */
export async function commitStatement(userId: string, s: Statement) {
  if (!s.rows.length) throw createError({ statusCode: 422, statusMessage: s.problems[0] || 'No hay movimientos en el fichero' })
  const n43 = s.statement
  const account: Account = s.target ?? await newAccount(userId, cleanAccount({
    name: s.field('name') || n43?.name || 'Cuenta importada', type: s.field('type') || 'checking', currency: s.field('currency') || n43?.currency || s.rows[0]!.currency
  }), n43 ? { mask: n43.mask } : {})
  return lockedOr409(`account:${account.id}`, 5 * 60_000, async () => {
    const importId = randomUUID()
    const counts = await saveIncoming(userId, account.id, s.rows, s.from, { importId })
    const patch: Record<string, unknown> = {
      imports: [{ at: new Date().toISOString(), fileName: s.fileName, imported: counts.inserted, skipped: s.rows.length - counts.inserted, id: importId }, ...(account.imports || [])].slice(0, 20)
    }
    if (n43 && !account.mask) patch.mask = n43.mask
    // The statement's closing balance: the account's balance if it's the newest known, and a point in its history.
    if (n43 && Number.isFinite(n43.closing) && n43.to) {
      await saveSnapshot(userId, account.id, n43.to, n43.closing)
      if (!account.balanceAt || n43.to >= account.balanceAt.slice(0, 10)) Object.assign(patch, { balance: n43.closing, balanceAt: n43.to })
    }
    const saved = await editAccount(userId, account.id, patch)
    if (counts.inserted) await categoriseQuietly(userId)
    return { ...counts, skipped: s.rows.length - counts.inserted, account: saved }
  })
}
