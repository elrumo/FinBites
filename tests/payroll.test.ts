import { expect, test } from 'bun:test'
import { annual, charge, check, clean, sameSlip, tagOf, taxcalc, type Item, type Payslip } from '../shared/utils/payroll'
import { lawFor } from '../shared/utils/rentaLaw'
import { demoPayslips } from '../shared/utils/demo'

test('progressive scale', () => {
  const STATE = lawFor(2026).state
  expect(charge(12450, STATE)).toBeCloseTo(1182.75)
  expect(charge(20200, STATE)).toBeCloseTo(1182.75 + 7750 * 0.12)
})

test('tax estimate subtracts personal minimum and deductions from the base', () => {
  const r = taxcalc({ income: 40000, ss: 2500, contrib: 0, reduction: 0, expenses: 2000, general: 0, savings: 0, family: 0, extraDed: 0, withheld: 9000 })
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

test("tagOf: a line's own tag when it suits its column, else a guess from the name, for any template", () => {
  const earn = (...names: string[]) => names.map(n => tagOf([n, 1, 0]))
  const ded = (...names: string[]) => names.map(n => tagOf([n, 0, 1]))
  // IBM's names land where the old name lists put them
  expect(earn('Salario Base', 'Complemento Personal', 'Complemento de Puesto', 'Paga Extra Prorrateada', 'Incentivos', 'Incentivo Año Anterior', 'Atrasos Devengos', 'Acciones RSU (Especie)', 'Seguro de Vida R (Especie)'))
    .toEqual(['fixed', 'fixed', 'fixed', 'fixed', 'variable', 'prior', 'arrears', 'shares', 'kind'])
  expect(ded('Retención I.R.P.F.', 'Atrasos IRPF', 'Cotización MEI', 'Atrasos Cotización', 'Deducción ESPP Variable', 'Anticipo CPS', 'Total Especies', 'Descuento Sociedad Médica'))
    .toEqual(['tax', 'tax', 'ss', 'ss', 'shares', 'advance', 'kind', 'other'])
  expect(tagOf(['Retención IRPF Pagos Esp. No Reperc.', 2.06, 2.06])).toBe('tax')
  // Other companies' names
  expect(earn('Plus transporte', 'Dietas', 'Horas extraordinarias', 'Antigüedad', 'Plus convenio', 'Seguro médico (especie)', 'Paga de beneficios'))
    .toEqual(['allowance', 'allowance', 'variable', 'fixed', 'fixed', 'kind', 'variable'])
  expect(ded('I.R.P.F.', 'Contingencias comunes', 'Desempleo', 'Formación profesional', 'Cuota sindical', 'Adelanto nómina'))
    .toEqual(['tax', 'ss', 'ss', 'ss', 'other', 'advance'])
  // The extraction's tag wins, unless it doesn't fit the column
  expect(tagOf(['Bonus FY24', 1, 0, 'prior'])).toBe('prior')
  expect(tagOf(['Dto. Sanitas', 0, 1, 'fixed'])).toBe('other')
  expect(clean({ year: 2025, month: 1, items: [['A', 1, 0, 'fixed'], ['B', 0, 1, 'nope']] }).items).toEqual([['A', 1, 0, 'fixed'], ['B', 0, 1]])
})

test('annual: payslips that print no running totals get them added up', () => {
  const items: Item[] = [['Salario base', 2000, 0], ['Contingencias comunes', 0, 100], ['I.R.P.F.', 0, 280], ['Anticipo', 0, 50]]
  const ps: Payslip[] = [1, 2].map(month => ({
    id: String(month), year: 2025, month, status: 'ok', employer: [], items,
    gross: 2000, ded: 430, net: 1570, rate: 14, ssbase: 2000, ssacc: 0, taxbaseacc: 0, taxacc: 0, pensionMonthly: 0
  }))
  const a = annual(2025, ps)
  expect([a.ss, a.withheld, a.taxIn.income, a.fixed, a.cps]).toEqual([200, 560, 4000, 4000, 100])
  expect(a.cats).toEqual({ net: 3140, tax: 560, ss: 200, espp: 0, cps: 100, kind: 0, benefit: 0 })
})
