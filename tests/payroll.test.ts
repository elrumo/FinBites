import { expect, test } from 'bun:test'
import { annual, charge, check, sameSlip, STATE, taxcalc, type Payslip } from '../shared/utils/payroll'
import { demoPayslips } from '../shared/utils/demo'

test('progressive scale', () => {
  expect(charge(12450, STATE)).toBeCloseTo(1182.75)
  expect(charge(20200, STATE)).toBeCloseTo(1182.75 + 7750 * 0.12)
})

test('tax estimate subtracts personal minimum and deductions from the base', () => {
  const r = taxcalc({ income: 40000, ss: 2500, contrib: 0, reduction: 0, expenses: 2000, extraDed: 0, withheld: 9000 })
  expect(r.base).toBe(35500)
  expect(r.marginal).toBeCloseTo(18.5 + 17.4)
  expect(r.refund).toBeCloseTo(9000 - r.tax)
})

test('check and annual', () => {
  const p: Payslip = {
    id: 'a', year: 2025, month: 1, status: 'ok', employer: [['Cot. (Informativo)', 100]],
    items: [['Salario Base', 3000, 0], ['Retención I.R.P.F.', 0, 600], ['Cotización MEI', 0, 200], ['Deducción ESPP', 0, 200]],
    gross: 3000, ded: 1000, net: 2000, rate: 20, ssbase: 3000, ssacc: 200, taxbaseacc: 3000, taxacc: 600, pensionMonthly: 100
  }
  expect(check(p)).toBeUndefined()
  expect(check({ ...p, net: 1999 })).toContain('no cuadra')
  const a = annual(2025, [p])
  expect(a.cats).toEqual({ net: 2000, tax: 600, ss: 200, espp: 200, cps: 0, kind: 0, benefit: 0 })
  expect(a.pension).toBe(1200)
})

test('sameSlip: an upload finds its stored payslip by period, then amounts, then kind', () => {
  const s = (id: string, month: number, kind: string, gross: number, net: number) => ({ id, year: 2025, month, kind, gross, net })
  const stored = [s('mar', 3, '', 3000, 2000), s('marExtra', 3, 'Paga extra', 2500, 1800), s('apr', 4, 'Ordinaria', 3000, 2000)]
  expect(sameSlip(stored, s('', 3, 'Paga extra', 3000, 2000))?.id).toBe('mar') // same amounts win over a mislabelled kind
  expect(sameSlip(stored, s('', 3, 'Ordinaria', 3010, 2010))?.id).toBe('mar') // a reading that doesn't add up: no kind = Ordinaria
  expect(sameSlip(stored, s('', 3, 'paga EXTRA', 1, 1))?.id).toBe('marExtra')
  expect(sameSlip(stored, s('', 3, 'Atrasos', 1, 1))).toBeUndefined()
  expect(sameSlip(stored, s('', 5, 'Ordinaria', 3000, 2000))).toBeUndefined()
})

test('demo payslips all add up, and accumulate within each year', () => {
  const ps = demoPayslips()
  expect(ps.length).toBe(23)
  expect(ps.filter(p => p.status !== 'ok').map(p => p.note)).toEqual([])
  const dec = ps.find(p => p.year === 2025 && p.month === 12)!
  expect(dec.taxbaseacc).toBeCloseTo(ps.filter(p => p.year === 2025).reduce((s, p) => s + p.gross, 0), 1)
  expect(ps.find(p => p.year === 2026 && p.month === 1)!.taxacc).toBe(ps.find(p => p.year === 2026 && p.month === 1)!.items.find(x => x[0].startsWith('Retención'))![2])
})
