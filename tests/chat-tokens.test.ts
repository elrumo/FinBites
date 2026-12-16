import { afterAll, expect, test } from 'bun:test'
import { decode } from '@toon-format/toon'
import { encode } from 'gpt-tokenizer'
import { askTurns } from '../server/utils/ask'
import { askSystem, lotsTable, payslipsText, yearsTable } from '../server/utils/askPrompt'
import { type ChatMessage, llmStream, type Tool } from '../server/utils/litellm'
import { normativaTool } from '../server/utils/renta'
import { recentFiles } from '../shared/utils/chat'
import { demoPayslips } from '../shared/utils/demo'
import { annual, byYear, round, tagOf } from '../shared/utils/payroll'
import { lots, type Quote } from '../shared/utils/shares'

// The assistant's prompt (server/utils/askPrompt.ts): what it costs, that it says everything the JSON said, and
// that the providers are asked to cache it. Tokens are counted with OpenAI's o200k tokenizer.
const tokens = (s: string) => encode(s).length
const ps = demoPayslips()
const company: Quote = {
  symbol: 'IBM', name: 'IBM', exchange: 'NYSE', currency: 'USD', price: 251.37, eur: 216.18, rate: 0.86, time: '2026-12-15T15:30:00.000Z',
  points: Array.from({ length: 30 }, (_, i) => ({ date: `${2024 + Math.floor(i / 12)}-${String(i % 12 + 1).padStart(2, '0')}-01`, close: 200.123456789 + i, eur: 180.987654321 + i }))
}

test('the payslips cost a fifth fewer tokens than as JSON, the share lots 40 % fewer', () => {
  const json = JSON.stringify(ps.map(({ id, hasPdf, createdAt, fileName, ...p }) => ({ ...p, items: p.items.map(x => [x[0], x[1], x[2], tagOf(x)]) })))
  const { legend, payslips } = payslipsText(ps)
  expect(tokens(legend + payslips)).toBeLessThan(tokens(json) * 0.82)
  const owned = lots(ps, company)
  expect(tokens(lotsTable(owned))).toBeLessThan(tokens(JSON.stringify(owned)) * 0.6)
  // The whole system prompt for the demo, with the company's shares: it was 12.1k tokens as JSON.
  const prompt = askSystem({ who: 'Ana', payslips: ps, company, profiles: [] }).map(p => p.text).join('\n\n')
  expect(tokens(prompt)).toBeLessThan(10_200)
})

test('nothing is lost: every amount of every payslip is there, next to its name', () => {
  const { legend, payslips } = payslipsText(ps)
  const blocks = payslips.split(/\n(?=\d{4}-\d{2} )/)
  expect(blocks.length).toBe(ps.length)
  for (const [i, p] of [...ps].entries()) {
    const b = blocks[i]!
    expect(b.startsWith(`${p.year}-${String(p.month).padStart(2, '0')} ${p.kind}: bruto ${round(p.gross)}; deducciones ${round(p.ded)}; líquido ${round(p.net)}; IRPF ${p.rate} %`)).toBe(true)
    for (const x of p.items) {
      if (x[1]) expect(b).toContain(`${x[0]} ${round(x[1])}`)
      if (x[2]) expect(b).toContain(`${x[0]} ${round(x[2])}`)
      expect(legend).toContain(`${x[2] ? '-' : '+'}${x[0]}`) // its type, said once
    }
    for (const [c, v] of p.employer) expect(b).toContain(`${c} ${round(v)}`)
  }
  // A concept whose type changes says it on its line.
  const odd = ps.map((p, i) => i === 2 ? { ...p, items: p.items.map(x => x[0] === 'Incentivos' ? [x[0], x[1], x[2], 'other'] as typeof x : x) } : p)
  const text = payslipsText(odd)
  expect(text.payslips).toContain('Incentivos 900 (other)')
  expect(text.legend).not.toContain('Incentivos')
})

test('nothing is lost: the yearly summaries and the lots read back to the same figures', () => {
  const lines = Object.fromEntries(yearsTable(ps).split('\n').map(l => [l.slice(0, l.indexOf(':')), l.slice(l.indexOf(':') + 2).split(' | ').map(Number)]))
  const years = byYear(ps)
  for (const [i, [y, list]] of [...years].entries()) {
    const a = annual(y, list, years.get(y + 1))
    expect(lines.year![i]).toBe(y)
    for (const k of ['gross', 'net', 'salary', 'earned', 'withheld', 'employerSS'] as const) expect(lines[k]![i]).toBe(round(a[k]))
    expect(lines['cats.kind']![i]).toBe(round(a.cats.kind))
    expect(lines['estimate.refund']![i]).toBe(round(a.estimate.refund))
  }
  const owned = lots(ps, company)
  const back = (decode(lotsTable(owned)) as any).lots
  expect(back.length).toBe(owned.length)
  for (const [i, l] of owned.entries()) {
    expect(back[i]).toEqual({ year: l.year, month: l.month, kind: l.kind, cost: round(l.cost), 'price.date': l.price!.date, 'price.close': round(l.price!.close), 'price.eur': round(l.price!.eur), shares: Math.round(l.shares * 1e4) / 1e4, value: round(l.value) })
  }
})

test('the cached part is the same whatever the day, the price or the mode; those go last', () => {
  const day = (d: string) => new Date(`${d}T10:00:00Z`)
  const a = askSystem({ who: 'Ana', payslips: ps, company, profiles: [], today: day('2026-12-15') })
  const b = askSystem({ who: 'Ana', payslips: ps, company: { ...company, price: 260, time: '2026-12-16T15:30:00.000Z' }, profiles: [], today: day('2026-12-16'), mode: 'widget' })
  expect(a.map(p => p.type === 'text' && Boolean(p.cache))).toEqual([true, false, false])
  expect(a[0]).toEqual(b[0])
  expect((a[0] as any).text).not.toContain('2026-12-15')
  expect((a[2] as any).text).toStartWith('Hoy es 2026-12-15.')
  expect((b[2] as any).text).toContain('WIDGET:')
  // The renta profiles sit between them: they change when the assistant saves, the payslips don't.
  const c = askSystem({ who: 'Ana', payslips: ps, profiles: [{ year: 2025, facts: ['Alquiler'], items: [], next: null, summary: '' }], today: day('2026-12-15') })
  expect(c[0]).toEqual(askSystem({ who: 'Ana', payslips: ps, profiles: [], today: day('2026-12-15') })[0])
  expect((c[1] as any).text).toContain('"facts":["Alquiler"]')
})

test('history: older answers without component code, older attachments by name, the start moves a few turns at a time', () => {
  const vue = 'Mira:\n```vue\n<template><div>x</div></template>\n```\nListo.'
  const turns = askTurns([
    { role: 'user', content: 'q1', files: [{ name: 'a.txt', type: 'text/plain', text: 'AAA' }] },
    { role: 'assistant', content: vue },
    { role: 'user', content: 'q2' }, { role: 'assistant', content: 'a2' },
    { role: 'user', content: 'q3' }, { role: 'assistant', content: vue },
    { role: 'user', content: 'q4', files: [{ name: 'b.txt', type: 'text/plain', text: 'BBB' }] }
  ])
  expect(turns[0]!.content).toBe('q1\n\n[Adjunto de una pregunta anterior, que ya no se envía: a.txt. Si lo necesitas, pide que lo vuelva a adjuntar]')
  expect(turns[1]!.content).toBe('Mira:\n[componente Vue que ya se mostró; su código no se repite aquí]\nListo.')
  expect(turns[5]!.content).toBe(vue) // the latest answer, which the next question may be about
  expect(turns[6]!.content).toBe('q4\n\n[Adjunto: b.txt]\nBBB')
  // the page sends them so already: the latest 3 questions with their files
  const sent = recentFiles([1, 2, 3, 4].map(i => ({ role: 'user', content: `q${i}`, files: [{ name: `${i}.png`, type: 'image/png', url: 'data:…' }] })))
  expect(sent.map(t => t.files[0]!.url)).toEqual([undefined, 'data:…', 'data:…', 'data:…'])

  const long = (n: number) => Array.from({ length: n }, (_, i) => ({ role: i % 2 ? 'assistant' : 'user', content: `m${i}` }))
  const first = (n: number) => askTurns(long(n))[0]!.content
  expect([20, 21, 25, 26, 27, 31].map(first)).toEqual(['m0', 'm6', 'm6', 'm6', 'm12', 'm12'])
  expect(askTurns(long(27)).length).toBe(15) // not less than MAX_MESSAGES - DROP_STEP
})

// A fake provider that records each request and asks for normativa_renta once.
const seen: { path: string, body: any }[] = []
const sse = (events: unknown[]) => new Response(events.map(e => `data: ${typeof e === 'string' ? e : JSON.stringify(e)}\n\n`).join(''), { headers: { 'Content-Type': 'text/event-stream' } })
const server = Bun.serve({
  port: 0,
  async fetch(req) {
    const path = new URL(req.url).pathname
    const body = await req.json() as any
    seen.push({ path, body })
    if (path.endsWith('/messages')) {
      if (body.messages.at(-1).content[0]?.type === 'tool_result') return sse([{ type: 'content_block_delta', index: 0, delta: { type: 'text_delta', text: 'OK' } }])
      return sse([{ type: 'content_block_start', index: 0, content_block: { type: 'tool_use', id: 't1', name: 'normativa_renta', input: {} } }, { type: 'content_block_delta', index: 0, delta: { type: 'input_json_delta', partial_json: '{"ejercicio":2025}' } }])
    }
    if (path.endsWith('/responses')) return sse([{ type: 'response.output_text.delta', delta: 'OK' }, { type: 'response.completed', response: {} }])
    return sse([{ choices: [{ delta: { content: 'OK' } }] }, '[DONE]'])
  }
})
afterAll(() => server.stop())
const base = `http://localhost:${server.port}`
const all = async (it: AsyncGenerator<string>) => { let s = ''; for await (const d of it) s += d; return s }
// renta.ts uses Nuxt's auto-imports
Object.assign(globalThis, await import('../shared/utils/rentaLaw'), await import('../shared/utils/renta'))
const system = (): ChatMessage => ({ role: 'system', content: [{ type: 'text', text: 'STABLE', cache: true }, { type: 'text', text: 'PROFILES' }, { type: 'text', text: 'TODAY' }] })

test('anthropic: cache_control after the stable part and on the last message, every round; the model reads the law without the sources list', async () => {
  const told: any[] = []
  const ai = { provider: 'anthropic', url: `${base}/anthropic`, key: 'k' } as const
  expect(await all(llmStream([system(), { role: 'user', content: 'Q' }], { ai, model: 'm', tools: [normativaTool as Tool], onTool: c => told.push(c) }))).toBe('OK')
  const [first, second] = seen.slice(-2).map(r => r.body)
  expect(first.system).toEqual([{ type: 'text', text: 'STABLE', cache_control: { type: 'ephemeral' } }, { type: 'text', text: 'PROFILES' }, { type: 'text', text: 'TODAY' }])
  expect(first.messages).toEqual([{ role: 'user', content: [{ type: 'text', text: 'Q', cache_control: { type: 'ephemeral' } }] }])
  // round 2: the breakpoint moved to the tool result; the question before it is the same block, read from the cache
  expect(second.messages[0]).toEqual({ role: 'user', content: [{ type: 'text', text: 'Q' }] })
  const result = second.messages.at(-1).content.at(-1)
  expect(result.cache_control).toEqual({ type: 'ephemeral' })
  const read = JSON.parse(result.content)
  expect(read.fuentes).toBeUndefined()
  expect(read.texto).toContain('FUENTES:')
  expect(told.at(-1).result.fuentes.length).toBeGreaterThan(0) // the page still gets its links
})

test('openai-compatible and the chatgpt plan: one system text; prompt_cache_key only where OpenAI takes it', async () => {
  await all(llmStream([system(), { role: 'user', content: 'Q' }], { ai: { provider: 'openai', url: `${base}/v1`, key: 'k' }, model: 'm' }))
  const chat = seen.at(-1)!.body
  expect(chat.messages[0]).toEqual({ role: 'system', content: 'STABLE\n\nPROFILES\n\nTODAY' })
  expect(chat.prompt_cache_key).toBeUndefined() // someone's own server may refuse fields it doesn't know
  await all(llmStream([system(), { role: 'user', content: 'Q' }], { ai: { provider: 'chatgpt', url: `${base}/chatgpt`, key: 'k' }, model: 'm' }))
  const plan = seen.at(-1)!.body
  expect(plan.instructions).toBe('STABLE\n\nPROFILES\n\nTODAY')
  expect(plan.prompt_cache_key).toMatch(/^fb-[0-9a-f]{32}$/)
  await all(llmStream([{ role: 'system', content: [{ type: 'text', text: 'STABLE', cache: true }, { type: 'text', text: 'OTHER DAY' }] }, { role: 'user', content: 'Q' }], { ai: { provider: 'chatgpt', url: `${base}/chatgpt`, key: 'k' }, model: 'm' }))
  expect(seen.at(-1)!.body.prompt_cache_key).toBe(plan.prompt_cache_key) // keyed by the cached part only
})
