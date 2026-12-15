import { expect, test } from 'bun:test'
import { getDocumentProxy } from 'unpdf'
import { layoutPages, pageRanges, readAnswer } from '../server/utils/payslips'
import { readingFor } from '../shared/utils/payroll'

/** A one-page PDF with Helvetica text at the given points. */
function pdf(texts: [number, number, string][]) {
  const stream = texts.map(([x, y, s]) => `BT /F1 8 Tf ${x} ${y} Td (${s}) Tj ET`).join('\n')
  const objs = ['<</Type/Catalog/Pages 2 0 R>>', '<</Type/Pages/Kids[3 0 R]/Count 1>>',
    '<</Type/Page/Parent 2 0 R/MediaBox[0 0 595 842]/Contents 4 0 R/Resources<</Font<</F1 5 0 R>>>>>>',
    `<</Length ${stream.length}>>stream\n${stream}\nendstream`, '<</Type/Font/Subtype/Type1/BaseFont/Helvetica>>']
  let out = '%PDF-1.4\n'
  const at = objs.map((o, i) => { const n = out.length; out += `${i + 1} 0 obj${o}endobj\n`; return n })
  const xref = out.length
  out += `xref\n0 ${objs.length + 1}\n0000000000 65535 f \n${at.map(o => `${String(o).padStart(10, '0')} 00000 n \n`).join('')}trailer<</Size ${objs.length + 1}/Root 1 0 R>>\nstartxref\n${xref}\n%%EOF`
  return new TextEncoder().encode(out)
}

test('layoutPages: a row on one line, top to bottom, with a devengo and a deduccion in their own columns', async () => {
  const [text] = await layoutPages(await getDocumentProxy(pdf([
    [60, 690, 'I.R.P.F.'], [490, 690, '314,50'],
    [60, 700, 'Salario base'], [400, 701.5, '1.650,00'] // a cell a little off its row's baseline
  ])))
  const [page, earning, deduction] = text!.split('\n')
  expect(page).toBe('--- Página 1 ---')
  expect(earning).toMatch(/^ +Salario base +1\.650,00$/)
  expect(deduction).toMatch(/^ +I\.R\.P\.F\. +314,50$/)
  expect(deduction!.indexOf('314,50')).toBeGreaterThan(earning!.indexOf('1.650,00') + 15)
})

const slip = (month: number, kind: string, gross: number, extra = {}) =>
  ({ year: 2025, month, kind, items: [['Salario', gross, 0], ['IRPF', 0, gross / 5]], employer: [], gross, ded: gross / 5, net: gross * 0.8, ...extra })

test('readAnswer: every payslip in the answer, in whatever shape it comes, and what is wrong with any', () => {
  const two = [slip(6, 'Ordinaria', 3000), slip(6, 'Paga extra', 2500)]
  expect(readAnswer(`Aquí está:\n${JSON.stringify({ payslips: two })}`).data.map(d => d.kind)).toEqual(['Ordinaria', 'Paga extra'])
  expect(readAnswer(JSON.stringify(two)).data).toHaveLength(2)
  expect(readAnswer(JSON.stringify(two[0])).problems).toEqual([])
  const bad = readAnswer(JSON.stringify({ payslips: [slip(6, 'Ordinaria', 3000, { net: 1 }), { year: 'x' }] }))
  expect(bad.data).toHaveLength(1)
  expect(bad.problems).toEqual([expect.stringMatching(/^Junio 2025: .*no cuadra/), 'No se reconoce el periodo de la nómina'])
  expect(readAnswer('no sé').problems).toEqual(['La respuesta no es un JSON válido con la forma pedida'])
  expect(readAnswer('{"payslips":[]}').problems).toEqual(['No hay ninguna nómina en la respuesta'])
})

test('pageRanges: in order, inside the document, no overlaps', () => {
  expect(pageRanges('{"payslips":[[4,6],[1,3],[7,7]]}', 7)).toEqual([[1, 3], [4, 6], [7, 7]])
  expect(pageRanges('[[1,2],[2,3],[5,9],[0,1],[3,"4"]]', 8)).toEqual([[1, 2]])
  expect(pageRanges('nada', 5)).toEqual([])
})

test('readingFor: the reading for a stored payslip, by amounts, then kind, then the only one of its month', () => {
  const readings = [slip(6, 'Ordinaria', 3000), slip(6, 'Paga extra', 2500), slip(7, 'Ordinaria', 3000)]
  expect(readingFor(readings, slip(6, 'Paga extra', 2400))?.gross).toBe(2500)
  expect(readingFor(readings, slip(6, '', 3000))?.kind).toBe('Ordinaria')
  expect(readingFor(readings, slip(7, 'Atrasos', 100))?.month).toBe(7) // the only one of July
  expect(readingFor(readings, slip(6, 'Atrasos', 100))).toBeUndefined() // June has two: which?
  expect(readingFor(readings, slip(8, 'Ordinaria', 3000))).toBeUndefined()
})
