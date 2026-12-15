import { afterAll, expect, test } from 'bun:test'
import { type ChatMessage, llmStream, type Tool } from '../server/utils/litellm'

// A fake provider per protocol: asks for `cotizacion` first, then answers with what the tool returned.
const seen: { path: string, body: any }[] = []
const sse = (events: unknown[]) => new Response(events.map(e => `data: ${typeof e === 'string' ? e : JSON.stringify(e)}\n\n`).join(''), { headers: { 'Content-Type': 'text/event-stream' } })
const server = Bun.serve({
  port: 0,
  async fetch(req) {
    const path = new URL(req.url).pathname
    const body = await req.json() as any
    seen.push({ path, body })
    if (path === '/notools/chat/completions') {
      if (body.tools) return Response.json({ error: { message: 'model does not support tools' } }, { status: 400 })
      return sse([{ choices: [{ delta: { content: 'Sin datos' } }] }, '[DONE]'])
    }
    if (path === '/openai/chat/completions') {
      const result = body.messages.find((m: any) => m.role === 'tool')
      if (result) return sse([{ choices: [{ delta: { content: `Precio ${JSON.parse(result.content).price}` } }] }, '[DONE]'])
      const piece = (call: object) => ({ choices: [{ delta: { tool_calls: [{ index: 0, ...call }] } }] })
      const think = (t: string) => ({ choices: [{ delta: { reasoning_content: t } }] })
      return sse([think('Necesito '), think('el precio'), { choices: [{ delta: { content: 'Miro.' } }] }, piece({ id: 'c1', type: 'function', function: { name: 'cotizacion', arguments: '{"simbolo":' } }), piece({ function: { arguments: '"IBM"}' } }), '[DONE]'])
    }
    if (path === '/anthropic/messages') {
      const result = body.messages.at(-1).content[0]
      if (result?.type === 'tool_result') return sse([{ type: 'content_block_delta', index: 0, delta: { type: 'text_delta', text: `Precio ${JSON.parse(result.content).price}` } }])
      return sse([
        { type: 'content_block_start', index: 0, content_block: { type: 'tool_use', id: 'tu1', name: 'cotizacion', input: {} } },
        { type: 'content_block_delta', index: 0, delta: { type: 'input_json_delta', partial_json: '{"simbolo": "IBM"}' } },
        { type: 'message_delta', delta: { stop_reason: 'tool_use' } }
      ])
    }
    if (path === '/chatgpt/responses') {
      const result = body.input.find((i: any) => i.type === 'function_call_output')
      if (result) return sse([{ type: 'response.output_text.delta', delta: `Precio ${JSON.parse(result.output).price}` }, { type: 'response.completed', response: {} }])
      return sse([{ type: 'response.output_item.done', item: { type: 'function_call', call_id: 'fc1', name: 'cotizacion', arguments: '{"simbolo":"IBM"}' } }, { type: 'response.completed', response: {} }])
    }
    return new Response('?', { status: 404 })
  }
})
afterAll(() => server.stop())

const base = `http://localhost:${server.port}`
const msgs: ChatMessage[] = [{ role: 'system', content: 'S' }, { role: 'user', content: '¿IBM?' }]
const asked: unknown[] = []
const tools: Tool[] = [{ name: 'cotizacion', description: 'd', parameters: { type: 'object' }, run: async a => (asked.push(a), { price: 42 }) }]
const all = async (it: AsyncGenerator<string>) => { let s = ''; for await (const d of it) s += d; return s }

test('tools: openai-compatible streams the call in pieces, gets the result back as a tool message; reasoning is told apart', async () => {
  const told: unknown[] = []
  const thought: string[] = []
  const ai = { provider: 'openai', url: `${base}/openai`, key: 'k' } as const
  expect(await all(llmStream(msgs, { ai, model: 'm', tools, onTool: c => told.push(c), onReasoning: d => thought.push(d) }))).toBe('Miro.\n\nPrecio 42')
  const call = { id: 'c1', name: 'cotizacion', args: { simbolo: 'IBM' } }
  expect(told).toEqual([call, { ...call, result: { price: 42 } }]) // before it runs, then with its result
  expect(thought.join('')).toBe('Necesito el precio')
  const [first, second] = seen.slice(-2)
  expect(first!.body.tools).toEqual([{ type: 'function', function: { name: 'cotizacion', description: 'd', parameters: { type: 'object' } } }])
  expect(second!.body.messages.slice(2)).toEqual([
    { role: 'assistant', content: 'Miro.', tool_calls: [{ id: 'c1', type: 'function', function: { name: 'cotizacion', arguments: '{"simbolo":"IBM"}' } }] },
    { role: 'tool', tool_call_id: 'c1', content: '{"price":42}' }
  ])
})

test('tools: anthropic tool_use and tool_result blocks', async () => {
  const ai = { provider: 'anthropic', url: `${base}/anthropic`, key: 'k' } as const
  expect(await all(llmStream(msgs, { ai, model: 'm', tools }))).toBe('Precio 42')
  const second = seen.at(-1)!.body
  expect(second.tools).toEqual([{ name: 'cotizacion', description: 'd', input_schema: { type: 'object' } }])
  expect(second.messages.slice(1)).toEqual([
    { role: 'assistant', content: [{ type: 'tool_use', id: 'tu1', name: 'cotizacion', input: { simbolo: 'IBM' } }] },
    { role: 'user', content: [{ type: 'tool_result', tool_use_id: 'tu1', content: '{"price":42}' }] }
  ])
})

test('tools: chatgpt plan function_call items, never stored', async () => {
  const ai = { provider: 'chatgpt', url: `${base}/chatgpt`, key: 'k' } as const
  expect(await all(llmStream(msgs, { ai, model: 'm', tools }))).toBe('Precio 42')
  const second = seen.at(-1)!.body
  expect(second.store).toBe(false)
  expect(second.input.slice(1)).toEqual([
    { type: 'function_call', call_id: 'fc1', name: 'cotizacion', arguments: '{"simbolo":"IBM"}' },
    { type: 'function_call_output', call_id: 'fc1', output: '{"price":42}' }
  ])
  expect(asked).toEqual([{ simbolo: 'IBM' }, { simbolo: 'IBM' }, { simbolo: 'IBM' }])
})

test('tools: a model that refuses them still answers, without', async () => {
  const ai = { provider: 'openai', url: `${base}/notools`, key: 'k' } as const
  expect(await all(llmStream(msgs, { ai, model: 'm', tools }))).toBe('Sin datos')
})
