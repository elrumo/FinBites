import { expect, test } from 'bun:test'
import type { Payslip } from '../shared/utils/payroll'
import * as memories from '../shared/utils/memories'
import { holding, lots, type Quote } from '../shared/utils/shares'

const { cleanMemories, mergeMemory, memoryValue } = memories
Object.assign(globalThis, memories) // server/utils/memories.ts reads them through Nitro's auto-imports
const { memoryTool } = await import('../server/utils/memories')

test('memories: untrusted lists are cleaned; one per key, the latest', () => {
  const ms = cleanMemories([
    { id: 'a', text: '  Quiere ahorrar  ' },
    { id: 'b', text: 'ESPP 10 %', key: 'esppDiscount', value: 10 },
    { id: 'c', text: 'ESPP 15 %', key: 'esppDiscount', value: '15' }, // replaces b
    { id: 'd', text: 'Clave rara', key: 'toString', value: 5 }, // not a key: a plain note
    { id: 'e', text: 'Fuera de rango', key: 'esppDiscount', value: 150 }, // bad value: a plain note, b/c stay
    { id: 'bad id!', text: 'id nuevo' },
    { text: '' }, null, 'x'
  ])
  expect(ms.map(m => [m.text, m.key, m.value])).toEqual([
    ['Quiere ahorrar', undefined, undefined], ['ESPP 15 %', 'esppDiscount', 15], ['Clave rara', undefined, undefined],
    ['Fuera de rango', undefined, undefined], ['id nuevo', undefined, undefined]
  ])
  expect(ms.at(-1)!.id).toMatch(/^[a-z0-9]+$/)
  expect(memoryValue(ms, 'esppDiscount')).toBe(15)
  expect(cleanMemories(Array.from({ length: 150 }, (_, i) => ({ id: `m${i}`, text: `${i}` })))).toHaveLength(memories.MAX_MEMORIES)
})

test('memories: add, change by id or key, remove', () => {
  let ms = mergeMemory([], { text: 'Vive en Madrid' })
  ms = mergeMemory(ms, { key: 'esppDiscount', value: 15 })
  expect(ms.map(m => m.text)).toEqual(['Vive en Madrid', 'Descuento del plan ESPP (%): 15'])
  const [madrid, espp] = ms as [memories.Memory, memories.Memory]
  ms = mergeMemory(ms, { id: madrid.id, text: 'Vive en Valencia' })
  ms = mergeMemory(ms, { text: 'Su plan ESPP descuenta un 10 %', key: 'esppDiscount', value: 10 }) // same key, no id: replaces it
  expect(ms.map(m => [m.id, m.text, m.value])).toEqual([[madrid.id, 'Vive en Valencia', undefined], [espp.id, 'Su plan ESPP descuenta un 10 %', 10]])
  expect(mergeMemory(ms, { text: '' })).toEqual(ms) // nothing to keep
  expect(mergeMemory(ms, { id: madrid.id, remove: true }).map(m => m.id)).toEqual([espp.id])
  expect(mergeMemory(ms, { id: 'nope', remove: true })).toEqual(ms)
})

test('memories: the assistant\'s tool applies one change and says what it kept', async () => {
  let stored: memories.Memory[] = []
  const tool = memoryTool(async c => (stored = mergeMemory(stored, c)))
  const saved: any = await tool.run({ texto: 'Su plan ESPP compra con un 15 % de descuento', clave: 'esppDiscount', valor: 15 })
  expect(saved.guardado).toMatchObject({ text: 'Su plan ESPP compra con un 15 % de descuento', key: 'esppDiscount', value: 15 })
  expect(await tool.run({ texto: '' })).toEqual({ error: 'Falta el texto del dato' })
  expect(await tool.run({ borrar: true })).toEqual({ error: 'Falta el id del dato que quitar' })
  expect(await tool.run({ id: saved.guardado.id, borrar: true })).toEqual({ borrado: saved.guardado.id })
  expect(stored).toEqual([])
})

test('shares: the ESPP discount buys more shares with the same money; RSU stay as they were', () => {
  const q: Quote = { symbol: 'X', name: '', exchange: '', currency: 'USD', price: 120, eur: 100, rate: 0.8, time: '', points: [{ date: '2026-01-01', close: 100, eur: 80 }] }
  const ps = [{ id: '1', year: 2026, month: 1, items: [['ESPP', 0, 170, 'shares'], ['RSU', 400, 0, 'shares']] }] as unknown as Payslip[]
  const [espp, rsu] = lots(ps, q, 15)
  expect(espp!.shares).toBeCloseTo(170 / (80 * 0.85)) // 2.5 shares at 68 € instead of 2.125 at 80 €
  expect(rsu!.shares).toBeCloseTo(5)
  expect(holding([espp!]).avg).toBeCloseTo(85) // the price paid, in dollars
  expect(holding([espp!]).gain).toBeCloseTo(250 - 170)
  expect(lots(ps, q)[0]!.shares).toBeCloseTo(170 / 80)
  expect([espp!.market, rsu!.market]).toEqual([200, 400]) // 170 € paid at 15 % off = 200 € at the market price
  expect(lots(ps, null, 15)[0]!.market).toBe(200) // no price needed
  expect(holding([espp!, rsu!])).toMatchObject({ espp: 170, esppMarket: 200, rsu: 400 })
})

test('questions: the ESPP discount is asked once a payslip buys shares, until a memory answers it (0 too)', () => {
  const slip = (items: unknown[]) => ({ id: '1', year: 2026, month: 1, items }) as unknown as Payslip
  const rsu = slip([['Salario Base', 3000, 0], ['RSU Vesting', 400, 0, 'shares']]) // received, not bought: no question
  const espp = slip([['Deducción ESPP Fijo', 0, 90]]) // untagged, named the old way: still shares
  expect(memories.pendingQuestions([rsu], [])).toEqual([])
  expect(memories.pendingQuestions([rsu, espp], []).map(q => q.key)).toEqual(['esppDiscount'])
  const [q] = memories.QUESTIONS
  expect(q!.effect(15)).toMatch(/^100 € de la nómina compran 117,65\s€ en acciones\.$/)
  for (const v of [0, 15]) {
    const ms = mergeMemory([], { key: q!.key, value: v, text: q!.said(v) })
    expect(memories.pendingQuestions([espp], ms)).toEqual([])
  }
})
