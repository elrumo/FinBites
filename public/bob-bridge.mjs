#!/usr/bin/env node
// financeBites ⇄ IBM Bob. Run it where Bob Shell (`bob`) is installed: `node bob-bridge.mjs`.
// It answers the OpenAI chat API on http://127.0.0.1:4001 with the user's Bob account, driving `bob acp`
// (the Agent Client Protocol over stdio, which signs in with IBM SSO; `bob run` takes API keys only).
// The lite image reaches it at http://host.docker.internal:4001 (Ajustes → IBM Bob).
// Each request is a new Bob session in an empty folder, in a mode without tools, deleted once answered so
// the payslips sent don't stay in Bob's history. Function tools in a request are ignored: Bob only answers.
// Env: PORT (4001), HOST (127.0.0.1), KEY (a bearer key, required off loopback), BOB_BIN (bob).
import { spawn } from 'node:child_process'
import { mkdirSync, writeFileSync } from 'node:fs'
import { createServer } from 'node:http'
import { tmpdir } from 'node:os'
import { join } from 'node:path'

const { PORT = '4001', HOST = '127.0.0.1', KEY = '', BOB_BIN = 'bob' } = process.env
if (!KEY && !['127.0.0.1', 'localhost', '::1'].includes(HOST)) {
  console.error(`Con HOST=${HOST} cualquiera en tu red podría usar tu cuenta de Bob: pon también KEY=<una clave> y escríbela en Ajustes.`)
  process.exit(1)
}

const WORK = join(tmpdir(), 'financebites-bob')
mkdirSync(join(WORK, '.bob'), { recursive: true })
writeFileSync(join(WORK, '.bob', 'custom_modes.yaml'), `customModes:
  - slug: financebites
    name: financeBites
    roleDefinition: You answer requests from the financeBites app. Follow its instructions exactly and reply with the answer only.
    groups: []
`)
let mode = 'financebites' // Bob's own Ask mode if this one isn't loaded

// ACP client: newline-delimited JSON-RPC with one long-lived `bob acp`.
let bob, ready, signingIn, seq = 0
const pending = new Map() // our request id → { resolve, reject }
const listeners = new Map() // session id → its updates
const write = m => bob?.stdin.write(`${JSON.stringify({ jsonrpc: '2.0', ...m })}\n`)
const rpc = (method, params) => new Promise((resolve, reject) => {
  const id = ++seq
  pending.set(id, { resolve, reject })
  write({ id, method, params })
})

function acp() {
  if (bob) return ready
  bob = spawn(BOB_BIN, ['acp', '--disable-mcp', '--disable-subagents'], { cwd: WORK, stdio: ['pipe', 'pipe', 'inherit'] })
  const gone = (why) => {
    for (const p of pending.values()) p.reject(new Error(why))
    pending.clear()
    bob = undefined
  }
  bob.on('error', e => gone(e.code === 'ENOENT' ? `No encuentro «${BOB_BIN}»: instala Bob Shell (npm install -g @ibm/bob)` : e.message))
  bob.on('exit', code => gone(`Bob se cerró (${code})`))
  bob.stdin.on('error', () => {}) // writes after it exited
  let buf = ''
  bob.stdout.setEncoding('utf8').on('data', (chunk) => {
    buf += chunk
    for (let n; (n = buf.indexOf('\n')) >= 0;) {
      const line = buf.slice(0, n)
      buf = buf.slice(n + 1)
      try { receive(JSON.parse(line)) } catch { /* not a message */ }
    }
  })
  ready = rpc('initialize', { protocolVersion: 1, clientCapabilities: { fs: { readTextFile: false, writeTextFile: false }, terminal: false } })
  return ready
}

function receive(m) {
  if (m.method === 'session/update') return listeners.get(m.params?.sessionId)?.(m.params.update)
  // Bob asking us: refuse every tool call, and whatever else it asks.
  if (m.method) return m.id !== undefined && write(m.method === 'session/request_permission' ? { id: m.id, result: { outcome: { outcome: 'cancelled' } } } : { id: m.id, error: { code: -32601, message: 'Not supported' } })
  const p = pending.get(m.id)
  pending.delete(m.id)
  if (m.error) p?.reject(Object.assign(new Error(m.error.message), { code: m.error.code }))
  else p?.resolve(m.result)
}

async function newSession(signedIn = false) {
  try {
    return await rpc('session/new', { cwd: WORK, mcpServers: [], _meta: { 'bob/mode': mode } })
  } catch (e) {
    if (e.code === -32602 && mode !== 'ask') {
      console.log(`Bob no cargó el modo «${mode}»: uso su modo Ask.`)
      mode = 'ask'
      return newSession(signedIn)
    }
    if (signedIn || !/auth/i.test(e.message)) throw e
    console.log('Bob necesita que inicies sesión: sigue los pasos en tu navegador.')
    await (signingIn ??= rpc('authenticate', { methodId: 'sso' }).finally(() => { signingIn = undefined }))
    return newSession(true)
  }
}

/** OpenAI messages → one ACP prompt: the conversation as text, then any data: URL images. */
function prompt(messages) {
  const text = [], images = []
  for (const m of messages || []) {
    const parts = typeof m.content === 'string' ? [{ type: 'text', text: m.content }] : m.content || []
    const said = parts.filter(p => p.type === 'text').map(p => p.text).join('\n')
    if (said) text.push(m.role === 'system' ? said : `${m.role === 'assistant' ? 'Assistant' : 'User'}: ${said}`)
    for (const p of parts) {
      const url = p.image_url?.url || ''
      if (url.startsWith('data:')) images.push({ type: 'image', mimeType: url.slice(5, url.indexOf(';')), data: url.slice(url.indexOf(',') + 1) })
    }
  }
  return [{ type: 'text', text: text.join('\n\n') }, ...images]
}

/** Ask Bob in a session of its own: `on.text` and `on.thought` get the answer as it streams. */
async function ask(messages, on, signal) {
  await acp()
  const { sessionId } = await newSession()
  listeners.set(sessionId, (u) => {
    if (u?.content?.type !== 'text') return
    if (u.sessionUpdate === 'agent_message_chunk') on.text(u.content.text)
    if (u.sessionUpdate === 'agent_thought_chunk') on.thought(u.content.text)
  })
  const cancel = () => write({ method: 'session/cancel', params: { sessionId } })
  signal.addEventListener('abort', cancel)
  try {
    await rpc('session/prompt', { sessionId, prompt: prompt(messages) })
  } finally {
    signal.removeEventListener('abort', cancel)
    listeners.delete(sessionId)
    rpc('session/delete', { sessionId }).catch(() => {})
  }
}

const server = createServer(async (req, res) => {
  const json = (status, body) => res.writeHead(status, { 'Content-Type': 'application/json' }).end(JSON.stringify(body))
  // For the financeBites server only. A browser always sends Origin on a POST: another site's page (or one
  // rebound to this address) must not spend the user's Bob.
  if (req.headers.origin) return json(403, { error: { message: 'Solo para el servidor de financeBites' } })
  if (KEY && req.headers.authorization !== `Bearer ${KEY}`) return json(401, { error: { message: 'Clave incorrecta' } })
  const path = req.url.split('?')[0].replace(/^\/v1(?=\/)/, '')
  if (req.method === 'GET' && path === '/models') return json(200, { object: 'list', data: [{ id: 'bob', object: 'model', owned_by: 'ibm' }] })
  if (req.method !== 'POST' || path !== '/chat/completions') return json(404, { error: { message: 'Not found' } })
  let body
  try {
    const chunks = []
    for await (const c of req) chunks.push(c)
    body = JSON.parse(Buffer.concat(chunks).toString())
  } catch {
    return json(400, { error: { message: 'JSON no válido' } })
  }

  const stop = new AbortController()
  res.on('close', () => stop.abort()) // the caller left: stop Bob
  const id = `chatcmpl-${Date.now()}`
  if (!body.stream) {
    let content = ''
    try {
      await ask(body.messages, { text: (t) => { content += t }, thought: () => {} }, stop.signal)
    } catch (e) {
      return json(502, { error: { message: e.message } })
    }
    return json(200, { id, object: 'chat.completion', model: 'bob', choices: [{ index: 0, message: { role: 'assistant', content }, finish_reason: 'stop' }] })
  }
  const open = () => res.headersSent || res.writeHead(200, { 'Content-Type': 'text/event-stream', 'Cache-Control': 'no-cache' })
  const send = (delta) => {
    open()
    res.write(`data: ${JSON.stringify({ id, object: 'chat.completion.chunk', model: 'bob', choices: [{ index: 0, delta }] })}\n\n`)
  }
  try {
    await ask(body.messages, { text: t => send({ content: t }), thought: t => send({ reasoning_content: t }) }, stop.signal)
  } catch (e) {
    if (!res.headersSent) return json(502, { error: { message: e.message } })
    return res.end(`data: ${JSON.stringify({ error: { message: e.message } })}\n\n`)
  }
  open()
  res.end('data: [DONE]\n\n')
})

server.listen(Number(PORT), HOST, () => {
  const { port } = server.address()
  console.log(`financeBites ⇄ Bob en http://${HOST}:${port}. En Ajustes → IBM Bob, deja la URL vacía (Docker) o pon http://localhost:${port}. Ctrl+C para parar.`)
  // Sign in (and check the mode) now rather than on the first payslip. Bob's first session in a process takes
  // ~2 minutes (measured with Bob Shell 2.1.0); later ones start in seconds.
  console.log('Arrancando Bob: la primera vez puede tardar un par de minutos…')
  acp().then(() => newSession()).then(s => rpc('session/delete', { sessionId: s.sessionId }))
    .then(() => console.log('Bob listo.'), e => console.error(`Bob: ${e.message}`))
})
