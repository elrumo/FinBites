import { afterAll, expect, test } from 'bun:test'
import { createHash } from 'node:crypto'
import { decode } from '@toon-format/toon'
import { demoPayslips } from '../shared/utils/demo'
import type { Txn } from '../shared/utils/money'
import { accountTools, mcpAnswer, payslipsAnswer, table, txnsAnswer } from '../server/utils/mcp'
import { allowedRedirect, openCode, pkceMatches, sealCode } from '../server/utils/oauth'

// The MCP server (server/utils/mcp.ts), its OAuth sign-in (server/utils/oauth.ts) and the stdio relay a password
// login uses (mcp/finbites.mjs).
process.env.PARSE_MASTER_KEY ||= 'test-master-key'

test('OAuth codes: sealed, bound to their redirect and PKCE challenge, and short-lived', () => {
  const verifier = 'a'.repeat(43)
  const challenge = createHash('sha256').update(verifier).digest('base64url')
  const code = sealCode({ token: 'r:abc', challenge, redirect: 'http://localhost:5555/callback' }, 1_000)
  expect(code).not.toContain('r:abc')
  expect(openCode(code, 2_000)).toMatchObject({ token: 'r:abc', redirect: 'http://localhost:5555/callback' })
  expect(openCode(code, 1_000 + 301_000)).toBeNull() // past 5 minutes
  expect(openCode(`${code.slice(0, -4)}AAAA`, 2_000)).toBeNull() // tampered
  expect(openCode('nonsense')).toBeNull()
  expect(pkceMatches(verifier, challenge)).toBe(true)
  expect(pkceMatches('b'.repeat(43), challenge)).toBe(false)
  expect(pkceMatches(undefined, challenge)).toBe(false)
})

test('codes only go back to this computer or Claude\'s callback', () => {
  expect(allowedRedirect('http://localhost:61234/callback')).toBe(true)
  expect(allowedRedirect('http://127.0.0.1:8080/cb')).toBe(true)
  expect(allowedRedirect('https://claude.ai/api/mcp/auth_callback')).toBe(true)
  expect(allowedRedirect('https://evil.example/api/mcp/auth_callback')).toBe(false)
  expect(allowedRedirect('https://claude.ai/somewhere-else')).toBe(false)
  expect(allowedRedirect('http://localhost.evil.example/cb')).toBe(false)
  expect(allowedRedirect('https://localhost/cb')).toBe(false)
  expect(allowedRedirect('http://localhost:1/cb#frag')).toBe(false)
  expect(allowedRedirect('javascript:alert(1)')).toBe(false)
})

test('the assistant reads the accounts with these tools, all but payslips (its prompt has them)', () => {
  const tools = accountTools('u1')
  expect(tools.map(t => t.name)).toEqual(['accounts', 'transactions', 'analysis', 'recurring', 'investments'])
  expect(tools.find(t => t.name === 'transactions')!.parameters).toMatchObject({ type: 'object', properties: { q: { type: 'string' }, dir: { enum: ['in', 'out'] } } })
})

test('JSON-RPC: handshake, tools, a call, its failure, notifications', async () => {
  const tools = [
    { name: 'echo', description: 'd', properties: { x: { type: 'string' } }, run: async (_: string, a: any) => ({ rows: [{ x: a.x, empty: '' }] }) },
    { name: 'boom', description: 'd', run: async () => { throw Object.assign(new Error('raw'), { statusMessage: 'Demasiadas peticiones' }) } }
  ]
  const init: any = await mcpAnswer('u1', { jsonrpc: '2.0', id: 1, method: 'initialize', params: { protocolVersion: '2025-06-18' } }, tools)
  expect(init.result).toMatchObject({ protocolVersion: '2025-06-18', capabilities: { tools: {} }, serverInfo: { name: 'finbites' } })
  const list: any = await mcpAnswer('u1', { jsonrpc: '2.0', id: 2, method: 'tools/list' }, tools)
  expect(list.result.tools[0]).toMatchObject({ name: 'echo', inputSchema: { type: 'object', properties: { x: { type: 'string' } } }, annotations: { readOnlyHint: true } })
  const call: any = await mcpAnswer('u1', { jsonrpc: '2.0', id: 3, method: 'tools/call', params: { name: 'echo', arguments: { x: 'hi' } } }, tools)
  expect(decode(call.result.content[0].text)).toEqual({ rows: [{ x: 'hi', empty: '' }] })
  const boom: any = await mcpAnswer('u1', { jsonrpc: '2.0', id: 4, method: 'tools/call', params: { name: 'boom' } }, tools)
  expect(boom.result).toEqual({ content: [{ type: 'text', text: 'Demasiadas peticiones' }], isError: true })
  expect(((await mcpAnswer('u1', { jsonrpc: '2.0', id: 5, method: 'tools/call', params: { name: 'nope' } }, tools)) as any).error.code).toBe(-32602)
  expect(((await mcpAnswer('u1', { jsonrpc: '2.0', id: 6, method: 'resources/list' }, tools)) as any).error.code).toBe(-32601)
  expect(await mcpAnswer('u1', { jsonrpc: '2.0', method: 'notifications/initialized' }, tools)).toBeUndefined()
})

test('answers carry only what has something: a column empty in every row goes', () => {
  expect(table([{ a: 1, b: '', c: null }, { a: 2, b: '', c: 'x' }])).toEqual([{ a: 1, c: '' }, { a: 2, c: 'x' }])
  const txn = (o: Partial<Txn>): Txn => ({ id: 't', account: 'a1', externalId: 'e', kind: 'payment', status: 'booked', amount: -1234, currency: 'EUR', bookingDate: '2026-12-01', description: 'MERCADONA', counterparty: 'MERCADONA', tags: [], note: '', category: 'supermercado', ...o })
  const r = txnsAnswer({ items: [txn({}), txn({ amount: 500, currency: 'USD', description: 'Refund 123', counterparty: 'Acme', status: 'pending' })], total: 150, eur: { in: 461, out: -1234 }, moved: { in: 0, out: 0, count: 0 } }, 0, new Map([['a1', 'Nómina']]))
  expect(r).toMatchObject({ total: 150, next: 1, in: 4.61, out: -12.34 })
  expect(r).not.toHaveProperty('betweenOwnAccounts')
  expect(r.items).toEqual([
    { date: '2026-12-01', amount: -12.34, currency: '', account: 'Nómina', payee: 'MERCADONA', description: '', category: 'supermercado', pending: '' },
    { date: '2026-12-01', amount: 5, currency: 'USD', account: 'Nómina', payee: 'Acme', description: 'Refund 123', category: 'supermercado', pending: 'pending' }
  ])
  // The assistant's call (accountTools) gets each movement's id, to link to it.
  expect(txnsAnswer({ items: [txn({})], total: 1, eur: { in: 0, out: -1234 }, moved: { in: 0, out: 0, count: 0 } }, 0, new Map(), true).items[0]).toMatchObject({ id: 't', payee: 'MERCADONA' })
})

test('payslips: the years side by side, a year a row each, a month in full', () => {
  const ps = demoPayslips()
  expect(payslipsAnswer(ps, []).split('\n')[0]).toMatch(/^year: \d{4}( \| \d{4})*$/)
  const { year, month } = ps.at(-1)!
  const rows = (decode(payslipsAnswer(ps, [], year)) as any).payslips
  expect(rows.length).toBe(ps.filter(p => p.year === year).length)
  expect(rows[0]).toContainKeys(['month', 'gross', 'deductions', 'net', 'irpfPct'])
  const one = payslipsAnswer(ps, [], year, month)
  expect(one).toContain('concept types:')
  expect(one.match(/^\d{4}-\d\d/gm)!.length).toBe(ps.filter(p => p.year === year && p.month === month).length)
  expect(payslipsAnswer(ps, [], 1999)).toStartWith('No payslips in 1999')
})

// ---- the stdio relay, against a fake /mcp ----

const asked: { body: any, auth: string | null }[] = []
const server = Bun.serve({
  port: 0,
  async fetch(req) {
    const body = await req.json() as any
    asked.push({ body, auth: req.headers.get('authorization') })
    if (body.method === 'tools/list' && body.id === 99) return new Response('', { status: 401 })
    if (body.id === undefined) return new Response(null, { status: 202 })
    return new Response(JSON.stringify({ jsonrpc: '2.0', id: body.id, result: { ok: true } }, null, 2), { headers: { 'content-type': 'application/json' } })
  }
})
const proc = Bun.spawn(['node', `${import.meta.dir}/../mcp/finbites.mjs`], {
  stdin: 'pipe', stdout: 'pipe',
  env: { ...process.env, FINBITES_URL: `http://localhost:${server.port}/`, FINBITES_TOKEN: 'r:test-token' }
})
afterAll(() => { proc.kill(); server.stop() })

const lines = proc.stdout.pipeThrough(new TextDecoderStream()).getReader()
let buffer = ''
async function nextLine() {
  while (!buffer.includes('\n')) buffer += (await lines.read()).value
  const [line, ...rest] = buffer.split('\n')
  buffer = rest.join('\n')
  return JSON.parse(line!)
}
const send = (msg: object) => { proc.stdin.write(`${JSON.stringify(msg)}\n`); proc.stdin.flush() }

test('the stdio relay sends each message to /mcp with the token, one line back per answer', async () => {
  send({ jsonrpc: '2.0', id: 1, method: 'initialize', params: {} })
  expect(await nextLine()).toEqual({ jsonrpc: '2.0', id: 1, result: { ok: true } })
  expect(asked.at(-1)).toEqual({ body: { jsonrpc: '2.0', id: 1, method: 'initialize', params: {} }, auth: 'Bearer r:test-token' })
  send({ jsonrpc: '2.0', method: 'notifications/initialized' })
  send({ jsonrpc: '2.0', id: 99, method: 'tools/list' })
  const expired = await nextLine() // the notification got no line
  expect(expired.id).toBe(99)
  expect(expired.error.message).toContain('login')
})
