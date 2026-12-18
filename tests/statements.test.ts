import { expect, test } from 'bun:test'
import { backwardsImports, guessMapping, parseCsv, parseNorma43, parseStatement, readDate, statementText, fromAiStatement, redactStatement, turnedRound } from '../shared/utils/statements'

// A Norma 43 statement built field by field (made-up account and amounts), so the test shows the layout.
const pad = (s: string | number, n: number, c = '0') => String(s).padStart(n, c)
const txt = (s: string, n: number) => s.padEnd(n, ' ')
const r11 = (account: string, opening: number, name: string) => `11${'0049'}${'1500'}${account}260301260331${opening < 0 ? 1 : 2}${pad(Math.abs(opening), 14)}9783${txt(name, 26)}   `
const r22 = (date: string, common: string, cents: number, doc = '', ref1 = '', ref2 = '') => `22    1500${date}${date}${common}000${cents < 0 ? 1 : 2}${pad(Math.abs(cents), 14)}${pad(doc, 10)}${txt(ref1, 12)}${txt(ref2, 16)}`
const r23 = (code: string, a: string, b = '') => `23${code}${txt(a, 38)}${txt(b, 38)}`
const r33 = (account: string, closing: number) => `33${'0049'}${'1500'}${account}${pad(0, 5)}${pad(0, 14)}${pad(0, 5)}${pad(0, 14)}${closing < 0 ? 1 : 2}${pad(Math.abs(closing), 14)}978    `
const N43 = [
  r11('0000123456', 150000, 'ANA GARCIA'),
  r22('260302', '12', -2345), r23('01', 'MERCADONA VALENCIA', 'TARJ. 1234'),
  r22('260302', '12', -2345), r23('01', 'MERCADONA VALENCIA', 'TARJ. 1234'), // the same, twice that day
  r22('260330', '15', 210000), r23('01', 'ACME SL', 'NOMINA MARZO'),
  r22('260331', '08', 1520), r23('01', 'DIVIDENDO VWRL'),
  r33('0000123456', 150000 - 2345 - 2345 + 210000 + 1520),
  r11('0000999999', 0, 'OTRA'), r22('260310', '04', -100), r33('0000999999', -100),
  `88${'9'.repeat(18)}${pad(12, 6)}${' '.repeat(54)}`
].join('\r\n')

test('Norma 43: account, balances, movements and their text', () => {
  expect(N43.split('\r\n').every(l => l.length === 80)).toBe(true)
  const { account, accounts, rows, problems } = parseNorma43(N43)
  expect(problems).toEqual([])
  expect(accounts).toEqual(['3456', '9999'])
  expect(account).toEqual({ bank: '0049', mask: '3456', currency: 'EUR', name: 'ANA GARCIA', from: '2026-03-01', to: '2026-03-31', opening: 150000, closing: 356830 })
  expect(rows.map(r => [r.bookingDate, r.amount, r.kind, r.counterparty, r.description])).toEqual([
    ['2026-03-02', -2345, 'payment', 'MERCADONA VALENCIA', 'MERCADONA VALENCIA TARJ. 1234'],
    ['2026-03-02', -2345, 'payment', 'MERCADONA VALENCIA', 'MERCADONA VALENCIA TARJ. 1234'],
    ['2026-03-30', 210000, 'payment', 'ACME SL', 'ACME SL NOMINA MARZO'],
    ['2026-03-31', 1520, 'dividend', 'DIVIDENDO VWRL', 'DIVIDENDO VWRL']
  ])
  expect(new Set(rows.map(r => r.externalId)).size).toBe(4)
  expect(parseNorma43(N43, '9999').rows.map(r => r.amount)).toEqual([-100])
  expect(parseNorma43(N43, '0000').problems[0]).toContain('0000')
})

test('Norma 43: a closing balance that does not add up is said', () => {
  const broken = N43.replace(r22('260330', '15', 210000), r22('260330', '15', 200000))
  expect(parseNorma43(broken).problems).toEqual(['El saldo final no cuadra con los movimientos: puede faltar alguno'])
})

test('CSV: quotes, separators inside quotes, blank lines', () => {
  expect(parseCsv('a;b;c\n"x;y";"he said ""hi""";3\n\n"multi\nline";2;\r\n')).toEqual([['a', 'b', 'c'], ['x;y', 'he said "hi"', '3'], [''], ['multi\nline', '2', '']])
  expect(parseCsv('a,b\n1,2')).toEqual([['a', 'b'], ['1', '2']])
})

test('CSV: a Spanish bank with a title, Cargo/Abono columns and decimal commas', () => {
  const text = [
    'Movimientos de la cuenta ES00 **** 1234',
    'Fecha de descarga;16/12/2026',
    '',
    'Fecha;Fecha valor;Concepto;Cargo;Abono;Saldo',
    '01/12/2026;01/12/2026;RECIBO LUZ IBERDROLA;45,20;;1.954,80',
    '02/12/2026;02/12/2026;TRANSFERENCIA DE JUAN;;1.000,00;2.954,80',
    '03/12/2026;03/12/2026;COMPRA AMAZON;-12,99;;2.941,81',
    'Total;;;58,19;1.000,00;'
  ].join('\n')
  const s = parseStatement(text)
  expect(s.format).toBe('csv')
  expect(s.mapping).toMatchObject({ header: 3, date: 0, valueDate: 1, description: 2, debit: 3, credit: 4, decimal: ',', dates: 'dmy' })
  expect(s.rows.map(r => [r.bookingDate, r.amount, r.description])).toEqual([
    ['2026-12-01', -4520, 'RECIBO LUZ IBERDROLA'],
    ['2026-12-02', 100000, 'TRANSFERENCIA DE JUAN'],
    ['2026-12-03', -1299, 'COMPRA AMAZON']
  ])
  expect(s.problems).toEqual(['Línea 8: fecha «Total» no válida'])
})

test('CSV: N26 export', () => {
  const text = '"Booking Date","Value Date","Partner Name","Partner Iban",Type,"Payment Reference","Account Name","Amount (EUR)","Original Amount","Original Currency","Exchange Rate"\n"2026-11-03","2026-11-03","Spotify","","Presentment","","Main Account",-10.99,"","",""\n"2026-11-28","2026-11-28","ACME SL","ES0000000000000000000000","Income","Nomina noviembre","Main Account",2100.5,"","",""\n'
  const s = parseStatement(text)
  expect(s.mapping?.preset).toBe('n26')
  expect(s.rows.map(r => [r.bookingDate, r.amount, r.description, r.counterparty])).toEqual([
    ['2026-11-03', -1099, 'Spotify', 'Spotify'],
    ['2026-11-28', 210050, 'Nomina noviembre', 'ACME SL']
  ])
})

test('CSV: DEGIRO Account.csv (currency and amount in two columns, kinds from the text)', () => {
  const text = [
    'Fecha,Hora,Fecha valor,Producto,ISIN,Descripción,Tipo,Variación,,Saldo,,ID Orden',
    '15-11-2026,09:05,15-11-2026,VANGUARD FTSE ALL-WORLD,IE00BK5BQT80,"Compra 3 Vanguard FTSE All-World@110,5 EUR (IE00BK5BQT80)",,EUR,"-331,50",EUR,"168,50",abc-1',
    '15-11-2026,09:05,15-11-2026,VANGUARD FTSE ALL-WORLD,IE00BK5BQT80,Costes de transacción y/o externos de DEGIRO,,EUR,"-1,00",EUR,"500,00",abc-1',
    '01-12-2026,07:30,30-11-2026,VANGUARD FTSE ALL-WORLD,IE00BK5BQT80,Dividendo,,USD,"4,20",USD,"4,20",',
    '01-12-2026,07:30,30-11-2026,VANGUARD FTSE ALL-WORLD,IE00BK5BQT80,Retención del dividendo,,USD,"-0,63",USD,"3,57",',
    '02-12-2026,10:00,02-12-2026,,,Degiro Cash Sweep Transfer,,EUR,"0,00",EUR,"168,50",'
  ].join('\n')
  const s = parseStatement(text)
  expect(s.mapping?.preset).toBe('degiro')
  expect(s.rows.map(r => [r.kind, r.amount, r.currency, r.bookingDate])).toEqual([
    ['buy', -33150, 'EUR', '2026-11-15'],
    ['fee', -100, 'EUR', '2026-11-15'],
    ['dividend', 420, 'USD', '2026-12-01'],
    ['tax', -63, 'USD', '2026-12-01']
  ])
})

test('CSV: a card\'s file with what\'s spent as positive (Amex\'s, or any card\'s that is mostly positive)', () => {
  const amex = [
    'Fecha,Descripción,Importe,Detalles ampliados,Aparece en su Estado de Cuenta como,Dirección,Población/Provincia,Código postal,País,Referencia,Categoría',
    '15/06/2026,CUOTA MENSUAL DE LA TARJETA,"8,00",,CUOTA MENSUAL DE LA TARJETA,,,,,\'100\',',
    '11/06/2026,UNIQLO CASTELLANA       MADRID,"81,40",,UNIQLO CASTELLANA       MADRID,"PASEO 1\nMADRID",,28046,SPAIN,\'AT1\',Productos-Vestimenta',
    '18/05/2026,RECIBO ENVIADO A SU BANCO.,"-2199,52",,RECIBO ENVIADO A SU BANCO.,,,,,\'101\','
  ].join('\n')
  const s = parseStatement(amex)
  expect(s.mapping).toMatchObject({ date: 0, description: 1, amount: 2, decimal: ',', negate: true })
  expect(s.rows.map(r => [r.bookingDate, r.amount])).toEqual([['2026-06-15', -800], ['2026-06-11', -8140], ['2026-05-18', 219952]])
  // Read the same way round, the keys of what was stored before it was turned round aren't these.
  expect(s.rows[0]!.externalId).toBe('2026-06-15|-800|cuota mensual de la tarjeta||1')

  const plain = 'Date,Description,Amount\n2026-06-01,SHOP,12.00\n2026-06-02,CAFE,3.50\n2026-06-03,PAYMENT THANK YOU,-15.50'
  expect(parseStatement(plain).mapping?.negate).toBeUndefined() // a bank's: as it comes
  expect(parseStatement(plain, { card: true }).rows.map(r => r.amount)).toEqual([-1200, -350, 1550])
  expect(parseStatement('Date,Description,Amount\n2026-06-01,SHOP,-12.00\n2026-06-03,PAYMENT,15.50\n2026-06-04,CAFE,-3', { card: true }).mapping?.negate).toBeUndefined()
  // The columns sent back without `negate` (the app dropped it up to build 16) are read as the guess would; a mapping
  // that says which way round it is keeps it.
  const { negate: _, ...sent } = s.mapping!
  expect(parseStatement(amex, { mapping: sent }).rows.map(r => r.amount)).toEqual([-800, -8140, 219952])
  expect(parseStatement(plain, { mapping: { ...parseStatement(plain).mapping! }, card: true }).rows.map(r => r.amount)).toEqual([-1200, -350, 1550])
  expect(parseStatement(amex, { mapping: { ...sent, negate: false } }).rows.map(r => r.amount)).toEqual([800, 8140, -219952])
})

test('readDate and statementText', () => {
  expect(readDate('31/12/26', 'dmy')).toBe('2026-12-31')
  expect(readDate('2026-02-30', 'ymd')).toBe('')
  expect(readDate('12/31/2026', 'mdy')).toBe('2026-12-31')
  expect(readDate('2026-03-01T10:00:00Z', 'ymd')).toBe('2026-03-01')
  expect(statementText(new Uint8Array([0x43, 0x41, 0xd1, 0x41]))).toBe('CAÑA') // Windows-1252
  expect(statementText(new TextEncoder().encode('CAÑA'))).toBe('CAÑA')
  expect(guessMapping([['nothing', 'here']])).toBeUndefined()
})

test('PDF statements: the AI\'s reading checked, balances must add up, numbers out of the text', () => {
  const parts = [
    { currency: 'EUR', opening: '1000.00', rows: [
      { date: '2026-11-03', description: 'COMPRA  MERCADONA', counterparty: 'Mercadona', amount: '-12.30' },
      { date: '2026-11-28', valueDate: '2026-11-28', description: 'NOMINA ACME', amount: '1,500.00' },
      { date: '28/11/2026', description: 'mal', amount: '-1' }
    ] },
    { rows: [{ date: '2026-11-30', description: 'Pago Amazon', amount: -45.5 }, { date: '2026-11-30', description: 'Pago Amazon', amount: '-45.50' }], closing: '2396.70' }
  ]
  const p = fromAiStatement(parts)
  expect(p.format).toBe('pdf')
  expect(p.rows.map(r => [r.bookingDate, r.amount, r.description])).toEqual([
    ['2026-11-03', -1230, 'COMPRA MERCADONA'], ['2026-11-28', 150000, 'NOMINA ACME'], ['2026-11-30', -4550, 'Pago Amazon'], ['2026-11-30', -4550, 'Pago Amazon']
  ])
  expect(new Set(p.rows.map(r => r.externalId)).size).toBe(4) // the same payment twice in a day: both kept
  expect(p.problems).toEqual(['Movimiento 3: la fecha no se entiende'])
  expect(p.account).toMatchObject({ currency: 'EUR', opening: 100000, closing: 239670, from: '2026-11-03', to: '2026-11-30' })
  // A movement missed: the balances say so, and the closing one isn't taken as the account's.
  const short = fromAiStatement([{ ...parts[0], rows: parts[0]!.rows.slice(0, 1) }, parts[1]!])
  expect(short.problems.at(-1)).toStartWith('Los movimientos suman')
  expect(short.account).toBeUndefined()
  // PayPal: several currencies, no single balance to check.
  const pp = fromAiStatement([{ currency: 'EUR', rows: [{ date: '2026-12-10', description: 'SQSP', amount: '-39.60', currency: 'gbp' }] }])
  expect(pp.rows[0]).toMatchObject({ amount: -3960, currency: 'GBP' })
  expect(fromAiStatement([{ rows: [] }]).problems).toEqual(['No encuentro movimientos en el PDF'])
  expect(redactStatement('IBAN DE89 3704 0044 0532 0130 00 · tarjeta 4111 1111 1111 1111 · ref 12345678901 · 1.234,56')).toBe('IBAN [IBAN] · tarjeta [TARJETA] · ref [NÚMERO] · 1.234,56')
  // A broker's: the securities stay (an ISIN, even before units), the account doesn't, spaced or not.
  expect(redactStatement('Compra IE00B4L5Y983 1000 títulos · US0378331005 · ES9121000418450200051332 · ES91 2100 0418 4502 0005 1332'))
    .toBe('Compra IE00B4L5Y983 1000 títulos · US0378331005 · [IBAN] · [IBAN]')
})

test('PDF card statements: debt printed bare, signs read either way, payments abroad', () => {
  // Made-up card month: last bill paid (CR), purchases, one abroad, a refund, the fee. Owed 100,00 → 37,20.
  const rows = [
    { date: '2026-11-02', description: 'RECIBO ENVIADO A SU BANCO', amount: '100.00' },
    { date: '2026-11-05', description: 'SUPERMERCADO CENTRO', amount: '-20.00' },
    { date: '2026-11-06', description: 'SOFTWARE INC', amount: '-9.20', original: { amount: '10.00', currency: 'usd' } },
    { date: '2026-11-07', description: 'TIENDA', amount: '-30.00' },
    { date: '2026-11-07', description: 'TIENDA', amount: '30.00' },
    { date: '2026-11-15', description: 'CUOTA MENSUAL', amount: '-8.00' }
  ]
  const backwards = rows.map(r => ({ ...r, amount: String(-Number(r.amount)) }))
  const read = (rs: typeof rows, opening: string, closing: string) => fromAiStatement([{ name: ' Tarjeta  Oro ', card: true, opening, closing, rows: rs }])
  // As it should be; debt as printed; every sign backwards; and both.
  for (const p of [read(rows, '-100.00', '-37.20'), read(rows, '100.00', '37.20'), read(backwards, '100.00', '37.20'), read(backwards, '-100.00', '-37.20')]) {
    expect(p.problems).toEqual([])
    expect(p.rows.map(r => r.amount)).toEqual([10000, -2000, -920, -3000, 3000, -800])
    expect(p.rows[2]!.original).toEqual({ amount: -1000, currency: 'USD' })
    expect(p.account).toMatchObject({ name: 'Tarjeta Oro', type: 'card', opening: -10000, closing: -3720 })
  }
  // Only the closing balance: a card's is what's owed.
  expect(fromAiStatement([{ card: true, closing: '37.20', rows }]).account).toMatchObject({ opening: -10000, closing: -3720 })
  // Not a card: a positive balance stays one, and an original in the account's own currency is no original.
  const bank = fromAiStatement([{ opening: '100.00', closing: '162.80', rows: rows.map(r => ({ ...r, original: { amount: '1', currency: 'EUR' } })) }])
  expect(bank.account).toMatchObject({ opening: 10000, closing: 16280 })
  expect(bank.account!.type).toBeUndefined()
  expect(bank.rows.some(r => r.original)).toBe(false)
})

test('Movements read backwards: turned round with their keys, and a card\'s import that is mostly money in found', () => {
  const [row] = parseStatement('Date,Description,Amount\n2026-06-01,SHOP,12.00').rows
  const fixed = turnedRound(row!)
  expect(fixed).toEqual({ amount: -1200, externalId: parseStatement('Date,Description,Amount\n2026-06-01,SHOP,-12.00').rows[0]!.externalId })
  expect(turnedRound({ amount: -500, bookingDate: '2026-06-01', externalId: 'bank-id-1', original: { amount: -600, currency: 'USD' } }))
    .toEqual({ amount: 500, original: { amount: 600, currency: 'USD' } })

  const t = (id: string, amount: number, importId: string | undefined, account = 'amex') => ({ id, account, amount, importId, bookingDate: `2026-06-0${id.length}` })
  const backwards = ['a', 'bb', 'ccc', 'dddd', 'eeeee'].map((id, i) => t(id, i === 4 ? -219952 : 1000, 'csv'))
  const right = ['f', 'gg', 'hhh', 'iiii', 'jjjjj'].map((id, i) => t(id, i === 4 ? 219952 : -1000, 'pdf'))
  const found = backwardsImports([...backwards, ...right, ...backwards.map(x => ({ ...x, account: 'bank', importId: 'n43' })), t('k', 5, undefined)], new Set(['amex']))
  expect(found).toEqual([{ importId: 'csv', account: 'amex', ids: ['a', 'bb', 'ccc', 'dddd', 'eeeee'], from: '2026-06-01', to: '2026-06-05' }])
})
