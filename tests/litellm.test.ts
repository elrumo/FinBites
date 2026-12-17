import { afterAll, expect, test } from 'bun:test'
import { type ChatMessage, llmChat, llmModels, llmStream } from '../server/utils/litellm'

// A fake provider: Anthropic's Messages API under /anthropic, OpenAI's chat completions elsewhere. Records each request.
const seen: { path: string, headers: Headers, body: any }[] = []
const sse = (events: unknown[]) => new Response(events.map(e => `data: ${typeof e === 'string' ? e : JSON.stringify(e)}\n\n`).join(''), { headers: { 'Content-Type': 'text/event-stream' } })
const server = Bun.serve({
  port: 0,
  async fetch(req) {
    const url = new URL(req.url)
    const body = req.method === 'POST' ? await req.json() as any : undefined
    seen.push({ path: url.pathname + url.search, headers: req.headers, body })
    if (url.pathname === '/chatgpt/models') return Response.json({ models: [{ slug: 'gpt-b', visibility: 'list' }, { slug: 'old', visibility: 'hide' }, { slug: 'gpt-a', visibility: 'list' }] })
    if (url.pathname === '/chatgpt/responses') {
      const q = body.input[0].content
      const delta = (t: string) => ({ type: 'response.output_text.delta', delta: t })
      if (q === 'LIMIT') return sse([{ type: 'response.created', response: { error: null } }, { type: 'response.failed', response: { error: { code: 'subscription_sharing_usage_limit_exceeded', message: 'limit' } } }])
      return sse([{ type: 'response.created', response: { error: null } }, delta('Ho'), delta('la'), ...(q === 'CUT' ? [] : [{ type: 'response.completed', response: {} }])])
    }
    if (url.pathname.endsWith('/models')) return Response.json({ data: [{ id: 'b' }, { id: 'a' }] })
    if (req.headers.get('x-api-key') === 'bad') return Response.json({ type: 'error', error: { message: 'invalid x-api-key' } }, { status: 401 })
    const text = (t: string) => ({ type: 'content_block_delta', delta: { type: 'text_delta', text: t } })
    if (url.pathname === '/anthropic/messages') return body.stream ? sse([text('Ho'), text('la')]) : Response.json({ model: body.model, content: [{ type: 'text', text: 'Hola' }] })
    const chunk = (t: string) => ({ choices: [{ delta: { content: t } }] })
    return body.stream ? sse([chunk('Ho'), chunk('la'), '[DONE]']) : Response.json({ model: body.model, choices: [{ message: { content: 'Hola' } }] })
  }
})
afterAll(() => server.stop())

const base = `http://localhost:${server.port}`
const msgs: ChatMessage[] = [{ role: 'system', content: 'S' }, { role: 'user', content: 'Q' }]
const all = async (it: AsyncGenerator<string>) => { let s = ''; for await (const d of it) s += d; return s }

test('anthropic: system on its own, key in x-api-key, answers and streams', async () => {
  const ai = { provider: 'anthropic', url: `${base}/anthropic`, key: 'k' } as const
  expect((await llmChat(msgs, { ai, model: 'claude-x', temperature: 0 })).text).toBe('Hola')
  const req = seen.at(-1)!
  expect(req.headers.get('x-api-key')).toBe('k')
  expect(req.headers.get('anthropic-version')).toBe('2023-06-01')
  expect(req.body).toEqual({ model: 'claude-x', system: 'S', messages: [{ role: 'user', content: 'Q' }], stream: false, max_tokens: 8192 })
  expect(await all(llmStream(msgs, { ai, model: 'claude-x' }))).toBe('Hola')
  expect(await llmModels(ai)).toEqual(['a', 'b'])
  expect(seen.at(-1)!.path).toBe('/anthropic/models?limit=1000')
})

test('openai-compatible: bearer key, no temperature or max_tokens', async () => {
  const ai = { provider: 'openai', url: `${base}/v1/`, key: 'k' } as const
  expect((await llmChat(msgs, { ai, model: 'gpt-x', temperature: 0, maxTokens: 10 })).text).toBe('Hola')
  const req = seen.at(-1)!
  expect(req.path).toBe('/v1/chat/completions')
  expect(req.headers.get('authorization')).toBe('Bearer k')
  expect(req.body).toEqual({ model: 'gpt-x', messages: msgs, stream: false })
  expect(await all(llmStream(msgs, { ai, model: 'gpt-x' }))).toBe('Hola')
})

test('the user hears why their AI refused, and that a model is needed', async () => {
  const ai = { provider: 'anthropic', url: `${base}/anthropic`, key: 'bad' } as const
  await expect(llmChat(msgs, { ai, model: 'm' })).rejects.toMatchObject({ statusMessage: 'Tu IA respondió 401: invalid x-api-key' })
  await expect(llmChat(msgs, { ai })).rejects.toMatchObject({ statusMessage: 'Elige un modelo en Ajustes' })
})

test('chatgpt plan: Responses API, streamed and never stored, system text as instructions', async () => {
  const ai = { provider: 'chatgpt', url: `${base}/chatgpt`, key: 'tok' } as const
  expect((await llmChat(msgs, { ai, model: 'gpt-x', temperature: 0, maxTokens: 10 })).text).toBe('Hola')
  const req = seen.at(-1)!
  expect(req.path).toBe('/chatgpt/responses')
  expect(req.headers.get('authorization')).toBe('Bearer tok')
  expect(req.body).toEqual({ model: 'gpt-x', instructions: 'S', input: [{ role: 'user', content: 'Q' }], store: false, stream: true })
  expect(await all(llmStream(msgs, { ai, model: 'gpt-x' }))).toBe('Hola')
  expect(await llmModels(ai)).toEqual(['gpt-b', 'gpt-a'])
  const ask = (q: string) => llmChat([{ role: 'user', content: q }], { ai, model: 'gpt-x' })
  await expect(ask('LIMIT')).rejects.toMatchObject({ statusMessage: expect.stringContaining('chatgpt.com/settings/usage') })
  await expect(ask('CUT')).rejects.toMatchObject({ statusMessage: 'La respuesta de ChatGPT se cortó' })
})

test('gateway: Claude gets no temperature (it refuses 0), even as the default model; others keep it', async () => {
  process.env.LITELLM_API_BASE_URL = `${base}/v1`
  process.env.LITELLM_DEFAULT_MODEL = 'anthropic/claude-sonnet-5-5'
  try {
    await llmChat(msgs, { temperature: 0 })
    expect(seen.at(-1)!.body).not.toHaveProperty('temperature')
    process.env.LITELLM_DEFAULT_MODEL = 'mimo-x'
    await llmChat(msgs, { temperature: 0 })
    expect(seen.at(-1)!.body.temperature).toBe(0)
  } finally {
    delete process.env.LITELLM_API_BASE_URL
    delete process.env.LITELLM_DEFAULT_MODEL
  }
})
