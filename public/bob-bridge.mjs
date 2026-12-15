#!/usr/bin/env node
// financeBites ⇄ IBM Bob. Run it where Bob Shell (`bob`) is installed: `node bob-bridge.mjs`.
// It answers the OpenAI chat API on http://127.0.0.1:4001 with the user's Bob account, driving `bob acp`
// (the Agent Client Protocol over stdio, which signs in with IBM SSO; `bob run` takes API keys only).
// The lite image reaches it at http://host.docker.internal:4001 (Ajustes → IBM Bob finds it).
// Each request is a new Bob session in an empty folder, in a mode without tools, deleted once answered so
// the payslips sent don't stay in Bob's history. Function tools in a request are ignored: Bob only answers.
// GET /status says how Bob is doing, with the log this prints, for Ajustes.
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

// How Bob is doing (starting → signing-in → ready, or error) and what happened, for the terminal and Ajustes.
let status = 'starting', problem = '', since = Date.now()
const history = []
const said = new Set()
const secs = t => Math.round((Date.now() - t) / 1000)
function log(text, error = false) {
  history.push({ at: new Date().toISOString(), text, error })
  if (history.length > 100) history.shift()
  ;(error ? console.error : console.log)(`${new Date().toLocaleTimeString('es-ES')}  ${text}`)
}
const once = (key, text, error) => said.has(key) || (said.add(key), log(text, error))
function ok() {
  if (status === 'ready') return
  status = 'ready'
  problem = ''
  log(`Bob listo. Arrancó en ${secs(since)} s.`)
}
function fail(e) {
  if (status === 'error' && problem === e.message) return // already said
  status = 'error'
  problem = e.message
  log(`Bob no responde: ${e.message}`, true)
}

// ACP client: newline-delimited JSON-RPC with one long-lived `bob acp`.
let bob, ready, signingIn, warming, seq = 0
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
  status = 'starting'
  // --trust: Bob Shell with folder trust on refuses an untrusted workspace. It only ever opens WORK, the
  // bridge's own empty folder in this user's private temp dir, with no tools.
  const child = bob = spawn(BOB_BIN, ['acp', '--trust', '--disable-mcp', '--disable-subagents'], { cwd: WORK, stdio: ['pipe', 'pipe', 'inherit'] })
  const gone = (why) => {
    if (bob !== child) return // error and exit both fire
    bob = undefined
    for (const p of pending.values()) p.reject(new Error(why))
    pending.clear()
    fail(new Error(why))
  }
  child.on('error', e => gone(e.code === 'ENOENT' ? `No encuentro «${BOB_BIN}»: instala Bob Shell (npm install -g @ibm/bob)` : e.message))
  child.on('exit', code => gone(`Bob Shell se cerró (código ${code})`))
  child.stdin.on('error', () => {}) // writes after it exited
  let buf = ''
  child.stdout.setEncoding('utf8').on('data', (chunk) => {
    buf += chunk
    for (let n; (n = buf.indexOf('\n')) >= 0;) {
      const line = buf.slice(0, n)
      buf = buf.slice(n + 1)
      try { receive(JSON.parse(line)) } catch { /* not a message */ }
    }
  })
  ready = rpc('initialize', { protocolVersion: 1, clientCapabilities: { fs: { readTextFile: false, writeTextFile: false }, terminal: false } })
    .then(r => (log('Bob Shell responde. Abriendo su primera sesión, lo que más tarda…'), r))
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
      log(`Bob no cargó el modo «${mode}»: uso su modo Ask.`)
      mode = 'ask'
      return newSession(signedIn)
    }
    if (signedIn || !/auth/i.test(e.message)) throw e
    status = 'signing-in'
    log('Bob necesita que inicies sesión: sigue los pasos en tu navegador.')
    await (signingIn ??= rpc('authenticate', { methodId: 'sso' }).finally(() => { signingIn = undefined }))
    status = 'starting'
    log('Sesión de IBM iniciada.')
    return newSession(true)
  }
}

/** Start Bob and open (and close) a session: signs in and checks the mode before the first payslip. */
function warmUp() {
  if (warming) return warming
  since = Date.now()
  const tick = setInterval(() => log(status === 'signing-in' ? `Esperando a que inicies sesión con IBM (${secs(since)} s)…` : `Bob sigue arrancando (${secs(since)} s)…`), 30_000)
  return warming = acp().then(() => newSession()).then(s => rpc('session/delete', { sessionId: s.sessionId }))
    .then(ok, fail)
    .finally(() => { clearInterval(tick); warming = undefined })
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
async function ask(parts, on, signal) {
  let sessionId
  try {
    await acp()
    ;({ sessionId } = await newSession())
  } catch (e) {
    fail(e)
    throw e
  }
  ok()
  listeners.set(sessionId, (u) => {
    if (u?.content?.type !== 'text') return
    if (u.sessionUpdate === 'agent_message_chunk') on.text(u.content.text)
    if (u.sessionUpdate === 'agent_thought_chunk') on.thought(u.content.text)
  })
  const cancel = () => write({ method: 'session/cancel', params: { sessionId } })
  signal.addEventListener('abort', cancel)
  try {
    await rpc('session/prompt', { sessionId, prompt: parts })
  } finally {
    signal.removeEventListener('abort', cancel)
    listeners.delete(sessionId)
    rpc('session/delete', { sessionId }).catch(() => {})
  }
}

let requests = 0
const server = createServer(async (req, res) => {
  const json = (code, body) => res.writeHead(code, { 'Content-Type': 'application/json' }).end(JSON.stringify(body))
  const from = (req.socket.remoteAddress || '').replace(/^::ffff:/, '')
  // For the financeBites server only. A browser always sends Origin on a POST: another site's page (or one
  // rebound to this address) must not spend the user's Bob.
  if (req.headers.origin) {
    once(`origin ${req.headers.origin}`, `Rechazo las peticiones de un navegador (${req.headers.origin}): el puente es solo para el servidor de financeBites.`, true)
    return json(403, { error: { message: 'Solo para el servidor de financeBites' } })
  }
  if (KEY && req.headers.authorization !== `Bearer ${KEY}`) {
    once(`key ${from}`, `Rechazo las peticiones de ${from}: no traen la KEY del puente (en Ajustes, «Clave del puente»).`, true)
    return json(401, { error: { message: 'Clave del puente incorrecta' } })
  }
  once(`from ${from}`, `financeBites se conectó desde ${from}.`)
  const path = req.url.split('?')[0].replace(/^\/v1(?=\/)/, '')
  if (req.method === 'GET' && path === '/status') return json(200, { status, error: problem, log: history })
  if (req.method === 'GET' && path === '/models') {
    // «Probar conexión»: also how Ajustes retries after an error.
    if (status === 'error') {
      log('Reintentando: financeBites probó la conexión.')
      warmUp()
      return json(503, { error: { message: problem } })
    }
    log('financeBites probó la conexión.')
    return json(200, { object: 'list', data: [{ id: 'bob', object: 'model', owned_by: 'ibm' }] })
  }
  if (req.method !== 'POST' || path !== '/chat/completions') return json(404, { error: { message: 'Not found' } })
  let body
  try {
    const chunks = []
    for await (const c of req) chunks.push(c)
    body = JSON.parse(Buffer.concat(chunks).toString())
  } catch {
    return json(400, { error: { message: 'JSON no válido' } })
  }

  const n = ++requests, start = Date.now(), parts = prompt(body.messages)
  log(`#${n} financeBites pregunta: ${parts[0].text.length} caracteres${parts.length > 1 ? ` y ${parts.length - 1} imágenes` : ''}.`)
  let out = 0, done = false
  const finish = (text, error) => { done = true; log(`#${n} ${text}`, error) }
  const stop = new AbortController()
  res.on('close', () => { // the caller left: stop Bob
    if (!done) finish('Cancelada: financeBites cerró la conexión.')
    stop.abort()
  })
  const id = `chatcmpl-${Date.now()}`
  if (!body.stream) {
    let content = ''
    try {
      await ask(parts, { text: (t) => { content += t }, thought: () => {} }, stop.signal)
    } catch (e) {
      if (!done) finish(`Error: ${e.message}`, true)
      return json(502, { error: { message: e.message } })
    }
    if (!done) finish(`Respondida en ${secs(start)} s (${content.length} caracteres).`)
    return json(200, { id, object: 'chat.completion', model: 'bob', choices: [{ index: 0, message: { role: 'assistant', content }, finish_reason: 'stop' }] })
  }
  const open = () => res.headersSent || res.writeHead(200, { 'Content-Type': 'text/event-stream', 'Cache-Control': 'no-cache' })
  const send = (delta) => {
    open()
    res.write(`data: ${JSON.stringify({ id, object: 'chat.completion.chunk', model: 'bob', choices: [{ index: 0, delta }] })}\n\n`)
  }
  try {
    await ask(parts, { text: (t) => { out += t.length; send({ content: t }) }, thought: t => send({ reasoning_content: t }) }, stop.signal)
  } catch (e) {
    if (!done) finish(`Error: ${e.message}`, true)
    if (!res.headersSent) return json(502, { error: { message: e.message } })
    return res.end(`data: ${JSON.stringify({ error: { message: e.message } })}\n\n`)
  }
  if (!done) finish(`Respondida en ${secs(start)} s (${out} caracteres).`)
  open()
  res.end('data: [DONE]\n\n')
})

server.listen(Number(PORT), HOST, () => {
  const { port } = server.address()
  log(`financeBites ⇄ Bob en http://${HOST}:${port}. Ctrl+C para parar.`)
  if (port !== 4001) log(`Ajustes → IBM Bob lo busca en el puerto 4001: en «Puente en otro puerto u ordenador», pon http://localhost:${port} (desde Docker, http://host.docker.internal:${port}).`)
  // Bob's first session in a process takes ~2 minutes (measured with Bob Shell 2.1.0); later ones start in seconds.
  log('Arrancando Bob: la primera vez puede tardar un par de minutos…')
  warmUp()
})
