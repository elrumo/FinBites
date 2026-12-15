import { expect, test } from 'bun:test'
import { readFileSync } from 'node:fs'
import { encode, fixtures, resources, SAMPLE_PDF_TEXT, samplePdf } from '../apple/fixtures/build'

// The native app's parity fixtures (apple/fixtures) and bundled resources (laws.json, prompts.json) must match what shared/utils and the server's prompts make now:
// when this fails, run `bun apple/fixtures/generate.ts`, commit the JSON, and update the Swift port to match it.
test('apple/fixtures are up to date', async () => {
  const stale: string[] = []
  for (const [name, value] of Object.entries(await fixtures())) {
    if (readFileSync(`apple/fixtures/${name}.json`, 'utf8') !== encode(value)) stale.push(`${name}.json`)
  }
  for (const [path, value] of Object.entries(await resources())) {
    if (readFileSync(`apple/${path}`, 'utf8') !== encode(value)) stale.push(path)
  }
  if (!Buffer.from(samplePdf(SAMPLE_PDF_TEXT)).equals(readFileSync('apple/fixtures/sample-payslip.pdf'))) stale.push('sample-payslip.pdf')
  expect(stale, 'run `bun apple/fixtures/generate.ts`').toEqual([])
})
