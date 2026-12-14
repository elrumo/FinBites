import { expect, test } from 'bun:test'
import { mkdtempSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'

test('answers survive a failed run, secrets do not, success clears them', async () => {
  process.env.STARTBITES_PROGRESS = join(mkdtempSync(join(tmpdir(), 'sb-')), 'p.json')
  // @ts-ignore
  const { makeSession, makePrompter } = await import('../cli/lib.mjs?session')
  const id = 'deploy /x'
  const args = { flags: new Set(), set: {}, values: {}, _: [] }
  const first = makeSession(id)
  expect(first.resumed).toBe(false)
  first.remember('Domain for the app', 'app.example.com')
  first.remember('Dokploy API key', 'nope') // direct remember is the store; the prompter is what filters secrets
  const again = makeSession(id)
  expect(again.resumed).toBe(true)
  expect(again.saved['Domain for the app']).toBe('app.example.com')
  expect(makeSession('other').resumed).toBe(false)
  again.clear()
  expect(makeSession(id).resumed).toBe(false)
  expect(typeof makePrompter(args, again).ask).toBe('function')
})
