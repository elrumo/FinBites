import { expect, test } from 'bun:test'
import { listedDocuments, originOf, type SlipFile } from '../shared/utils/documents'

const statement = { at: '2026-11-02T10:00:00.000Z', fileName: 'enero.csv', imported: 12, skipped: 0, id: 'imp-1', stored: [{ pdfKey: 'pdfs/a.csv', fileName: 'enero.csv' }], type: 'text/csv' }
const oldBroker = { at: '2026-10-01T09:00:00.000Z', fileName: 'n26.pdf, n26-2.pdf', imported: 4, skipped: 1 }
const slip = (objectId: string, month: number, sha256: string | undefined, createdAt: string): SlipFile => ({ objectId, year: 2026, month, sha256, fileName: `n${month}.pdf`, pdfKey: sha256 ? `pdfs/${sha256}.pdf` : null, file: null, createdAt })

test('listedDocuments: imports, payslips by PDF and work documents, newest first', () => {
  const docs = listedDocuments(
    [{ id: 'acc', imports: [statement] }, { id: 'n26', imports: [oldBroker] }],
    new Map([['imp-1', 10]]),
    [slip('a', 6, 'h1', '2026-07-01T00:00:00.000Z'), slip('b', 7, 'h1', '2026-07-01T00:00:01.000Z'), slip('c', 8, undefined, '2026-09-01T00:00:00.000Z')],
    [{ id: 'w', kind: 'convenio', name: 'Convenio', createdAt: '2026-12-01T00:00:00.000Z' }]
  )
  expect(docs.map(d => [d.kind, d.id, d.count, d.linked])).toEqual([
    ['workdoc', 'w', 0, false],
    ['statement', 'imp-1', 10, true], // what still carries its importId, not what it once imported
    ['broker', oldBroker.at, 4, false], // an older broker's import: no importId, its movements can't be told apart
    ['payslip', 'h1', 2, true] // one PDF, two payslips; a payslip without a PDF is no document
  ])
  expect(docs[1]!.files).toEqual(['enero.csv'])
  expect(docs[2]!.files).toEqual([])
  expect(docs[3]!.slips).toEqual([{ id: 'a', year: 2026, month: 6 }, { id: 'b', year: 2026, month: 7 }])
})

test('originOf: a document, a bank (also once disconnected), or unknown', () => {
  const account = { imports: [statement], type: 'checking' as const }
  expect(originOf({ importId: 'imp-1' }, account)).toEqual({ via: 'import', broker: false, import: statement })
  expect(originOf({ importId: 'gone' }, account)).toEqual({ via: 'import', broker: false, import: undefined })
  expect(originOf({}, { ...account, connection: 'c1', institution: { name: 'BBVA' } })).toEqual({ via: 'bank', institution: 'BBVA' })
  expect(originOf({ source: 'bank' }, account)).toEqual({ via: 'bank', institution: undefined })
  expect(originOf({}, { type: 'brokerage' })).toEqual({ via: 'import', broker: true })
  expect(originOf({}, account)).toBeUndefined()
})
