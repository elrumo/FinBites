import { expect, test } from 'bun:test'
import type { Payslip } from '../shared/utils/payroll'
import { perMonth, perYear, perYearChange } from '../shared/utils/trends'

const slip = (year: number, month: number, gross: number, items: Payslip['items'] = []) =>
  ({ id: `${year}-${month}-${gross}`, year, month, gross, net: gross * 0.7, items, employer: [] }) as unknown as Payslip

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

  const change = perYearChange(ps)
  expect(change.map(r => r.x)).toEqual(['2025', '2026'])
  expect(change[0]!.gross).toBeCloseTo((2700 - 2000) / 2000 * 100) // Nov + Dec only, both Dec payslips
  expect(change[1]!.gross).toBeCloseTo(10) // Jan + Feb only
  expect(change[1]!.rsu).toBeNaN() // no RSU in Jan–Feb 2025: nothing to compare with
})
