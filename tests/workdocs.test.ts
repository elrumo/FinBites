import { expect, test } from 'bun:test'
import { cleanDoc, docsPrompt, passages, searchDocs } from '../shared/utils/workdocs'
import { categoryId, cleanCategories } from '../shared/utils/money'

const convenio = `CAPÍTULO V. Jornada y vacaciones

Artículo 25. Vacaciones. El personal disfrutará de 23 días laborables de vacaciones retribuidas al año.

Artículo 26. Permisos retribuidos. Quince días naturales por matrimonio; dos días por nacimiento de un familiar.

Artículo 31. Plus de transporte. Se abonará un plus de transporte de 120 euros mensuales en once pagas.`

test('cleanDoc: a kind, a name, and its text tidied; a scan without text is refused', () => {
  expect(cleanDoc({ kind: 'convenio', name: '  Convenio de consultoras ', text: 'Uno  \r\n\r\n\r\n\r\nDos dos dos dos dos dos' })).toEqual({ kind: 'convenio', name: 'Convenio de consultoras', text: 'Uno\n\nDos dos dos dos dos dos' })
  expect(cleanDoc({ kind: 'contrato', text: 'x'.repeat(30) }).name).toBe('Contrato de trabajo')
  expect(() => cleanDoc({ kind: 'nope', text: 'x'.repeat(30) })).toThrow('Tipo de documento no válido')
  expect(() => cleanDoc({ kind: 'otro', text: ' ' })).toThrow(/no tiene texto/)
})

test('passages: about a size each, cut between paragraphs', () => {
  expect(passages(convenio, 120).length).toBe(4)
  expect(passages(convenio).length).toBe(1)
  expect(passages('a\nb', 1)).toEqual(['a', 'b'])
})

test('searchDocs: the passages that match best, rare words first', () => {
  const docs = [{ kind: 'convenio' as const, name: 'Convenio', text: convenio }, { kind: 'contrato' as const, name: 'Contrato', text: 'Contrato indefinido. Jornada completa de 40 horas. Salario bruto anual de 45.000 euros en 14 pagas.' }]
  const r = searchDocs(docs.map(d => ({ ...d, text: passages(d.text, 120).join('\n\n') })), '¿Cuántos días de vacaciones tengo?')
  expect(r[0]).toMatchObject({ doc: 'Convenio', kind: 'convenio' })
  expect(r[0]!.text).toContain('23 días laborables')
  expect(searchDocs(docs, 'plus transporte')[0]!.text).toContain('120 euros')
  expect(searchDocs(docs, 'jornada')[0]!.doc).toBe('Convenio') // the first of two as good
  expect(searchDocs(docs, 'helicóptero')).toEqual([])
  expect(searchDocs([], 'vacaciones')).toEqual([])
  expect(docsPrompt([])).toBe('')
  expect(docsPrompt(docs)).toContain('Convenio (Convenio colectivo); Contrato (Contrato de trabajo)')
})

test('cleanCategories: the user\'s own, by name, never one the app has', () => {
  expect(categoryId('Mascotas y Veterinário!')).toBe('mascotas-y-veterinario')
  expect(cleanCategories([{ label: ' Mascotas ' }, { label: 'mascotas' }, { label: 'Ocio' }, { label: 'Ñu', icon: 'i-lucide-dog' }, { label: '!!' }, { label: 'Gym', icon: 'bad icon' }, null]))
    .toEqual([{ id: 'mascotas', label: 'Mascotas', icon: 'i-lucide-tag' }, { id: 'nu', label: 'Ñu', icon: 'i-lucide-dog' }, { id: 'gym', label: 'Gym', icon: 'i-lucide-tag' }])
  // Renamed, it keeps its id; a colour of the list; no name or id another one (or the app) has.
  expect(cleanCategories([{ id: 'tech', label: 'Tecnología', color: 'teal' }, { label: 'Tech' }, { id: 'x', label: 'tecnologia' }, { id: 'ocio', label: 'Mío', color: 'neon' }, { id: 'Bad Id', label: 'Regalos', color: 'pink' }]))
    .toEqual([{ id: 'tech', label: 'Tecnología', icon: 'i-lucide-tag', color: 'teal' }, { id: 'regalos', label: 'Regalos', icon: 'i-lucide-tag', color: 'pink' }])
})
