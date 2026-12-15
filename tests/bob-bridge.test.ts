import { afterAll, expect, test } from 'bun:test'
import { chmodSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { llmChat, llmStream } from '../server/utils/litellm'

// public/bob-bridge.mjs against a fake `bob acp`: it refuses the custom mode and wants a sign-in first, asks
// for a tool permission, thinks, then answers with the prompt it got. Its log says what the bridge sent.
const dir = mkdtempSync(join(tmpdir(), 'bob-bridge-'))
const log = join(dir, 'log')
const fake = join(dir, 'bob')
writeFileSync(log, '')
writeFileSync(fake, `#!/usr/bin/env node
const { appendFileSync } = require('node:fs')
appendFileSync(${JSON.stringify(log)} + '.args', process.argv.slice(2).join(' '))
const out = m => process.stdout.write(JSON.stringify({ jsonrpc: '2.0', ...m }) + '\\n')
let signedIn = false, n = 0, asked
require('node:readline').createInterface({ input: process.stdin }).on('line', (line) => {
  const m = JSON.parse(line)
  if (!m.method) return asked?.(m.result) // our permission request, answered
  appendFileSync(${JSON.stringify(log)}, [m.method, m.params?._meta?.['bob/mode'] || ''].join(' ').trim() + '\\n')
  if (m.method === 'session/new') {
    if (m.params._meta['bob/mode'] !== 'ask') return out({ id: m.id, error: { code: -32602, message: 'Unknown mode' } })
    if (!signedIn) return out({ id: m.id, error: { code: -32000, message: 'Authentication required' } })
    return out({ id: m.id, result: { sessionId: 's' + ++n } })
  }
  if (m.method === 'authenticate') signedIn = true
  if (m.method !== 'session/prompt') return out({ id: m.id, result: {} })
  const sessionId = m.params.sessionId
  const update = (kind, text) => out({ method: 'session/update', params: { sessionId, update: { sessionUpdate: kind, content: { type: 'text', text } } } })
  out({ id: 'p1', method: 'session/request_permission', params: { sessionId, options: [] } })
  asked = (r) => {
    update('agent_thought_chunk', 'Pienso')
    update('agent_message_chunk', 'permiso:' + r.outcome.outcome + ' ')
    update('agent_message_chunk', m.params.prompt.map(b => b.type === 'text' ? b.text : b.type + ':' + b.mimeType).join(' | '))
    out({ id: m.id, result: { stopReason: 'end_turn' } })
  }
})
`)
chmodSync(fake, 0o755)

const bridge = Bun.spawn(['node', 'public/bob-bridge.mjs'], { env: { ...process.env, PORT: '0', BOB_BIN: fake }, stdout: 'pipe', stderr: 'inherit' })
afterAll(() => {
  bridge.kill()
  rmSync(dir, { recursive: true, force: true })
})
// Its address, then "Bob listo." once the warm-up session (mode, sign-in) is done.
let printed = ''
const reader = bridge.stdout.pipeThrough(new TextDecoderStream()).getReader()
while (!printed.includes('Bob listo.')) printed += (await reader.read()).value ?? ''
const url = printed.match(/http:\/\/127\.0\.0\.1:\d+/)![0]
const ai = { provider: 'openai' as const, url, key: '' }

test('starts in Ask mode once the custom one is refused, signing in once', () => {
  expect(readFileSync(`${log}.args`, 'utf8')).toBe('acp --trust --disable-mcp --disable-subagents')
  expect(readFileSync(log, 'utf8').split('\n').filter(Boolean)).toEqual([
    'initialize', 'session/new financebites', 'session/new ask', 'authenticate', 'session/new ask', 'session/delete'
  ])
})

test('answers the chat API with Bob: the conversation in one prompt, tools refused, session deleted', async () => {
  const { text } = await llmChat([{ role: 'system', content: 'Lee la nómina.' }, { role: 'user', content: 'Texto del PDF' }], { ai, model: 'bob' })
  expect(text).toBe('permiso:cancelled Lee la nómina.\n\nUser: Texto del PDF')
  expect(readFileSync(log, 'utf8')).toEndWith('session/new ask\nsession/prompt\nsession/delete\n')
})

test('streams, with reasoning and images, and ignores function tools', async () => {
  const thoughts: string[] = []
  let text = ''
  const messages = [
    { role: 'user' as const, content: 'Hola' },
    { role: 'assistant' as const, content: 'Hola, ¿qué tal?' },
    { role: 'user' as const, content: [{ type: 'text' as const, text: 'Mira' }, { type: 'image' as const, url: 'data:image/png;base64,iVBO' }] }
  ]
  const tools = [{ name: 'cotizacion', description: 'Precio', parameters: { type: 'object' }, run: async () => ({}) }]
  for await (const d of llmStream(messages, { ai, model: 'bob', tools, onReasoning: t => thoughts.push(t) })) text += d
  expect(text).toBe('permiso:cancelled User: Hola\n\nAssistant: Hola, ¿qué tal?\n\nUser: Mira | image:image/png')
  expect(thoughts).toEqual(['Pienso'])
})

test('lists one model, and refuses browsers', async () => {
  expect(await (await fetch(`${url}/v1/models`)).json()).toMatchObject({ data: [{ id: 'bob' }] })
  const res = await fetch(`${url}/chat/completions`, { method: 'POST', headers: { Origin: 'https://example.com' }, body: '{}' })
  expect(res.status).toBe(403)
})

test('says it is ready, with a log of connections and requests', async () => {
  const s = await (await fetch(`${url}/status`)).json() as { status: string, error: string, log: { text: string, error: boolean }[] }
  expect(s.status).toBe('ready')
  const lines = s.log.map(l => l.text)
  expect(lines).toContain('Bob necesita que inicies sesión: sigue los pasos en tu navegador.')
  expect(lines.some(l => l.startsWith('Bob listo.'))).toBe(true)
  expect(lines.some(l => l.startsWith('financeBites se conectó desde'))).toBe(true)
  expect(lines.filter(l => /^#\d+ Respondida en/.test(l))).toHaveLength(2)
  expect(s.log.find(l => l.text.startsWith('Rechazo las peticiones de un navegador'))?.error).toBe(true)
})

test('without Bob Shell: says why, and «Probar conexión» retries', async () => {
  const lost = Bun.spawn(['node', 'public/bob-bridge.mjs'], { env: { ...process.env, PORT: '0', BOB_BIN: join(dir, 'missing') }, stdout: 'pipe', stderr: 'pipe' })
  try {
    let printed = ''
    const reader = lost.stdout.pipeThrough(new TextDecoderStream()).getReader()
    while (!printed.includes('Arrancando Bob')) printed += (await reader.read()).value ?? ''
    const at = printed.match(/http:\/\/127\.0\.0\.1:\d+/)![0]
    const status = async () => (await fetch(`${at}/status`)).json() as Promise<{ status: string, error: string, log: { text: string }[] }>
    let s = await status()
    for (let i = 0; s.status !== 'error' && i < 50; i++) s = await (Bun.sleep(20).then(status))
    expect(s).toMatchObject({ status: 'error', error: expect.stringContaining('No encuentro') })
    const res = await fetch(`${at}/models`)
    expect(res.status).toBe(503)
    expect((await status()).log.map(l => l.text)).toContain('Reintentando: financeBites probó la conexión.')
  } finally {
    lost.kill()
  }
})
