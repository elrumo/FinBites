import { expect, test } from 'bun:test'
import { cleanDashboard, toWidgets } from '../shared/utils/dashboards'

test("the AI's answer splits into widgets at ## headings outside code fences", () => {
  const ws = toWidgets('Intro que sobra\n## Bruto\n**50.000 €**\n\n## Gráfico ##\n```chart\n{"a":1}\n## no es un título\n```\n## Vacío\n', 'p')
  expect(ws.map(w => w.title)).toEqual(['Bruto', 'Gráfico'])
  expect(ws[1]!.body).toBe('```chart\n{"a":1}\n## no es un título\n```')
  expect(ws[0]!.prompt).toBe('p')
  expect(new Set(ws.map(w => w.id)).size).toBe(2)
})

test('a stored dashboard is bounded', () => {
  const d = cleanDashboard({ title: 't'.repeat(500), widgets: [{ title: 'a', body: 'x'.repeat(30_000), wide: 1 }, { body: 42 }, ...Array.from({ length: 50 }, () => ({ body: 'y' }))] })
  expect(d.title.length).toBe(100)
  expect(d.widgets.length).toBe(40)
  expect(d.widgets[0]!.body.length).toBe(20_000)
  expect(d.widgets[0]!.wide).toBe(true)
  expect(cleanDashboard({}).widgets).toEqual([])
})
