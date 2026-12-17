import { fromMinor } from '../../../shared/utils/money'

// The movements matching the same filters as the list (index.get.ts), all of them: ?format=csv (Excel, ; and decimal
// commas) or json (every account and movement, and the portfolios' holdings and every balance history: a full copy of
// the money data).
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  await rateLimit(`txn-export:${user.objectId}`, 30, 3600)
  const q = getQuery(event)
  const accounts = await listAccounts(user.objectId)
  const ids = q.account ? accounts.map(a => a.id) : accounts.filter(a => !a.hidden).map(a => a.id)
  const items = ids.length ? await allTxns(user.objectId, readTxnQuery(q, ids)) : []
  if (q.format === 'json') {
    setHeader(event, 'content-disposition', 'attachment; filename="movimientos.json"')
    const [holdings, snapshots] = await Promise.all([listHoldings(user.objectId), ownedAll('BalanceSnapshot', user.objectId, {}, 'account,date,balance,holdingsValue', 'date')])
    return {
      exportedAt: new Date().toISOString(), accounts, transactions: items, holdings,
      snapshots: snapshots.map(s => ({ account: s.account, date: s.date, balance: s.balance, ...(s.holdingsValue != null && { holdingsValue: s.holdingsValue }) }))
    }
  }
  const name = new Map(accounts.map(a => [a.id, a.customName || a.name]))
  const cell = (v: unknown) => { const s = String(v ?? ''); return /[;"\n]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s }
  const lines = items.map(t => [t.bookingDate, t.valueDate, name.get(t.account), t.description, t.counterparty, String(fromMinor(t.amount, t.currency)).replace('.', ','), t.currency, t.category, t.kind, t.status, t.note, t.tags.join(', '), t.subcategories?.join(', ')].map(cell).join(';'))
  setHeader(event, 'content-type', 'text/csv; charset=utf-8')
  setHeader(event, 'content-disposition', 'attachment; filename="movimientos.csv"')
  return `﻿${['Fecha', 'Fecha valor', 'Cuenta', 'Concepto', 'Contraparte', 'Importe', 'Divisa', 'Categoría', 'Tipo', 'Estado', 'Nota', 'Etiquetas', 'Categorías secundarias'].join(';')}\n${lines.join('\n')}`
})
