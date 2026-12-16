import { expect, test } from 'bun:test'
import { guessMapping, parseCsv, parseNorma43, parseStatement, readDate, statementText } from '../shared/utils/statements'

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

test('readDate and statementText', () => {
  expect(readDate('31/12/26', 'dmy')).toBe('2026-12-31')
  expect(readDate('2026-02-30', 'ymd')).toBe('')
  expect(readDate('12/31/2026', 'mdy')).toBe('2026-12-31')
  expect(readDate('2026-03-01T10:00:00Z', 'ymd')).toBe('2026-03-01')
  expect(statementText(new Uint8Array([0x43, 0x41, 0xd1, 0x41]))).toBe('CAÑA') // Windows-1252
  expect(statementText(new TextEncoder().encode('CAÑA'))).toBe('CAÑA')
  expect(guessMapping([['nothing', 'here']])).toBeUndefined()
})
