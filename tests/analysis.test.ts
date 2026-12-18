import { expect, test } from 'bun:test'
import { analyse, analysisItems, cardIssuers, cardPayers, cleanRules, guessCategory, isUser, matchPayslips, merchantKey, namedTxnIds, ownTransfers, payeeHistory, planCategories, profilesNamed, recurringView, shiftMonth, stepDay, cleanSubscriptions, cleanDeposits, depositCandidates, cleanRecurringRules } from '../shared/utils/analysis'
import type { Txn } from '../shared/utils/money'
import type { Payslip } from '../shared/utils/payroll'

let n = 0
const tx = (x: Partial<Txn> & { bookingDate: string, amount: number }): Txn => ({
  id: `t${++n}`, externalId: `e${n}`, account: 'n26', kind: 'payment', status: 'booked', currency: 'EUR', description: '', counterparty: '', tags: [], note: '', ...x
})
const slip = (x: Partial<Payslip> & { year: number, month: number, net: number }): Payslip => ({
  id: `p${x.year}${x.month}${x.kind || ''}`, items: [], employer: [], gross: x.net * 1.4, ded: 0, rate: 20, ssbase: 0, ssacc: 0, taxbaseacc: 0, taxacc: 0, pensionMonthly: 0, status: 'ok', ...x
})

test('merchantKey: one payee however the bank writes it', () => {
  expect(merchantKey({ counterparty: 'MERCADONA, S.A.', description: '' })).toBe('mercadona')
  expect(merchantKey({ counterparty: 'Mercadona SA', description: 'x' })).toBe('mercadona')
  expect(merchantKey({ counterparty: '', description: 'COMPRA TARJ. 5402XXXXXXXX1234 SPOTIFY AB 12/11' })).toBe('spotify')
  expect(merchantKey({ counterparty: 'Pago en AMAZON*2B3C4', description: '' })).toBe('amazon')
})

test('guessCategory: known payees in order, salary words only for money in', () => {
  const g = (counterparty: string, amount = -1000, description = '') => guessCategory({ counterparty, description, amount, kind: 'payment' })
  expect(g('MERCADONA VALENCIA')).toBe('supermercado')
  expect(g('Uber Eats')).toBe('restaurantes')
  expect(g('UBER *TRIP')).toBe('transporte')
  expect(g('Amazon Prime')).toBe('suscripciones')
  expect(g('AMZN Mktp ES')).toBe('compras')
  expect(g('Repsol Luz y Gas')).toBe('vivienda')
  expect(g('REPSOL E.S. 1234')).toBe('transporte')
  expect(g('Movistar+')).toBe('suscripciones')
  expect(g('ACME SL', 250000, 'NOMINA NOVIEMBRE')).toBe('ingresos')
  expect(g('ACME SL', -250000, 'NOMINA NOVIEMBRE')).toBeUndefined()
  expect(g('Farmacia López')).toBe('salud')
  expect(g('Juan García')).toBeUndefined()
  expect(g('Recibo del dia 5')).toBeUndefined() // «dia» alone isn't the supermarket
  expect(guessCategory({ counterparty: 'X', description: '', amount: -100, kind: 'buy' })).toBe('inversion')
  // Cut short by a card terminal: the first word, 6 letters or more and most of a shop's name.
  expect(g('CARREF MADRID', -1996, 'PMNT')).toBe('supermercado')
  expect(g('COMPRA TARJ 5402XXXX1234 MERCAD 0423')).toBe('supermercado')
  expect(g('RESTAU LA PLAZA')).toBe('restaurantes')
  expect(g('DECATH ALCOBENDAS')).toBe('compras')
  expect(g('CARRE MADRID')).toBeUndefined() // too short to tell
  expect(g('TICKET BAI')).toBeUndefined() // not most of Ticketmaster
  expect(g('CONSUMO ELECTRICO')).toBeUndefined() // a longer word than Consum isn't Consum
  expect(g('GENERAL PEREZ SL')).toBeUndefined() // not taxes (Generalitat): only shops
})

test('planCategories: a payee the bank\'s text doesn\'t name is known by its profile', () => {
  const t1 = tx({ bookingDate: '2026-10-13', amount: -1996, counterparty: 'CRF EXP 0234' })
  const t2 = tx({ bookingDate: '2026-10-14', amount: -2500, counterparty: 'SQ PEPE' })
  const t3 = tx({ bookingDate: '2026-10-15', amount: -900, counterparty: 'XYZ CORNER' })
  const profiles = [
    { key: 'crf exp', name: 'Carrefour Express', kind: 'business' as const, domain: 'carrefour.es', source: 'ai' as const },
    { key: 'sq pepe', name: 'Mercadona', kind: 'person' as const, source: 'user' as const }, // a person: never a shop
    { key: 'xyz corner', name: 'Xyz Corner', kind: 'business' as const, source: 'ai' as const }
  ]
  const { changes } = planCategories([t1, t2, t3], { today: '2026-12-16', profiles })
  expect(changes.get(t1.id)).toBe('supermercado')
  expect(changes.has(t2.id)).toBe(false)
  expect(changes.has(t3.id)).toBe(false)
})

test('search: a payee is found by its profile\'s name or website, with every payee of its company', () => {
  const cut = tx({ bookingDate: '2026-10-13', amount: -1996, counterparty: 'CARREF MADRID' })
  const express = tx({ bookingDate: '2026-11-02', amount: -820, counterparty: 'CRF EXP 0234' })
  const other = tx({ bookingDate: '2026-11-05', amount: -900, counterparty: 'MERCADONA 12' })
  const profiles = [
    { key: 'carref madrid', name: 'Carrefour', kind: 'business' as const, domain: 'carrefour.es', source: 'ai' as const },
    { key: 'crf exp', name: 'Carrefour Express', kind: 'business' as const, domain: 'carrefour.es', source: 'ai' as const },
    { key: 'mercadona', name: 'Mercadona', kind: 'business' as const, source: 'ai' as const }
  ]
  const ts = [cut, express, other]
  expect(profilesNamed(profiles, ' CARREFOUR ').map(p => p.key)).toEqual(['carref madrid', 'crf exp'])
  expect(profilesNamed(profiles, 'carrefour.es')).toHaveLength(2)
  expect(profilesNamed(profiles, '')).toEqual([])
  expect(namedTxnIds(ts, profilesNamed(profiles, 'Carrefour'), profiles)).toEqual([express.id, cut.id]) // newest first
  // «Carrefour Express» alone still finds the other Carrefour payee: the same website.
  expect(namedTxnIds(ts, profilesNamed(profiles, 'express'), profiles).sort()).toEqual([cut.id, express.id].sort())
  expect(namedTxnIds(ts, profilesNamed(profiles, 'lidl'), profiles)).toEqual([])
})

test('ownTransfers: the same money out of one account and into another', () => {
  const out = tx({ bookingDate: '2026-11-03', amount: -50000, account: 'n26', counterparty: 'Elias Ruiz', description: 'To savings' })
  const into = tx({ bookingDate: '2026-11-03', amount: 50000, account: 'tr', counterparty: 'Elias Ruiz Monserrat' })
  const late = tx({ bookingDate: '2026-11-10', amount: -2000, account: 'n26', counterparty: 'Ana' })
  const lateIn = tx({ bookingDate: '2026-11-13', amount: 2000, account: 'tr', counterparty: 'Pedro' }) // 3 days, no word: not sure enough
  const lateWord = tx({ bookingDate: '2026-11-13', amount: -7000, account: 'n26', description: 'Traspaso a cuenta' })
  const lateWordIn = tx({ bookingDate: '2026-11-16', amount: 7000, account: 'tr' })
  const sameAccount = [tx({ bookingDate: '2026-11-20', amount: -900, account: 'n26' }), tx({ bookingDate: '2026-11-20', amount: 900, account: 'n26' })]
  const bizum = [tx({ bookingDate: '2026-11-21', amount: -1500, account: 'n26', description: 'Bizum a Ana' }), tx({ bookingDate: '2026-11-21', amount: 1500, account: 'tr' })]
  const shop = [tx({ bookingDate: '2026-11-22', amount: -3000, account: 'n26', counterparty: 'Mercadona' }), tx({ bookingDate: '2026-11-22', amount: 3000, account: 'tr' })]
  const paired = ownTransfers([out, into, late, lateIn, lateWord, lateWordIn, ...sameAccount, ...bizum, ...shop], 'Elias Ruiz Monserrat')
  expect([...paired.keys()].sort()).toEqual([out.id, into.id, lateWord.id, lateWordIn.id].sort())
})

test('cards: the bank\'s charge pairs with the card\'s payment days apart; a payment not yet charged is no income', () => {
  const cards = new Set(['amex'])
  const charge = tx({ bookingDate: '2026-11-08', amount: -37200, account: 'bbva', counterparty: 'AMERICAN EXPRESS EUROPE' })
  const paid = tx({ bookingDate: '2026-11-02', amount: 37200, account: 'amex', description: 'RECIBO ENVIADO A SU BANCO' }) // 6 days before
  const tooFar = tx({ bookingDate: '2026-11-25', amount: -5000, account: 'bbva', counterparty: 'AMERICAN EXPRESS EUROPE' })
  const tooFarPaid = tx({ bookingDate: '2026-11-10', amount: 5000, account: 'amex', description: 'PAGO RECIBIDO GRACIAS' }) // 15 days
  const notCard = [tx({ bookingDate: '2026-11-12', amount: -8000, account: 'bbva' }), tx({ bookingDate: '2026-11-18', amount: 8000, account: 'n26' })]
  const history = tx({ bookingDate: '2026-10-05', amount: -4500, account: 'amex', counterparty: 'FNAC' }) // the card's data starts
  const ts = [history, charge, paid, tooFar, tooFarPaid, ...notCard]
  const pairs = ownTransfers(ts, '', cards)
  expect([...pairs.keys()].sort()).toEqual([charge.id, paid.id].sort())
  expect(cardPayers(pairs, cards)).toEqual(new Map([['amex', { from: 'bbva', last: '2026-11-08' }]]))

  // Filed: both sides of the pair are transfers; the unpaired payment into the card too (its charge may come later),
  // while a shop's refund on the card is the shop's (it nets that spending).
  const refund = tx({ bookingDate: '2026-11-12', amount: 1999, account: 'amex', counterparty: 'FNAC', description: 'DEVOLUCION COMPRA' })
  const { changes } = planCategories([...ts, refund], { today: '2026-12-16', cards })
  expect([charge, paid, tooFarPaid].map(t => changes.get(t.id))).toEqual(['transferencias', 'transferencias', 'transferencias'])
  expect(changes.get(tooFar.id)).toBeUndefined()
  expect(changes.get(refund.id)).toBe('compras')
  // Without knowing it's a card, the same rows pair nothing.
  expect(ownTransfers(ts).size).toBe(0)
})

test('matchPayslips: each payslip finds its deposit, a month paid in one goes together', () => {
  const ps = [
    slip({ year: 2026, month: 9, net: 2345.67 }),
    slip({ year: 2026, month: 10, net: 2345.67 }),
    slip({ year: 2026, month: 11, net: 2400 }),
    slip({ year: 2026, month: 11, net: 2000, kind: 'Extra' }),
    slip({ year: 2025, month: 1, net: 2000 }) // before the bank's data: not listed
  ]
  const ts = [
    tx({ bookingDate: '2026-09-01', amount: -100 }), // the bank's data starts here
    tx({ bookingDate: '2026-09-29', amount: 234567, counterparty: 'ACME SPAIN SL', description: 'NOMINA SEP' }),
    tx({ bookingDate: '2026-10-30', amount: 230000, counterparty: 'ACME SPAIN SL', description: 'NOMINA OCT' }), // 45,67 € short
    tx({ bookingDate: '2026-11-28', amount: 440000, counterparty: 'ACME SPAIN SL' }), // November and its extra pay together
    tx({ bookingDate: '2026-11-02', amount: 233000, counterparty: 'Someone' }) // closer to October's net, but not from the employer
  ]
  const { matches, next, salaryDeposits } = matchPayslips(ps, ts, '2026-12-16')
  expect(matches.map(m => [m.year, m.month, m.status, m.diff])).toEqual([
    [2026, 11, 'ok', 0], [2026, 10, 'diff', -4567], [2026, 9, 'ok', 0]
  ])
  expect(matches[0]!.payslips).toEqual(['p202611', 'p202611Extra'])
  expect(salaryDeposits.size).toBe(3)
  expect(next).toBe('2026-12-30') // the day before the month ends, as usual
  const waiting = matchPayslips([slip({ year: 2026, month: 12, net: 2400 })], ts, '2026-12-20')
  expect(waiting.matches[0]!.status).toBe('waiting')
})

test('a payslip\'s deposit picked by hand: it wins over the one found, and the found one is free again', () => {
  const oct = slip({ year: 2026, month: 10, net: 2345.67 })
  const found = tx({ bookingDate: '2026-10-30', amount: 234567, counterparty: 'ACME SPAIN SL', description: 'NOMINA OCT' })
  const mine = tx({ bookingDate: '2026-11-03', amount: 234000, counterparty: 'Grandma', kind: 'transfer' })
  const ts = [tx({ bookingDate: '2026-09-01', amount: -100 }), found, mine, tx({ bookingDate: '2026-12-02', amount: 234567 })]
  expect(matchPayslips([oct], ts, '2026-12-16').matches[0]!.txn!.id).toBe(found.id)
  const deposits = cleanDeposits({ [oct.id]: mine.id, 'bad id!': 'x', p2: 3 })
  expect(deposits).toEqual({ [oct.id]: mine.id })
  const pay = planCategories(ts, { payslips: [oct], deposits, today: '2026-12-16' }).pay
  expect(pay.matches.map(m => [m.txn!.id, m.status, m.diff, m.manual])).toEqual([[mine.id, 'diff', -567, true]])
  expect(pay.salaryDeposits.has(found.id)).toBe(false)
  // A picked movement that's gone: back to the one found.
  expect(planCategories(ts, { payslips: [oct], deposits: { [oct.id]: 'gone' }, today: '2026-12-16' }).pay.matches[0]!.txn!.id).toBe(found.id)
  // To pick from: money in from its month to the end of the next, nearest its net first (December's isn't).
  expect(depositCandidates(oct, ts).map(c => c.id)).toEqual([found.id, mine.id])
})

test('planCategories: the user\'s rule, then transfers, pay and known payees; a hand-filed one never changes', () => {
  const ts = [
    tx({ bookingDate: '2026-11-02', amount: -4250, counterparty: 'MERCADONA' }),
    tx({ bookingDate: '2026-11-03', amount: -1000, counterparty: 'Bar Pepe' }),
    tx({ bookingDate: '2026-11-04', amount: -1500, counterparty: 'Bar Pepe', category: 'ocio', categorySource: 'user' }),
    tx({ bookingDate: '2026-11-05', amount: -999, counterparty: 'Spotify', category: 'ocio', categorySource: 'ai' }),
    tx({ bookingDate: '2026-11-06', amount: -800, counterparty: 'Tienda rara', category: 'compras', categorySource: 'ai' })
  ]
  const { changes } = planCategories(ts, { today: '2026-12-16', rules: cleanRules([{ key: 'bar pepe', category: 'ocio' }, { key: 'x', category: 'BAD!' }]) })
  expect(Object.fromEntries(changes)).toEqual({ [ts[0]!.id]: 'supermercado', [ts[1]!.id]: 'ocio', [ts[3]!.id]: 'suscripciones' })
})

test('analyse: months in and out, the usual, recurring charges and what stands out', () => {
  const ts: Txn[] = []
  // Aug (partial, left out of the usual) to Dec 2026: pay, rent, Netflix (price up in Dec), groceries, a move to savings.
  for (const m of ['2026-08', '2026-09', '2026-10', '2026-11', '2026-12']) {
    ts.push(tx({ bookingDate: `${m}-01`, amount: -90000, counterparty: 'Alquiler piso' }))
    ts.push(tx({ bookingDate: `${m}-05`, amount: m === '2026-12' ? -1799 : -1299, counterparty: 'NETFLIX.COM' }))
    ts.push(tx({ bookingDate: `${m}-10`, amount: m === '2026-11' ? -48000 : -18000, counterparty: 'Mercadona' }), tx({ bookingDate: `${m}-24`, amount: -12000, counterparty: 'Mercadona' }))
    if (m !== '2026-12') ts.push(tx({ bookingDate: `${m}-28`, amount: 250000, counterparty: 'ACME SPAIN SL', description: 'Nómina' }))
    ts.push(tx({ bookingDate: `${m}-12`, amount: -50000, account: 'n26', description: 'Traspaso a hucha' }), tx({ bookingDate: `${m}-12`, amount: 50000, account: 'tr' }))
  }
  ts.push(tx({ bookingDate: '2026-11-20', amount: -5000, currency: 'USD', counterparty: 'Shop US' }))
  const a = analyse(ts, { today: '2026-12-16', period: '2026-11', payslips: [slip({ year: 2026, month: 11, net: 2500 })], savings: new Set(['tr']) })
  expect(a.summary).toMatchObject({ income: 250000, spending: 90000 + 1299 + 60000, saving: 50000, fixed: 90000 + 1299 })
  expect(a.base).toMatchObject({ months: 2, spending: 90000 + 1299 + 30000, income: 250000 })
  expect(a.summary.categories.map(c => c.id)).toEqual(['vivienda', 'supermercado', 'suscripciones'])
  expect(a.missing).toEqual(['USD'])
  expect(a.recurring.map(r => [r.payee, r.every, r.amount])).toEqual([['Alquiler piso', 'month', 90000], ['NETFLIX.COM', 'month', 1799]])
  expect(a.recurring[1]!.change).toEqual({ from: 1299, to: 1799 })
  expect(a.pay.matches[0]).toMatchObject({ year: 2026, month: 11, status: 'ok' })
  expect(a.months.map(m => m.month)).toEqual(['2026-08', '2026-09', '2026-10', '2026-11'])
  const texts = a.insights.map(i => i.text)
  expect(texts).toContain('Has gastado {amount}, un {pct} más de lo habitual.')
  expect(a.insights.find(i => i.params?.category)).toMatchObject({ params: { category: 'supermercado', pct: '100 %' } })
  expect(texts).not.toContain('{payee} ha subido de {from} a {to}.') // news about now, not November
  expect(texts).toContain('La nómina de {period} llegó el {date}: {amount}, lo mismo que su líquido.')
  // The month in progress: a projection from what the usual month spends after today.
  const now = analyse(ts, { today: '2026-12-16' })
  expect(now.insights[0]!.text).toStartWith('Llevas {spent}')
  expect(now.insights.map(i => i.text)).toContain('{payee} ha subido de {from} a {to}.')
  expect(shiftMonth('2026-12', 1)).toBe('2027-01')
})

test('analyse: with real portfolios, buying and moving money to invest is saving, and nothing counts twice', () => {
  // N26 main → TR cash (both bank accounts): own money moving. TR's cash buys an ETF the TR portfolio (linked to it)
  // also lists; N26's main account pays an N26 (Upvest) buy; a dividend lands in TR's cash and in the portfolio; a
  // DEGIRO account (brokerage, no separate cash) gets a transfer and buys with it inside.
  const ts: Txn[] = [
    tx({ bookingDate: '2026-11-03', amount: -100000, account: 'n26', description: 'Transferencia a Trade Republic' }),
    tx({ bookingDate: '2026-11-03', amount: 100000, account: 'trcash', description: 'Incoming transfer' }),
    tx({ bookingDate: '2026-11-04', amount: -100100, account: 'trcash', description: 'Buy trade IE00B4L5Y983 iShares Core MSCI World' }),
    tx({ bookingDate: '2026-11-04', amount: -100100, account: 'tr', kind: 'buy', isin: 'IE00B4L5Y983', quantity: 9.5 }),
    tx({ bookingDate: '2026-11-10', amount: -10000, account: 'n26', counterparty: 'Upvest' }),
    tx({ bookingDate: '2026-11-11', amount: -10000, account: 'n26inv', kind: 'buy', isin: 'US0378331005', quantity: 0.5 }),
    tx({ bookingDate: '2026-11-20', amount: 3000, account: 'trcash', description: 'Dividend IE00B4L5Y983' }),
    tx({ bookingDate: '2026-11-20', amount: 3000, account: 'tr', kind: 'dividend', isin: 'IE00B4L5Y983' }),
    tx({ bookingDate: '2026-11-15', amount: -50000, account: 'n26', description: 'Traspaso a DEGIRO' }),
    tx({ bookingDate: '2026-11-15', amount: 50000, account: 'degiro', description: 'Ingreso' }),
    tx({ bookingDate: '2026-11-16', amount: -50000, account: 'degiro', kind: 'buy', isin: 'IE00B4L5Y983', quantity: 4.7 })
  ]
  const portfolios = new Map([['tr', 'trcash'], ['n26inv', 'n26']])
  const a = analyse(ts, { today: '2026-12-16', period: '2026-11', savings: new Set(['tr', 'n26inv', 'degiro']), portfolios })
  expect(a.summary).toMatchObject({ saving: 100100 + 10000 + 50000, income: 3000, spending: 0 })
  // The cash side is filed as what it is; the user's own filing wins.
  const { changes } = planCategories(ts, { today: '2026-12-16', portfolios })
  expect(changes.get(ts[2]!.id)).toBe('inversion')
  expect(changes.get(ts[4]!.id)).toBe('inversion')
  expect(changes.get(ts[6]!.id)).toBe('ingresos')
  const mine = ts.map(t => t.id === ts[2]!.id ? { ...t, category: 'otros', categorySource: 'user' as const } : t)
  expect(planCategories(mine, { today: '2026-12-16', portfolios }).changes.has(ts[2]!.id)).toBe(false)
  // Without the links the old behaviour: buys anywhere are saving.
  expect(analyse([ts[3]!], { today: '2026-12-16', period: '2026-11' }).summary.saving).toBe(100100)
})

test('analyse: money in filed as investment is income, unless it sells a portfolio in the app', () => {
  const ts: Txn[] = [
    // A stock plan's share sale and dividend paid to the bank, filed Inversión by the user; money sent to invest.
    tx({ bookingDate: '2026-06-05', amount: 2578220, counterparty: 'Computershare', category: 'inversion', categorySource: 'user' }),
    tx({ bookingDate: '2026-06-11', amount: 19324, counterparty: 'Computershare', category: 'inversion', categorySource: 'user' }),
    tx({ bookingDate: '2026-06-20', amount: -401589, category: 'inversion', categorySource: 'user' }),
    // An ETF of the Trade Republic portfolio sold: its cash comes back out of savings.
    tx({ bookingDate: '2026-06-25', amount: 50000, account: 'trcash', description: 'Sell trade IE00B4L5Y983' }),
    tx({ bookingDate: '2026-06-25', amount: 50000, account: 'tr', kind: 'sell', isin: 'IE00B4L5Y983', quantity: 4 })
  ]
  const o = { today: '2026-12-16', period: '2026-06', portfolios: new Map([['tr', 'trcash']]), savings: new Set(['tr']) }
  expect(analyse(ts, o).summary).toMatchObject({ income: 2578220 + 19324, saving: 401589 - 50000, spending: 0 })
  expect(analysisItems(ts, o, { bucket: 'saving' }).total).toBe(401589 - 50000)
})

test('isUser: the first name and another of the user\'s names, as whole words; never a one-word name', () => {
  const me = isUser('Elias Ruiz Monserrat')
  expect(me({ counterparty: 'ELIAS RUIZ MONSERRAT', description: '' })).toBe(true)
  expect(me({ counterparty: 'Ruiz Monserrat, Elias', description: '' })).toBe(true)
  expect(me({ counterparty: 'Pedro Ruiz Monserrat', description: '' })).toBe(false) // a relative
  expect(me({ counterparty: 'Eliasruiz Shop', description: '' })).toBe(false)
  expect(me({ counterparty: '', description: 'Transferencia a Elias Ruiz' })).toBe(true)
  expect(me({ counterparty: '', description: 'Compra ELIAS RUIZ MERCADONA' })).toBe(false) // not a transfer: a card's text with the holder
  expect(isUser('Elias')({ counterparty: 'Elias', description: '' })).toBe(false)
})

test('cards: a charge paying a statement the app doesn\'t have stays spending; the card\'s side is still no income', () => {
  const cards = new Set(['amex'])
  const accounts = [
    { id: 'bbva', type: 'checking' as const, name: 'Cuenta', institution: { name: 'BBVA' } },
    { id: 'amex', type: 'card' as const, name: 'Platinum', institution: { name: 'American Express' } }
  ]
  // The card's CSV starts on 16 May with April's statement being paid: April's purchases aren't in the app.
  const recibo = tx({ bookingDate: '2026-05-18', amount: 219952, account: 'amex', description: 'RECIBO ENVIADO A SU BANCO.' })
  const adeudo = tx({ bookingDate: '2026-05-19', amount: -219952, account: 'bbva', counterparty: 'ADEUDO AMERICAN EXPRESS' })
  const buy = tx({ bookingDate: '2026-05-20', amount: -4000, account: 'amex', counterparty: 'Mercadona' })
  // A month on, the card has the statement this charge pays: they pair.
  const recibo2 = tx({ bookingDate: '2026-06-18', amount: 4000, account: 'amex', description: 'RECIBO ENVIADO A SU BANCO.' })
  const adeudo2 = tx({ bookingDate: '2026-06-19', amount: -4000, account: 'bbva', counterparty: 'ADEUDO AMERICAN EXPRESS' })
  const ts = [recibo, adeudo, buy, recibo2, adeudo2]
  expect([...ownTransfers(ts, '', cards).keys()].sort()).toEqual([recibo2.id, adeudo2.id].sort())
  const may = analyse(ts, { today: '2026-07-01', period: '2026-05', cards, accounts }).summary
  expect(may).toMatchObject({ spending: 219952 + 4000, income: 0 })
  expect(analyse(ts, { today: '2026-07-01', period: '2026-06', cards, accounts }).summary).toMatchObject({ spending: 0, income: 0 })
})

test('moving money: to the user by name and paying a card in the app is «Entre tus cuentas», not spending', () => {
  const accounts = [
    { id: 'n26', type: 'checking' as const, name: 'Cuenta', institution: { name: 'N26' } },
    { id: 'amex', type: 'card' as const, name: 'Platinum', institution: { name: 'American Express' } },
    { id: 'n26card', type: 'card' as const, name: 'Tarjeta N26', institution: { name: 'N26' } }
  ]
  const ts = [
    tx({ bookingDate: '2026-09-01', amount: -2000, account: 'amex', counterparty: 'Mercadona' }), // the card's data starts
    tx({ bookingDate: '2026-09-05', amount: -30000, account: 'n26', counterparty: 'AMERICAN EXPRESS EUROPE SA' }), // pays August: not in the app
    tx({ bookingDate: '2026-10-05', amount: -31000, account: 'n26', counterparty: 'AMERICAN EXPRESS EUROPE SA' }),
    tx({ bookingDate: '2026-10-07', amount: -500000, account: 'n26', counterparty: 'Elias Ruiz Monserrat' }),
    tx({ bookingDate: '2026-10-09', amount: 100000, account: 'n26', counterparty: 'ELIAS RUIZ MONSERRAT' }),
    tx({ bookingDate: '2026-09-01', amount: -100, account: 'n26card', counterparty: 'Bar' }),
    tx({ bookingDate: '2026-10-10', amount: -4000, account: 'n26', counterparty: 'N26 GMBH', description: 'Cuota' }), // the bank's own fee, not a card
    tx({ bookingDate: '2026-10-11', amount: -6000, account: 'n26', counterparty: 'N26', description: 'Liquidacion tarjeta credito' })
  ]
  expect(cardIssuers(accounts, ts).map(i => [i.account, i.since, i.strict])).toEqual([['amex', '2026-09-21', false], ['n26card', '2026-09-21', true]])
  const { changes } = planCategories(ts, { today: '2026-12-16', userName: 'Elias Ruiz Monserrat', accounts })
  expect(ts.map(t => changes.get(t.id) ?? null)).toEqual(['supermercado', null, 'transferencias', 'transferencias', 'transferencias', 'restaurantes', null, 'transferencias'])
  // Without the card in the app, its charge is spending.
  expect(planCategories(ts, { today: '2026-12-16', accounts: accounts.filter(a => a.id !== 'amex') }).changes.get(ts[2]!.id)).toBeUndefined()

  const a = analyse(ts, { today: '2026-12-16', period: '2026-10', userName: 'Elias Ruiz Monserrat', accounts })
  expect(a.summary).toMatchObject({ spending: 4000, income: 0, moved: 31000 + 500000 + 6000 })
  expect(a.summary.moves.map(m => [m.payee, m.amount])).toEqual([['Elias Ruiz Monserrat', 500000], ['AMERICAN EXPRESS EUROPE SA', 31000], ['N26', 6000]])
  const moved = analysisItems(ts, { today: '2026-12-16', period: '2026-10', userName: 'Elias Ruiz Monserrat', accounts }, { bucket: 'moved' })
  expect(moved.total).toBe(537000)
  expect(moved.items.map(t => t.id)).toEqual([ts[7]!.id, ts[3]!.id, ts[2]!.id])
  const fees = analysisItems(ts, { today: '2026-12-16', period: '2026-10', userName: 'Elias Ruiz Monserrat', accounts }, { bucket: 'spending', category: '-' })
  expect(fees.items.map(t => [t.id, t.bucket, t.eur])).toEqual([[ts[6]!.id, 'spending', -4000]])
})

test('payeeHistory: totals, month by month, its rhythm and the next charge', () => {
  const ts = ['2026-08-28', '2026-09-28', '2026-10-28', '2026-11-28'].map((d, i) => tx({ bookingDate: d, amount: -(55000 + i * 100), counterparty: 'Marcos Sanchez Bueno' }))
  ts.push(tx({ bookingDate: '2026-10-02', amount: 2000, counterparty: 'Marcos Sanchez Bueno' }))
  const h = payeeHistory(ts, '2026-12-16')!
  expect(h).toMatchObject({ key: 'marcos sanchez', payee: 'Marcos Sanchez Bueno', count: 5, out: 220600, in: 2000, dir: 'out', average: 55150, thisYear: 220600, first: '2026-08-28', last: '2026-11-28', every: 'month', active: true })
  expect(h.next).toEqual({ date: '2026-12-29', amount: 55200 })
  expect(h.yearly).toBe(55200 * 12)
  expect(h.months.map(m => [m.month, m.out, m.in, m.count])).toEqual([['2026-08', 55000, 0, 1], ['2026-09', 55100, 0, 1], ['2026-10', 55200, 2000, 2], ['2026-11', 55300, 0, 1], ['2026-12', 0, 0, 0]])
  expect(h.weeks).toBeUndefined()
  expect(h.ids[0]).toBe(ts[3]!.id)
  // Weekly: week by week too.
  const coffee = Array.from({ length: 10 }, (_, i) => tx({ bookingDate: `2026-${i < 4 ? '10' : '11'}-${String(1 + (i % 4) * 7).padStart(2, '0')}`, amount: -250, counterparty: 'Cafe Pepe' }))
  const w = payeeHistory(coffee, '2026-12-16')!
  expect(w.weeks?.length).toBe(26)
  expect(w.weeks!.at(-1)!.week).toBe('2026-12-14')
  expect(w.weeks!.reduce((n, x) => n + x.count, 0)).toBe(10)
  expect(payeeHistory([], '2026-12-16')).toBeUndefined()
})

test('recurring: found by rhythm, marked by the user (and unmarked), the next 90 days and month by month', () => {
  const ts = ['2026-09-05', '2026-10-05', '2026-11-05', '2026-12-05'].map(d => tx({ bookingDate: d, amount: -1299, counterparty: 'NETFLIX.COM' }))
  ts.push(tx({ bookingDate: '2026-12-10', amount: -4500, counterparty: 'Gimnasio Sol' }), tx({ bookingDate: '2026-12-11', amount: -900, counterparty: 'Bar Pepe' }))
  const found = recurringView(ts, { today: '2026-12-16' })
  expect(found.items.map(r => [r.payee, r.source])).toEqual([['NETFLIX.COM', 'auto']])
  // The gym was paid once: the user says it's monthly; Netflix isn't recurring for them.
  const v = recurringView(ts, { today: '2026-12-16', recurring: { 'gimnasio sol': 'month', netflix: null } })
  expect(v.items.map(r => [r.payee, r.every, r.next, r.monthly, r.source])).toEqual([['Gimnasio Sol', 'month', '2027-01-10', 4500, 'user']])
  expect(v.upcoming.map(u => u.date)).toEqual(['2027-01-10', '2027-02-10', '2027-03-10'])
  expect(v.monthly).toBe(4500)
  expect(v.months.at(-1)).toEqual({ month: '2026-12', total: 4500, count: 1 })
  expect(v.years).toEqual([{ year: '2026', total: 4500, count: 1 }])
  expect(v.past.map(p => p.payee)).toEqual(['Gimnasio Sol'])
  expect([stepDay('2026-01-31', 'month'), stepDay('2026-01-31', 'month', 2), stepDay('2026-11-30', 'quarter'), stepDay('2026-12-28', 'week')]).toEqual(['2026-02-28', '2026-03-31', '2027-02-28', '2027-01-04'])
})

test('recurring: only some amounts, from a day on, other names joined, and the price over time', () => {
  // Amazon: Prime every month among other purchases (one on a credit card); Disney+ under two names, with a price rise.
  const card = 'card-1'
  const ts = ['2026-08-03', '2026-09-03', '2026-10-03', '2026-11-03', '2026-12-03'].map(d => tx({ bookingDate: d, amount: -499, counterparty: 'AMAZON PRIME' }))
  ts.push(tx({ bookingDate: '2026-10-15', amount: -2599, counterparty: 'AMAZON PRIME', account: card }), tx({ bookingDate: '2026-11-20', amount: -3999, counterparty: 'AMAZON PRIME' }))
  ts.push(...['2026-08-10', '2026-09-10'].map(d => tx({ bookingDate: d, amount: -899, counterparty: 'Disney Plus' })),
    ...['2026-10-10', '2026-11-10', '2026-12-10'].map(d => tx({ bookingDate: d, amount: -1099, counterparty: 'DISNEYPLUS.COM', account: card })))
  const amazon = merchantKey(ts[0]!), disney = merchantKey(ts.at(-1)!), disneyOld = merchantKey(ts.at(-5)!)
  expect(disney).not.toBe(disneyOld)
  const rules = cleanRecurringRules({
    [amazon]: { every: 'month', amounts: [499, 'x', -3] },
    [disney]: { every: 'month', keys: [disneyOld, disney, 7] },
    bad: { every: 'daily' }
  })
  expect(rules).toEqual({ [amazon]: { every: 'month', amounts: [499] }, [disney]: { every: 'month', keys: [disneyOld] } })
  const v = recurringView(ts, { today: '2026-12-16', recurring: rules })
  const a = v.items.find(i => i.key === amazon)!, d = v.items.find(i => i.key === disney)!
  // Only Prime counts; the purchases don't, in the list, the calendar's charges or the fixed spending.
  expect([a.count, a.amount, a.next]).toEqual([5, 499, '2027-01-03'])
  expect(v.past.filter(p => p.key === amazon).map(p => p.amount)).toEqual([499, 499, 499, 499, 499])
  // Both names are one payment: its charges show the price going from 8,99 to 10,99.
  expect([d.count, d.amount]).toEqual([5, 1099])
  expect(d.charges.map(c => c.amount)).toEqual([899, 899, 1099, 1099, 1099])
  // It comes out of the card, where its last charge was.
  expect(d.account).toBe(card)
  expect(v.items.some(i => i.key === disneyOld)).toBe(false)
  const fixed = analysisItems(ts, { today: '2026-12-16', period: '2026-11', recurring: rules }, { bucket: 'fixed' })
  expect(fixed.items.map(t => -t.amount)).toEqual([1099, 499])
  // Only from October: the charges before don't count.
  const late = recurringView(ts, { today: '2026-12-16', recurring: cleanRecurringRules({ [amazon]: { every: 'month', amounts: [499], from: '2026-10-01' } }) })
  expect(late.items.find(i => i.key === amazon)!.count).toBe(3)
})

test('recurring: subscriptions the user adds by hand join the list, the totals, the history and the next days', () => {
  const subs = cleanSubscriptions([
    { id: 'spot', name: ' Spotify ', amount: 1099, every: 'month', start: '2026-10-31', domain: 'https://www.Spotify.com/es', account: 'card-1' },
    { id: 'gym', name: 'Gimnasio', amount: 4000, every: 'month', start: '2027-01-15', category: 'salud' },
    { id: 'bad', name: 'Sin importe', amount: 0, every: 'month', start: '2026-01-01' },
    { id: 'x', name: 'Fecha mala', amount: 100, every: 'month', start: '2026-02-30x' },
    { id: 'y', name: 'Diario', amount: 100, every: 'day', start: '2026-01-01' }
  ])
  expect(subs.map(s => s.id)).toEqual(['spot', 'gym'])
  expect(subs[0]).toMatchObject({ name: 'Spotify', domain: 'spotify.com' })
  const v = recurringView([], { today: '2026-12-17', subscriptions: subs })
  const spot = v.items.find(i => i.id === 'spot')!
  // Charged 31 Oct and 30 Nov (the month's last day), next on the 31st; the gym starts next month.
  expect(spot).toMatchObject({ key: 'sub:spot', source: 'manual', count: 2, last: '2026-11-30', next: '2026-12-31', monthly: 1099, account: 'card-1' })
  expect(v.items.find(i => i.id === 'gym')).toMatchObject({ count: 0, last: '', next: '2027-01-15', category: 'salud' })
  expect(v.monthly).toBe(5099)
  expect(v.past.map(p => p.date)).toEqual(['2026-11-30', '2026-10-31'])
  expect(v.months.map(m => [m.month, m.total])).toEqual([['2026-10', 1099], ['2026-11', 1099], ['2026-12', 0]])
  expect(v.upcoming.slice(0, 3).map(u => [u.date, u.key])).toEqual([['2026-12-31', 'sub:spot'], ['2027-01-15', 'sub:gym'], ['2027-01-31', 'sub:spot']])
})
