// Write the parity fixtures (apple/fixtures/*.json and the sample PDF) and the resources the Swift packages bundle:
//   bun apple/fixtures/generate.ts
import { mkdirSync, writeFileSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { encode, fixtures, resources, SAMPLE_PDF_TEXT, samplePdf } from './build'

const dir = import.meta.dir
const write = (path: string, data: string | Uint8Array) => {
  mkdirSync(dirname(path), { recursive: true })
  writeFileSync(path, data)
  console.log(`wrote ${path.slice(path.indexOf('apple/'))}`)
}
for (const [name, value] of Object.entries(await fixtures())) write(join(dir, `${name}.json`), encode(value))
write(join(dir, 'sample-payslip.pdf'), samplePdf(SAMPLE_PDF_TEXT))
for (const [path, value] of Object.entries(await resources())) write(join(dir, '..', path), encode(value))
