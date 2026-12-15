import { expect, test } from 'bun:test'
import { getDocumentProxy } from 'unpdf'
import { layoutText } from '../server/utils/payslips'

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

test('layoutText: a row on one line, top to bottom, with a devengo and a deduccion in their own columns', async () => {
  const text = await layoutText(await getDocumentProxy(pdf([
    [60, 690, 'I.R.P.F.'], [490, 690, '314,50'],
    [60, 700, 'Salario base'], [400, 701.5, '1.650,00'] // a cell a little off its row's baseline
  ])))
  const [page, earning, deduction] = text.split('\n')
  expect(page).toBe('--- Página 1 ---')
  expect(earning).toMatch(/^ +Salario base +1\.650,00$/)
  expect(deduction).toMatch(/^ +I\.R\.P\.F\. +314,50$/)
  expect(deduction!.indexOf('314,50')).toBeGreaterThan(earning!.indexOf('1.650,00') + 15)
})
