// Parity fixtures for money.ts and statements.ts (build.ts writes them as money.json and statements.json): amounts,
// keys, merging, sums, net worth, euros at a day's rate, what people type, and Norma 43 and CSV files as banks write
// them. Every account, name and movement here is made up.
import * as analysis from '../../shared/utils/analysis'
import * as money from '../../shared/utils/money'
import * as statements from '../../shared/utils/statements'

type TryIt = (fn: () => unknown) => { value: unknown } | { error: string }
const account = (id: string, x: Partial<money.Account> = {}): money.Account =>
  ({ id, provider: 'manual', name: id, type: 'checking', currency: 'EUR', balance: null, inNetWorth: true, hidden: false, archived: false, ...x })
const txn = (id: string, x: Partial<money.Txn> = {}): money.Txn =>
  ({ id, account: 'a1', externalId: id, kind: 'payment', status: 'booked', amount: -1000, currency: 'EUR', bookingDate: '2026-11-03', description: 'Compra', counterparty: '', tags: [], note: '', ...x })
const row = (x: Partial<money.Incoming>): money.Incoming =>
  ({ externalId: '', kind: 'payment', status: 'booked', amount: -150, currency: 'EUR', bookingDate: '2026-11-03', description: '', counterparty: '', ...x })

export function moneyFixtures(tryIt: TryIt) {
  const accounts = [
    account('cuenta', { balance: 152_030 }), account('tarjeta', { type: 'card', balance: -32_050 }),
    account('paypal', { type: 'wallet', currency: 'XXX', balances: [{ currency: 'USD', amount: 10_000 }, { currency: 'EUR', amount: 2_000 }] }),
    account('hipoteca', { type: 'loan', balance: -15_000_000, inNetWorth: false }), account('vieja', { balance: 99_999, archived: true }),
    account('libras', { type: 'savings', currency: 'GBP', balance: 50_000 }), account('nueva', { balance: null })
  ]
  const rates = { USD: 0.92, GBP: 0 }
  const dayRates: money.DayRates = { USD: [['2026-11-02', 0.9], ['2026-11-05', 0.95]] }
  const foreignTs = [
    txn('t1', { amount: 2_500 }), txn('t2', { currency: 'USD', amount: -1_000, original: { amount: -950, currency: 'EUR' } }),
    txn('t3', { currency: 'USD', amount: -1_234, bookingDate: '2026-11-04' }), txn('t4', { currency: 'USD', amount: 10_000, bookingDate: '2026-11-01' }),
    txn('t5', { currency: 'GBP', amount: -500 }), txn('t6', { currency: 'USD', amount: 333, bookingDate: '2026-12-24' })
  ]
  const stored = [
    txn('s1', { externalId: 'e1', amount: -1_230, description: 'MERCADONA' }),
    txn('s2', { externalId: 'p1', status: 'pending', amount: -4_500, bookingDate: '2026-11-10', category: 'ocio', categorySource: 'user', note: 'Cine', tags: ['amigos'] }),
    txn('s3', { externalId: 'p2', status: 'pending', amount: -800, bookingDate: '2026-11-11' }),
    txn('s4', { externalId: 'p3', status: 'pending', amount: -100, bookingDate: '2026-10-20' }),
    txn('s5', { externalId: 'e5', kind: 'buy', amount: -2_000, original: { amount: -2_200, currency: 'USD' }, quantity: 1.5, price: 1333.33 }),
    txn('s6', { externalId: 'p6', status: 'pending', amount: -300, bookingDate: '2026-11-15', subcategories: ['trabajo'] })
  ]
  const incoming = [
    row({ externalId: 'e1', amount: -1_230, description: 'MERCADONA VALENCIA', counterparty: 'Mercadona' }),
    row({ externalId: 'e9', amount: -4_500, bookingDate: '2026-11-12', description: 'CINES' }),
    row({ externalId: 'e9b', amount: -4_500, bookingDate: '2026-11-13', description: 'CINES 2' }),
    row({ externalId: 'e7', amount: -1, bookingDate: '2026-11-14', description: 'primera copia' }),
    row({ externalId: 'e7', amount: -2, bookingDate: '2026-11-14', description: 'última copia' }),
    row({ externalId: 'e5', kind: 'buy', amount: -2_000, original: { amount: -2_200, currency: 'USD' }, description: 'Compra', quantity: 1.5, price: 1333.33 }),
    row({ externalId: 'e6', status: 'pending', amount: -800, bookingDate: '2026-11-11', valueDate: '2026-11-12', description: 'Pendiente', isin: 'IE00BK5BQT80' }),
    row({ externalId: 'e10', amount: -300, bookingDate: '2026-11-16', description: 'TAXI' })
  ]
  // tests/money.test.ts's cases, then the end of February, a leap year, a repay dated after today and a long gap.
  const amex = account('amex', { type: 'card', balance: -37_200, repay: { from: 'bbva', last: '2026-10-31' } })
  const paid = (last: string) => ({ ...amex, repay: { from: 'bbva', last } })
  const nextCharges: [money.Account, string][] = [
    [amex, '2026-11-15'], [amex, '2026-12-01'], [paid('2026-12-05'), '2026-12-05'], [{ ...amex, balance: 0 }, '2026-11-15'],
    [{ ...amex, repay: undefined }, '2026-11-15'], [{ ...amex, type: 'checking' }, '2026-11-15'], [{ ...amex, balance: null }, '2026-11-15'],
    [{ ...amex, type: 'loan' }, '2026-11-15'], [paid('2027-01-31'), '2027-02-01'], [paid('2028-01-30'), '2028-02-10'],
    [paid('2026-12-20'), '2026-12-19'], [paid('2026-01-15'), '2026-11-20'], [{ ...amex, currency: 'USD' }, '2026-11-15']
  ]
  const rows = [
    row({ description: 'CAFÉ Bar Pepe' }), row({ description: 'café  bar pepe!' }), row({ description: 'Otro', externalId: 'ya-tiene' }), row({ description: 'CAFÉ Bar Pepe' })
  ]
  return {
    accountTypes: money.ACCOUNT_TYPES,
    categories: money.TXN_CATEGORIES,
    exponent: ['EUR', 'eur', 'JPY', 'jpy', 'KWD', 'CLF', 'XXX', 'USDT', '', 'BTC', 'E1R'].map(c => [c, money.exponent(c)]),
    toMinor: ([
      ['12.30', 'EUR', '.'], ['-1234.56', 'EUR', '.'], ['1.234,56', 'EUR', ','], ['1,234.56', 'EUR', '.'], ['1234,5', 'EUR', ','], ['(12.00)', 'EUR', '.'],
      ['12.00-', 'EUR', '.'], ['+3', 'EUR', '.'], ['0.005', 'EUR', '.'], ['-0.005', 'EUR', '.'], ['0.004', 'EUR', '.'], ['12.345', 'JPY', '.'],
      ['1.2345', 'KWD', '.'], ['  1 234,50 € ', 'EUR', ','], ['$12.5', 'USD', '.'], ['£-3.10', 'GBP', '.'], ['abc', 'EUR', '.'], ['', 'EUR', '.'],
      ['.', 'EUR', '.'], ['.5', 'EUR', '.'], ['5.', 'EUR', '.'], ['1.2.3', 'EUR', '.'], ['-0', 'EUR', '.'], ['12,5', 'EUR', '.'],
      ['1 234,56', 'EUR', ','], ['99999999999.99', 'EUR', '.'], ['(+12)', 'EUR', '.'], ['1.234.567,891', 'EUR', ',']
    ] as const).map(([v, c, d]) => [v, c, d, money.toMinor(v, c, d)]),
    toMinorNumbers: [12.3, -0.1, 0.1 + 0.2, 1e21, 2.675, 1234.5678, -1.005, 0, 19.999].map(v => [v, money.toMinor(v)]),
    typedAmount: ['12,50', '1.234,5', '12.50', '12.5', '1.234', '1,234.56', ' 7.05 ', 'x', '3.1.25'].map(t => [t, money.typedAmount(t)]),
    fmtMoney: ([
      [0, 'EUR', false], [0, 'EUR', true], [1234, 'EUR', false], [-123456, 'EUR', false], [123456, 'EUR', true], [-123456, 'EUR', true],
      [1234567890, 'EUR', false], [123456, 'USD', false], [123456, 'GBP', false], [1234, 'JPY', false], [1234, 'KWD', false], [1234, 'XXX', false],
      [1234, 'eur', false], [1234, 'jpy', false], [1234, 'USDT', false], [5, 'EUR', false], [-5, 'CHF', true]
    ] as const).map(([m, c, signed]) => [m, c, signed, money.fmtMoney(m, c, signed)]),
    keyOf: [
      { bookingDate: '2026-11-03', amount: -1230, description: 'COMPRA MERCADONA, S.A. Nº 123', counterparty: 'Mercadona' },
      { bookingDate: '2026-11-03', amount: 0, description: 'Café  Bar ÑANDÚ', counterparty: '  ' },
      { bookingDate: '2026-11-03', amount: 99, description: 'ＦＵＬＬ　ＷＩＤＴＨ ½', counterparty: 'İstanbul ΣΟΦΟΣ' },
      { bookingDate: '2026-11-03', amount: -1, description: '☕ coffee 😀 x'.repeat(10), counterparty: 'x'.repeat(100) }
    ].map((t, i) => [t, i + 1, money.keyOf(t, i + 1)]),
    keyRows: { rows, output: money.keyRows(rows) },
    merge: [
      { stored, incoming, from: '2026-11-01' },
      { stored, incoming: [], from: '2026-11-01' },
      { stored, incoming: incoming.slice(0, 1), from: '2026-11-11' }
    ].map(c => ({ ...c, output: money.mergeTransactions(c.stored, c.incoming, c.from) })),
    inOut: { ts: foreignTs, output: money.inOut(foreignTs) },
    accounts,
    rates,
    dayRates,
    balancesOf: accounts.map(a => money.balancesOf(a)),
    accountInEuros: accounts.map(a => money.accountInEuros(a, rates)),
    netWorth: money.netWorth(accounts, rates),
    netWorthNoRates: money.netWorth(accounts),
    rateOn: ['2026-11-01', '2026-11-02', '2026-11-04', '2026-11-05', '2026-12-01'].flatMap(d => ['USD', 'GBP', 'EUR'].map(c => [c, d, money.rateOn(dayRates, c, d) ?? null])),
    inEuros: foreignTs.map(t => money.inEuros(t, dayRates) ?? null),
    inOutEuros: money.inOutEuros(foreignTs, dayRates),
    foreign: ['EUR', 'USD', 'XXX', 'usd', 'US', 'GBP'].map(c => [c, money.foreign(c)]),
    nextCharge: nextCharges.map(([a, today]) => [a, today, money.nextCharge(a, today)]),
    cleanAccount: ([
      [{ name: '  Efectivo  ', type: 'cash', currency: 'eur', balance: 5000 }, false], [{ name: 'Sin tipo' }, false], [{ name: '', type: 'cash' }, false],
      [{ name: 'x'.repeat(90), type: 'card', currency: 'usd', balance: null, hidden: 1, archived: '', inNetWorth: 'sí', customName: null }, false],
      [{ name: 'Mala', type: 'cash', currency: 'EURO' }, false], [{ name: 'Mala', type: 'cash', balance: 12.5 }, false], [{ name: 'Mala', type: 'cash', balance: '100' }, false],
      [{ customName: '  Mi cuenta ', balance: '' }, true], [{ inNetWorth: false }, true], [{}, true], [null, false], [{ type: 'crypto' }, true], [{ currency: 7 }, true]
    ] as const).map(([x, partial]) => [x, partial, tryIt(() => money.cleanAccount(x, partial))]),
    cleanTxnEdit: [
      { category: '  Ocio ', note: 'Con Luis', tags: [' viaje ', 'viaje', '', 7, null, 'x'.repeat(40)] }, { category: null }, { note: null, kind: 'transfer' },
      { kind: 'gift' }, { tags: 'viaje' }, {}, null, { tags: Array.from({ length: 25 }, (_, i) => `t${i}`) }, { category: 'X'.repeat(50) },
      { subcategories: [' Tech ', 'tech', 'Software', 'no vale', '', null, 7, 'x'.repeat(41), 'a-b'] }, { category: 'ocio', addSubcategories: ['trabajo'] },
      { removeSubcategories: ['trabajo'], note: '' }, { subcategories: [], addSubcategories: ['x'] }, { subcategories: 'tech' },
      { addSubcategories: Array.from({ length: 12 }, (_, i) => `c${i}`) }
    ].map(x => [x, tryIt(() => money.cleanTxnEdit(x))]),
    ...payeeFixtures()
  }
}

/** analysis.ts's payee helpers the device ports (Payees.swift), and money.ts's own categories. */
function payeeFixtures() {
  const today = '2026-12-16'
  const named = [
    { counterparty: 'MERCADONA, S.A.', description: '' }, { counterparty: '', description: 'COMPRA TARJ. 5402XXXX MERCADONA VALENCIA' },
    { counterparty: '  Pago en AMAZON*2B3C  ', description: '' }, { counterparty: '', description: '12345 6789' }, { counterparty: '', description: '' },
    { counterparty: 'Café Señorío del Ñu & Co', description: '' }, { counterparty: 'İSTANBUL KEBAB', description: '' }, { counterparty: 'x'.repeat(100), description: '' }
  ]
  const monthly = ['2026-08-28', '2026-09-28', '2026-10-28', '2026-11-28'].map((d, i) => txn(`m${i}`, { bookingDate: d, amount: -(55_000 + i * 100), counterparty: 'Marcos Sanchez Bueno' }))
  const coffee = Array.from({ length: 10 }, (_, i) => txn(`c${i}`, { bookingDate: `2026-${i < 4 ? '10' : '11'}-${String(1 + (i % 4) * 7).padStart(2, '0')}`, amount: -250, counterparty: 'Cafe Pepe' }))
  const netflix = ['2026-07-05', '2026-08-05', '2026-09-05', '2026-10-05', '2026-11-05', '2026-12-05'].map((d, i) => txn(`n${i}`, { bookingDate: d, amount: i < 4 ? -1_299 : -1_399, counterparty: 'NETFLIX.COM' }))
  const salary = ['2025-11-27', '2025-12-26', '2026-01-28'].map((d, i) => txn(`s${i}`, { bookingDate: d, amount: 250_000, counterparty: 'ACME SL', category: 'ingresos' }))
  const rhythm = (list: { bookingDate: string, amount: number }[]) => list.map(t => ({ date: t.bookingDate, amount: Math.abs(t.amount) }))
  // One company from several accounts and banks (companyKeys), and what filing one or a merchant's categories changes.
  const keys = ['uber', 'uber eats', 'uber eats', 'uberx', 'google cloud', 'google', 'amazon prime', 'mercadona', '']
  const company = [
    txn('u1', { counterparty: 'UBER', bookingDate: '2026-11-01' }), txn('u2', { account: 'a2', counterparty: 'Uber Eats', bookingDate: '2026-11-20', category: 'restaurantes' }),
    txn('u3', { counterparty: 'UBER', bookingDate: '2026-11-20', category: 'transporte', subcategories: ['trabajo'] }), txn('u4', { counterparty: 'Uberx Taxis' }),
    txn('n1', { counterparty: 'NETFLIX.COM', bookingDate: '2026-10-05' }), txn('n2', { account: 'a2', counterparty: 'NETFLIX.COM', category: 'ocio', subcategories: ['ocio', 'tech'] }),
    txn('m1', { counterparty: 'Mercadona' }), txn('x1', { counterparty: '', description: '' })
  ]
  const profiles = [
    { key: 'uber', name: 'Uber', kind: 'business', source: 'user', categories: ['transporte', 'trabajo'], applyAll: true },
    { key: 'mercadona', name: 'Mercadona', kind: 'business', source: 'user', categories: ['supermercado'] },
    { key: 'netflix com', name: 'Netflix', kind: 'business', source: 'user', categories: ['suscripciones', 'tech'], applyAll: true },
    { key: 'netflix', name: 'Netflix', kind: 'business', source: 'user', categories: ['ocio'], applyAll: true }
  ] as const
  return {
    companyKeys: ['uber', 'uber eats', 'uberx', 'google cloud', 'amazon prime', 'amazon', '', 'bar', 'uber  eats'].map(k => [keys, k, analysis.companyKeys(keys, k)]),
    similarTxns: { ts: company, cases: ([[['u1'], { category: 'transporte' }], [['u4'], { category: 'transporte' }], [['u3'], { subcategories: ['trabajo'] }],
      [['u1', 'n1'], { category: '' }], [['n1'], { category: 'ocio', subcategories: ['tech'] }], [['x1'], { category: 'otros' }], [['m1'], {}]] as const)
      .map(([ids, change]) => [ids, change, analysis.similarTxns(company, [...ids], { ...change, subcategories: 'subcategories' in change ? [...change.subcategories] : undefined }).map(t => t.id)]) },
    merchantCategories: { ts: company, profiles, output: [...analysis.merchantCategories(company, profiles.map(p => ({ ...p, categories: [...p.categories] })) as any)].map(([id, v]) => [id, v.category ?? null, v.subcategories]) },
    payees: named.map(t => [t, analysis.payeeOf(t), analysis.merchantKey(t), analysis.payeeKey(t)]),
    cadence: [rhythm(monthly), rhythm(netflix), rhythm(salary), rhythm(coffee.slice(0, 4)), [{ date: '2026-01-01', amount: 10 }], rhythm(monthly.slice(0, 2))]
      .map(rs => [rs, analysis.cadence(rs, today) ?? null]),
    payeeHistory: [monthly, [...monthly, txn('r1', { bookingDate: '2026-10-02', amount: 2_000, counterparty: 'Marcos Sanchez Bueno' })], coffee, netflix, salary,
      [txn('u1', { currency: 'USD', amount: -500 }), txn('e1', { bookingDate: '2026-11-01' })], []]
      .map(ts => ({ ts, output: analysis.payeeHistory(ts, today) ?? null })),
    bucketOf: [txn('b1'), txn('b2', { amount: 100 }), txn('b3', { kind: 'transfer' }), txn('b4', { kind: 'buy' }), txn('b5', { kind: 'interest', amount: 5 }),
      txn('b6', { kind: 'dividend' }), txn('b7', { amount: 100, category: 'compras' })]
      .flatMap(t => [undefined, 'transferencias', 'ahorro', 'ingresos', 'ocio', 'mascotas'].map(c => [t.kind, t.amount, c ?? null, analysis.bucketOf(t, c)])),
    categoryId: ['Mascotas y Veterinário!', '  --Ñu--  ', 'x'.repeat(60), 'a-'.repeat(25), '!!', 'Ocio'].map(l => [l, money.categoryId(l)]),
    cleanCategories: [[{ label: ' Mascotas ' }, { label: 'mascotas' }, { label: 'Ocio' }, { label: 'Ñu', icon: 'i-lucide-dog' }, { label: '!!' },
      { label: 'Gym', icon: 'bad icon' }, null, { label: 7 }, { label: '  dos   espacios ' }],
      [{ id: 'tech', label: 'Tecnología', color: 'teal' }, { label: 'Tech' }, { id: 'x', label: 'tecnologia' }, { id: 'ocio', label: 'Mío', color: 'neon' }, { id: 'Bad Id', label: 'Regalos', color: 'pink' }, { id: 'a--b', label: 'Ab' }], 'no', null, Array.from({ length: 60 }, (_, i) => ({ label: `c${i}` }))]
      .map(x => [x, money.cleanCategories(x)])
  }
}

/** A Norma 43 line: fields as [value, width]; numbers right-aligned with zeros, text left-aligned with spaces. */
const n43 = (...fields: [string | number, number][]) => fields.map(([v, w]) => typeof v === 'number' ? String(v).padStart(w, '0') : v.padEnd(w, ' ')).join('').padEnd(80, ' ')
const head = (mask: string, sign: number, opening: number, name: string, currency = '978') =>
  n43(['11', 2], ['2100', 4], ['0418', 4], [`020005${mask}`, 10], ['261101', 6], ['261130', 6], [String(sign), 1], [opening, 14], [currency, 3], ['3', 1], [name, 26], ['', 3])
const move = (date: string, common: string, sign: number, amount: number, doc = '', ref1 = '', ref2 = '') =>
  n43(['22', 2], ['', 4], ['0418', 4], [date, 6], [date, 6], [common, 2], ['000', 3], [String(sign), 1], [amount, 14], [doc, 10], [ref1, 12], [ref2, 16])
const text = (code: string, a: string, b = '') => n43(['23', 2], [code, 2], [a, 38], [b, 38])
const abroad = (currency: string, amount: number) => n43(['24', 2], ['01', 2], [currency, 3], [amount, 14])
const end = (mask: string, sign: number, closing: number) =>
  n43(['33', 2], ['2100', 4], ['0418', 4], [`020005${mask}`, 10], [1, 5], [0, 14], [1, 5], [0, 14], [String(sign), 1], [closing, 14], ['978', 3])

export function statementFixtures() {
  const file = [
    head('1332', 2, 150_000, 'ANA GARCIA LOPEZ'),
    move('261103', '12', 1, 1_230, '0000000001', 'TARJ 1234'), text('01', 'MERCADONA VALENCIA', 'COMPRA CON TARJETA'), text('02', 'REF 998877'),
    move('261105', '02', 2, 220_000), text('01', 'ACME SL', 'NOMINA NOVIEMBRE'),
    move('261107', '12', 1, 950, '', 'AMAZON'), abroad('840', 1_000),
    move('261110', '09', 1, 50_000), text('01', 'COMPRA FONDOS'),
    move('261112', '17', 1, 300), move('261112', '17', 2, 12), move('261115', '08', 2, 4_500),
    move('261120', '12', 1, 150), move('261120', '12', 1, 150),
    move('2611XX', '12', 1, 999),
    end('1332', 2, 150_000 - 1_230 + 220_000 - 950 - 50_000 - 300 + 12 + 4_500 - 300),
    '',
    head('9876', 1, 2_000, 'ANA GARCIA TARJETA', '999'), move('261104', '12', 1, 4_000), text('01', 'GASOLINERA'), end('9876', 1, 99_999),
    n43(['88', 2], ['9999', 4])
  ].join('\r\n')
  const csvs: Record<string, string> = {
    bank: 'Cuenta;ES** **** 1332\n\nFecha;Fecha valor;Concepto;Beneficiario / Ordenante;Cargo;Abono;Saldo\n03/11/2026;03/11/2026;"COMPRA; MERCADONA";Mercadona;12,30;;1.487,70\n05/11/2026;05/11/2026;NOMINA;ACME SL;;2.200,00;3.687,70\n31/02/2026;;Fecha mala;;1,00;;\n06/11/2026;;Importe malo;;abc;;\n;;;;;;\nTotal;;;;13,30;2.200,00;\n07/11/2026;07/11/2026;"Dice ""hola""";;-5,00;;\n',
    n26: '"Booking Date","Value Date","Partner Name","Partner Iban",Type,"Payment Reference","Account Name","Amount (EUR)","Original Amount","Original Currency","Exchange Rate"\r\n2026-11-03,2026-11-03,"Café Bar",,Presentment,"Tarjeta","Cuenta principal",-1.50,,,\r\n2026-11-04,2026-11-04,"Amazon",,Presentment,,"Cuenta principal",-9.20,-10.00,USD,1.087\r\n2026-11-05,2026-11-05,ACME SL,ES0000000000000000000000,Income,Nomina,"Cuenta principal",2200.00,,,\r\n',
    degiro: 'Fecha,Hora,Fecha valor,Producto,ISIN,Descripción,Tipo,Variación,,Saldo,,ID Orden\n03-11-2026,09:00,03-11-2026,VANGUARD FTSE ALL-WORLD,IE00BK5BQT80,"Compra 2 Vanguard@110,5 EUR",,EUR,"-221,00",EUR,"779,00",abc\n03-11-2026,09:00,03-11-2026,VANGUARD FTSE ALL-WORLD,IE00BK5BQT80,Costes de transacción,,EUR,"-1,00",EUR,"778,00",abc\n04-11-2026,10:00,04-11-2026,APPLE INC,US0378331005,Dividendo,,USD,"0,96",USD,"0,96",\n04-11-2026,10:00,04-11-2026,APPLE INC,US0378331005,Retención del dividendo,,USD,"-0,14",USD,"0,82",\n05-11-2026,10:00,05-11-2026,,,Fondos del mercado monetario,,EUR,"0,00",EUR,"778,00",\n06-11-2026,10:00,06-11-2026,,,Retirada,,EUR,"-100,00",EUR,"678,00",\n',
    us: 'Date\tDescription\tAmount\n12/31/2026\tGROCERY\t-12.50\n01/02/2027\tREFUND\t3.00',
    pipes: '﻿Date|Memo|Debit|Credit\n2026-11-01|"a|b"|1.00|\n2026-11-02|c||2.5\n',
    none: 'a;b;c\n1;2;3\n',
    many: `Fecha;Importe\n${Array.from({ length: 23 }, () => 'mal;1').join('\n')}\n`,
    open: 'Fecha,Importe\n"2026-11-01,5\n',
    empty: '',
    amex: 'Fecha,Descripción,Importe,Detalles ampliados,Aparece en su Estado de Cuenta como,Dirección,Población/Provincia,Código postal,País,Referencia,Categoría\n15/06/2026,CUOTA MENSUAL DE LA TARJETA,"8,00",,CUOTA MENSUAL DE LA TARJETA,,,,,\'100\',\n11/06/2026,UNIQLO CASTELLANA       MADRID,"81,40",,UNIQLO CASTELLANA       MADRID,"PASEO 1\nMADRID",,28046,SPAIN,\'AT1\',Productos-Vestimenta\n18/05/2026,RECIBO ENVIADO A SU BANCO.,"-2199,52",,RECIBO ENVIADO A SU BANCO.,,,,,\'101\','
  }
  // A card's file: guessed as one, and columns sent back without `negate` (the app's, up to build 16) or with it.
  const cardText = 'Date,Description,Amount\n2026-06-01,SHOP,12.00\n2026-06-02,CAFE,3.50\n2026-06-03,PAYMENT THANK YOU,-15.50'
  const { negate: _, ...amexSent } = statements.guessMapping(statements.parseCsv(csvs.amex!))!
  const cards = ([
    [cardText, true, null], [cardText, false, null], [cardText, true, statements.guessMapping(statements.parseCsv(cardText))!],
    [csvs.amex!, false, amexSent], [csvs.amex!, false, { ...amexSent, negate: false }], [csvs.amex!, true, { ...amexSent, negate: true }]
  ] as const).map(([text, card, mapping]) => ({ text, card, mapping, output: statements.parseStatement(text, { mapping: mapping ?? undefined, card }) }))
  // Movements stored backwards: turned round with their keys, and a card's import that is mostly money in found.
  const t = (id: string, amount: number, importId: string | null, account = 'amex') => ({ id, account, amount, ...(importId && { importId }), bookingDate: `2026-06-0${id.length}` })
  const backwards = ['a', 'bb', 'ccc', 'dddd', 'eeeee'].map((id, i) => t(id, i === 4 ? -219952 : 1000, 'csv'))
  const right = ['f', 'gg', 'hhh', 'iiii', 'jjjjj'].map((id, i) => t(id, i === 4 ? 219952 : -1000, 'pdf'))
  const older = ['l', 'mm', 'nnn', 'oooo', 'ppppp', 'qqqqqq'].map(id => t(id, 500, 'old'))
  const backTs = [...backwards, ...right, ...older, ...backwards.map(x => ({ ...x, id: `${x.id}2`, account: 'bank', importId: 'n43' })), t('k', 5, null), ...['r', 'ss', 'ttt', 'uuuu'].map(id => t(id, 100, 'few'))]
  const turn = [
    ...statements.parseStatement(cardText).rows,
    { amount: -500, bookingDate: '2026-06-01', externalId: 'bank-id-1', original: { amount: -600, currency: 'USD' } },
    { amount: 700, bookingDate: '2026-06-02', externalId: '' }
  ]
  const userMapping: statements.CsvMapping = { header: 0, date: 0, description: 1, amount: 2, decimal: ',', dates: 'dmy', defaultCurrency: 'usd' }
  const userText = 'x;y;z\n1/2/2026;Algo;"1.234,5"\n'
  return {
    isNorma43: [file, `﻿${file}`, csvs.bank, file.replace(/^11/, '12'), file.slice(0, 40)].map(t => [t, statements.isNorma43(t)]),
    norma43: [undefined, '9876', '0000'].map(pick => ({ text: file, pick: pick ?? null, output: statements.parseNorma43(file, pick) })),
    notNorma43: statements.parseNorma43('hola\n'),
    csv: Object.fromEntries(Object.entries(csvs).map(([k, t]) => {
      const rows = statements.parseCsv(t)
      return [k, { text: t, rows, mapping: statements.guessMapping(rows) ?? null, parsed: statements.parseStatement(t) }]
    })),
    userMapping: { text: userText, mapping: userMapping, currency: 'GBP', output: statements.parseStatement(userText, { mapping: userMapping, currency: 'GBP' }) },
    statementCurrency: statements.parseStatement(csvs.us!, { currency: 'USD' }),
    cards,
    backwards: { ts: backTs, cards: ['amex'], output: statements.backwardsImports(backTs, new Set(['amex'])) },
    turnedRound: turn.map(r => [r, statements.turnedRound(r)]),
    readDate: ([
      ['15/03/2026', 'dmy'], ['2026-03-15', 'ymd'], ['15.03.26', 'dmy'], ['03/15/2026', 'mdy'], ['31/02/2026', 'dmy'], ['2026-03-15T10:00:00', 'ymd'],
      ['15/03/2026 10:00', 'dmy'], ['1/2/2026', 'dmy'], ['15/3', 'dmy'], ['', 'dmy'], ['aa/bb/cccc', 'dmy'], ['29/02/2024', 'dmy'], ['29/02/2025', 'dmy'],
      ['1/+2/2026', 'dmy'], ['2026-1-5', 'ymd']
    ] as const).map(([v, o]) => [v, o, statements.readDate(v, o)]),
    statementText: [[0xEF, 0xBB, 0xBF, 0x43, 0x61, 0x66, 0xC3, 0xA9], [0x43, 0x61, 0xF1, 0x61, 0x80, 0x81, 0x9F, 0x41], [0xFF, 0xFE, 0x41]]
      .map(b => [b, statements.statementText(new Uint8Array(b))])
  }
}
