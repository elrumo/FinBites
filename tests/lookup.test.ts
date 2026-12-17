import { afterAll, expect, test } from 'bun:test'
import { llmChat } from '../server/utils/litellm'
import { redactIds } from '../server/utils/payslips'

// The web lookup after the AI's first pass (server/utils/profiles.ts lookupWithWeb), against a fake gateway and a fake
// Parse: what it asks (no IBAN, no user's name, the gateway's web search), what it files and which payees it remembers.
const asked: any[] = []
const server = Bun.serve({
  port: 0,
  async fetch(req) {
    const body = await req.json() as any
    asked.push(body)
    const { payee } = JSON.parse(body.messages.at(-1).content)
    if (payee === 'RARO SL') return new Response('boom', { status: 500 })
    const answer = payee.startsWith('CONTABO')
      ? 'Lo he buscado.\n```json\n{"name":"Contabo","kind":"business","domain":"contabo.com","about":"Hosting en la nube, de Alemania","category":"suscripciones"}\n```'
      : payee === 'JUAN PEREZ' ? '{"kind":"person"}' : '{}'
    return Response.json({ model: body.model, choices: [{ message: { content: answer } }] })
  }
})
afterAll(() => server.stop())

const txn = (id: string, counterparty: string, amount: number, extra: object = {}) =>
  ({ id, counterparty, description: counterparty, amount, currency: 'EUR', bookingDate: '2026-12-01', account: 'a1', category: '', ...extra })
const txns = [
  txn('t1', 'CONTABO* PAYMENT MUNCHEN', -1000, { description: 'CONTABO* PAYMENT MUNCHEN ES9121000418450200051332 ELIAS RUIZ' }),
  txn('t2', 'CONTABO* PAYMENT MUNCHEN', -1000),
  txn('t3', 'JUAN PEREZ', -500),
  txn('t4', 'MISTERIO', -300),
  txn('t5', 'RARO SL', -200),
  txn('t6', 'MERCADONA', -900, { category: 'supermercado', categorySource: 'rule' }), // filed
  txn('t7', 'YA BUSCADO', -800), // looked up before
  txn('t8', 'A MANO', -700, { categorySource: 'user' }), // the user's say
  txn('t9', 'PERSONA CONOCIDA', -600) // its profile says it's a person
]
const writes: any[] = []
const userPuts: any[] = []
Object.assign(globalThis, {
  redactIds, llmChat,
  allTxns: async () => txns,
  ownedAll: async (cls: string) => cls === 'PayeeProfile' ? [{ objectId: 'p1', key: 'persona conocida', name: 'Persona', kind: 'person', source: 'ai' }] : [],
  parseRequest: async (_path: string, o: any) => {
    if (o?.method === 'PUT') userPuts.push(o.body)
    return { objectId: 'u1', name: 'Elías Ruiz', categories: [{ id: 'hosting', label: 'Hosting', icon: 'i-lucide-server' }], webLooked: ['ya buscado'] }
  },
  parseBatch: async (rs: any[]) => { writes.push(...rs); return [] }
})
const { lookupWithWeb } = await import('../server/utils/profiles')

test('web lookup: files what it finds, makes its profile, remembers who it looked up', async () => {
  process.env.LITELLM_API_BASE_URL = `http://localhost:${server.port}/v1`
  process.env.LITELLM_SEARCH_MODEL = ''
  expect(await lookupWithWeb('u1')).toEqual([]) // no search model: nothing asked
  expect(asked).toHaveLength(0)

  process.env.LITELLM_SEARCH_MODEL = 'search-model' // not in LITELLM_ALLOWED_MODELS: the server's own, it still goes
  const found = await lookupWithWeb('u1')
  expect(found).toHaveLength(1)
  expect(found[0]).toMatchObject({ key: 'contabo munchen', about: 'Hosting en la nube, de Alemania', category: 'suscripciones', count: 2, profile: { key: 'contabo munchen', name: 'Contabo', kind: 'business', domain: 'contabo.com', source: 'ai' } })

  // One question per payee (at once), with the gateway's web search; never the filed, the looked-up, the user's or a known person.
  expect(asked.map(b => JSON.parse(b.messages.at(-1).content).payee).sort()).toEqual(['CONTABO* PAYMENT MUNCHEN', 'JUAN PEREZ', 'MISTERIO', 'RARO SL'])
  for (const b of asked) expect(b).toMatchObject({ model: 'search-model', web_search_options: { search_context_size: 'low' } })
  expect(asked[0].messages[0].content).toContain('hosting (Hosting)')
  const sent = JSON.stringify(asked.map(b => b.messages.at(-1)))
  expect(sent).not.toMatch(/ES91|0418450200051332|ELIAS|RUIZ|-1000|1000/)

  expect(writes).toEqual([
    { method: 'PUT', path: '/classes/Transaction/t1', body: { category: 'suscripciones', categorySource: 'ai' } },
    { method: 'PUT', path: '/classes/Transaction/t2', body: { category: 'suscripciones', categorySource: 'ai' } },
    { method: 'POST', path: '/classes/PayeeProfile', body: { key: 'contabo munchen', name: 'Contabo', kind: 'business', source: 'ai', domain: 'contabo.com', owner: { __type: 'Pointer', className: '_User', objectId: 'u1' }, ACL: { u1: { read: true, write: true } } } }
  ])
  // The payee whose question failed is asked again next time; the others aren't.
  expect(userPuts).toEqual([{ webLooked: ['ya buscado', 'contabo munchen', 'juan perez', 'misterio'] }])
})
