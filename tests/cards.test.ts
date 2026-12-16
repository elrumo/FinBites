import { expect, test } from 'bun:test'
import { cardData, cleanCards, DEFAULT_CARDS, evaluate, fill, showCard } from '../shared/utils/cards'
import { demoPayslips } from '../shared/utils/demo'
import { eur, pct } from '../shared/utils/payroll'

const data = cardData(demoPayslips(), [], 2026)
const first = cardData(demoPayslips(), [], 2025) // no year before

test('formulas: precedence, ?:, && ||, functions, Spanish numbers', () => {
  expect(evaluate('1 + 2 * 3 - -4 / 2', {})).toBe(9)
  expect(evaluate('(1 + 2) * 3 % 4', {})).toBe(1)
  expect(evaluate("2 >= 3 ? 'sí' : 1 == 1 && 'vale'", {})).toBe('vale')
  expect(evaluate("0 || !0 && 'x'", {})).toBe('x')
  expect(evaluate('max(1, round(2.345, 2), abs(-2))', {})).toBe(2.35)
  expect(fill('{num(1234.5)} y {signed(5.25)} y {signed(-1)}', {})).toBe('1234,5 y +5,3 y -1')
  expect(fill('{eur(x)} · {pct(x / 0)} · {x > 1}', { x: 2 })).toBe(`${eur(2)} · — · true`)
})

test('formulas read the data’s own fields only', () => {
  expect(() => evaluate('a.constructor', { a: {} })).toThrow('no existe a.constructor')
  expect(() => evaluate('a.gros', data)).toThrow('no existe a.gros')
  expect(() => evaluate('alert(1)', {})).toThrow('no existe la función alert')
  expect(() => evaluate('a[0]', data)).toThrow()
  expect(() => evaluate('1 +', {})).toThrow('incompleta')
  expect(() => evaluate('1 2', {})).toThrow('sobra')
  expect(evaluate('p.gross', first)).toBeUndefined() // no year before: empty, not an error
})

test('the default cards show what Resumen always showed', () => {
  const [gross, net, withheld, rate, renta] = DEFAULT_CARDS.map(c => showCard(c, data))
  const a = data.a!
  expect(gross!.value).toBe(eur(a.gross))
  expect(gross!.hint).toMatch(/^[+-][\d,]+ % vs año anterior$/)
  expect(showCard(DEFAULT_CARDS[0]!, first).hint).toBe('12 nóminas')
  expect(net!.value).toBe(eur(a.net))
  expect(withheld!.hint).toBe(`Tipo medio ${pct(a.withheld / a.estimate.base * 100)}`)
  expect(rate!.value).toBe(pct(a.rate))
  expect(rate!.hint).toMatch(/^[+-][\d,]+ p\.p\. vs año anterior · en nómina [\d,]+ %$/)
  expect(showCard(DEFAULT_CARDS[3]!, first).hint).toMatch(/^En nómina/)
  expect(renta!.label).toBe(a.estimate.refund >= 0 ? 'Renta: a devolver' : 'Renta: a pagar')
  expect(renta!.tone).toBe(a.estimate.refund >= 0 ? 'success' : 'error')
})

test('a broken card shows its error; untrusted cards are cleaned', () => {
  expect(showCard({ ...DEFAULT_CARDS[0]!, value: '{eur(a.gros)}' }, data)).toMatchObject({ value: '—', hint: 'Fórmula no válida: no existe a.gros' })
  const [c, ...rest] = cleanCards([{ label: 'X', value: '{1}', icon: 'javascript:alert(1)' }, { label: '', value: '1' }, 'nope'])
  expect(rest).toEqual([])
  expect(c).toMatchObject({ label: 'X', icon: 'i-lucide-sparkles', hint: '', tone: '' })
})

test('cards read the year’s shares in s: the ESPP at the discount, today’s figures only with a quote', () => {
  const ps = demoPayslips()
  const paid = data.a!.cats.espp
  expect(data.s).toMatchObject({ discount: 0, espp: paid, esppMarket: paid }) // the default: no discount
  expect(Number.isNaN(data.s.value)).toBe(true)
  expect(fill('{eur(s.value)}', data)).toBe('—')
  const d15 = cardData(ps, [], 2026, 15)
  expect(d15.s.espp).toBeCloseTo(paid)
  expect(d15.s.esppMarket).toBeCloseTo(paid / 0.85)
  const q = { symbol: 'X', name: '', exchange: '', currency: 'EUR', price: 10, eur: 10, rate: 1, time: '', points: [{ date: '2020-01-01', close: 10, eur: 10 }] }
  const { s } = cardData(ps, [], 2026, 15, q)
  expect(s.shares).toBeCloseTo(paid / 8.5)
  expect(s.value).toBeCloseTo(paid / 0.85)
})
