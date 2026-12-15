import { expect, test } from 'bun:test'
import { taxcalc, type TaxInput } from '../shared/utils/payroll'
import { cleanProfile, cleanRentaItems, emptyProfile, mergeProfile, withProfile } from '../shared/utils/renta'
import { LAWS, lawFor, lawText } from '../shared/utils/rentaLaw'

const zero: TaxInput = { income: 0, ss: 0, contrib: 0, reduction: 0, expenses: 0, general: 0, savings: 0, family: 0, extraDed: 0, withheld: 0 }
const work = { ...zero, income: 40000, ss: 2500, expenses: 2000 } // general base 35.500

test('savings base: its own 19 / 21 % scale on top of the general quota', () => {
  expect(taxcalc({ ...work, savings: 10000 }).tax - taxcalc(work).tax).toBeCloseTo(6000 * 0.19 + 4000 * 0.21)
  expect(taxcalc({ ...work, savings: -3000 }).tax).toBeCloseTo(taxcalc(work).tax) // a net loss counts as 0
})

test('the personal minimum the general base cannot use comes off the savings base', () => {
  const sav = (b: number) => Math.min(b, 6000) * 0.095 + Math.max(0, b - 6000) * 0.105 // one half of the scale
  expect(taxcalc({ ...zero, savings: 10000 }).tax).toBeCloseTo(sav(10000) - sav(5550) + sav(10000) - sav(5956.65))
})

test('family minimum and other general income', () => {
  // within the first brackets; Madrid's own minimum for a first child is 2.575,85 €
  expect(taxcalc(work).tax - taxcalc({ ...work, family: 2400 }).tax).toBeCloseTo(2400 * 0.095 + 2575.85 * 0.085, 1)
  expect(taxcalc({ ...work, general: 1000 }).base).toBe(36500)
})

test('profile items add to their field; untrusted items are cleaned', () => {
  const items = cleanRentaItems([
    { kind: 'savings', label: 'Venta de acciones', amount: -500.556, note: 'pérdida' },
    { kind: 'extraDed', label: 'Donativos', amount: 120 },
    { kind: 'extraDed', label: 'Negativa', amount: -50 }, // a deduction can't be negative
    { kind: 'toString', label: 'Prototipo', amount: 10 }, // not a kind
    { kind: 'family', label: '', amount: 2400 } // no label
  ])
  expect(items.map(x => [x.kind, x.amount])).toEqual([['savings', -500.56], ['extraDed', 120]])
  const i = withProfile(work, { items })
  expect([i.savings, i.extraDed, i.income]).toEqual([-500.56, 120, 40000])
  expect(withProfile(work, undefined)).toEqual(work)
})

test('mergeProfile: facts appended once, items replaced by label, amount 0 removes', () => {
  let p = mergeProfile(emptyProfile(2026), ['Vive en Madrid'], [{ kind: 'extraDed', label: 'Donativos', amount: 100, note: '' }, { kind: 'family', label: 'Hijo', amount: 2400, note: '' }])
  p = mergeProfile(p, ['Vive en Madrid', 'Dona 150 €'], [{ kind: 'extraDed', label: 'donativos', amount: 120, note: '80 %' }, { label: 'Hijo', amount: 0 }])
  expect(p.facts).toEqual(['Vive en Madrid', 'Dona 150 €'])
  expect(p.items).toEqual([{ kind: 'extraDed', label: 'donativos', amount: 120, note: '80 %' }])
  expect(() => cleanProfile({ year: 'x' })).toThrow('Ejercicio no válido')
  expect(cleanProfile({ year: 2026, next: { text: '¿Hijos?', options: ['Sí', 'No', 3], input: 'bogus' } }).next).toEqual({ text: '¿Hijos?', why: '', options: ['Sí', 'No', '3'], input: 'text' })
})

test('law data: every rule and scale cites a source it lists, years pick the closest entry', () => {
  for (const l of LAWS) {
    const ids = new Set(l.sources.map(s => s.id))
    expect(l.rules.filter(r => !ids.has(r.source))).toEqual([])
    for (const c of Object.values(l.cite)) expect([...c.matchAll(/\[([^\]]+)\]/g)].every(m => ids.has(m[1]!))).toBe(true)
    for (const s of [l.state, l.madrid, l.savings]) expect(s.at(-1)![0]).toBe(Infinity)
    expect(lawText(l)).toContain(l.sources[0]!.url)
  }
  expect(lawFor(2025).year).toBe(2025)
  expect(lawFor(2026).year).toBe(2026)
  expect(lawText(lawFor(2025))).toContain('16.576') // 2025's own SMI deduction, not 2026's
  expect(lawText(lawFor(2025))).not.toContain('11.630') // the state rent deduction starts in October 2026
  expect(lawFor(2030).year).toBe(LAWS.at(-1)!.year)
  expect(lawFor(1999)).toBe(LAWS[0]!) // nothing older: the first one
})
