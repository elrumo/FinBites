import { expect, test } from 'bun:test'
import type { Payslip } from '../shared/utils/payroll'
import { perMonth, perYear } from '../shared/utils/trends'

const slip = (year: number, month: number, gross: number, items: Payslip['items'] = [], rate = 0) =>
  ({ id: `${year}-${month}-${gross}`, year, month, gross, net: gross * 0.7, items, employer: [], rate }) as unknown as Payslip

test('trends: per year, per month (extra pays added), change over the months both years have', () => {
  const ps = [
    slip(2024, 11, 1000), slip(2024, 12, 1000), // first, partial year
    ...Array.from({ length: 12 }, (_, i) => slip(2025, i + 1, 1100)),
    slip(2025, 12, 500, [['Acciones RSU (Especie)', 500, 0]]), // a second payslip in December
    slip(2026, 1, 1210), slip(2026, 2, 1210) // year in progress
  ]
  expect(perYear(ps).map(r => [r.x, r.gross])).toEqual([['2024', 2000], ['2025', 13700], ['2026', 2420]])

  const months = perMonth(ps)
  expect(months.find(r => r.x === 'Dic 25')).toMatchObject({ gross: 1600, rsu: 500, id: '2025-12-1100' })
  expect(months).toHaveLength(16)

  const change = perYear(ps, 'yoy')
  expect(change.map(r => r.x)).toEqual(['2025', '2026'])
  expect(change[0]!.gross).toBeCloseTo((2700 - 2000) / 2000 * 100) // Nov + Dec only, both Dec payslips
  expect(change[1]!.gross).toBeCloseTo(10) // Jan + Feb only
  expect(change[1]!.rsu).toBeNaN() // no RSU in Jan–Feb 2025: nothing to compare with

  const yoy = perMonth(ps, 'yoy') // only months with the same month a year before
  expect(yoy.map(r => r.x)).toEqual(['Nov 25', 'Dic 25', 'Ene 26', 'Feb 26'])
  expect(yoy[1]!.gross).toBeCloseTo(60) // 1600 vs 1000
  const mom = perMonth(ps, 'mom') // Nov 24 has no month before; Jan follows Dec
  expect(mom.map(r => r.x)).toHaveLength(15)
  expect(mom.find(r => r.x === 'Ene 26')!.gross).toBeCloseTo((1210 - 1600) / 1600 * 100)
})

test('trends: rates are withheld over gross and the printed one weighted by gross; compared, in points', () => {
  const irpf = (v: number): Payslip['items'] => [['Retención IRPF', 0, v]]
  const ps = [
    slip(2025, 1, 1000, irpf(150), 15), slip(2025, 2, 3000, irpf(450), 17),
    slip(2025, 2, 500, [], 0), // no printed rate: left out of the printed average
    slip(2026, 1, 1000, irpf(200), 21), slip(2026, 3, 1000, irpf(900), 22)
  ]
  const [y25, y26] = perYear(ps)
  expect(y25!.rate).toBeCloseTo(600 / 4500 * 100)
  expect(y25!.printed).toBeCloseTo((15 * 1000 + 17 * 3000) / 4000)
  expect(y26!.rate).toBeCloseTo(55)
  expect(perMonth(ps)[2]!).toMatchObject({ rate: 20, printed: 21 })
  expect(perYear(ps, 'yoy')[0]).toMatchObject({ rate: 5, printed: 6 }) // January only
  expect(perMonth(ps, 'mom')[0]!.printed).toBeCloseTo(2) // Feb 25 vs Jan 25: 17 vs 15
})
