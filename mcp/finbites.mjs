#!/usr/bin/env node
// FinBites over MCP with an email and password instead of the browser: a stdio MCP server that relays every message
// to the FinBites server's own /mcp (server/utils/mcp.ts, where the tools are). Zero dependencies.
//   node mcp/finbites.mjs login    sign in once (you type email + password here); keeps the session token
//   node mcp/finbites.mjs logout   revoke it and forget it
//   node mcp/finbites.mjs          the stdio server (what Claude Code runs)
// Signing in with the browser needs none of this: `claude mcp add --transport http finbites <server>/mcp`.
// FINBITES_URL picks the server (default https://finance.eliasruiz.com); FINBITES_TOKEN overrides the stored token.
// The token is the Parse session token (r:…) the native app's login gives (apple/docs/SERVER_API.md).

import { execFileSync } from 'node:child_process'
import { existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs'
import { homedir } from 'node:os'
import { join } from 'node:path'
import { createInterface } from 'node:readline/promises'

const BASE = (process.env.FINBITES_URL || 'https://finance.eliasruiz.com').replace(/\/+$/, '')
const DIR = join(homedir(), '.config', 'financebites')
const STORE = join(DIR, 'mcp.json') // { [server url]: token }, only the user can read it

const readStore = () => existsSync(STORE) ? JSON.parse(readFileSync(STORE, 'utf8')) : {}
const token = () => process.env.FINBITES_TOKEN || readStore()[BASE]
function saveToken(value) {
  const store = readStore()
  if (value) store[BASE] = value
  else delete store[BASE]
  mkdirSync(DIR, { recursive: true, mode: 0o700 })
  writeFileSync(STORE, JSON.stringify(store, null, 2), { mode: 0o600 })
}

async function api(path, { method = 'GET', body, auth = token() } = {}) {
  const res = await fetch(BASE + path, {
    method,
    headers: { accept: 'application/json', ...(auth && { authorization: `Bearer ${auth}` }), ...(body && { 'content-type': 'application/json' }) },
    body: body && JSON.stringify(body)
  })
  const text = await res.text()
  if (res.ok) return text
  let message = text
  try { message = JSON.parse(text).statusMessage || text } catch {}
  throw new Error(`${res.status} ${message}`.slice(0, 500))
}

// ---- MCP over stdio, one JSON-RPC message per line, each relayed to the server's /mcp ----

async function relay(line) {
  let id = null
  try { id = JSON.parse(line).id ?? null } catch {}
  try {
    const res = await fetch(`${BASE}/mcp`, { method: 'POST', headers: { 'content-type': 'application/json', accept: 'application/json', ...(token() && { authorization: `Bearer ${token()}` }) }, body: line })
    if (res.status === 202) return
    const text = await res.text()
    if (res.status === 401) throw new Error(`Not signed in to ${BASE}, or the session ended: run \`node ${process.argv[1]} login\` in a terminal`)
    if (!res.ok) throw new Error(`${BASE}/mcp: ${res.status} ${text.slice(0, 300)}`)
    process.stdout.write(`${JSON.stringify(JSON.parse(text))}\n`)
  } catch (e) {
    if (id !== null) process.stdout.write(`${JSON.stringify({ jsonrpc: '2.0', id, error: { code: -32000, message: e.message } })}\n`)
  }
}

async function serve() {
  for await (const line of createInterface({ input: process.stdin })) if (line.trim()) relay(line)
}

// ---- login / logout, typed by the user in a terminal ----

async function login() {
  const rl = createInterface({ input: process.stdin, output: process.stdout, terminal: false })
  const email = (await rl.question(`Email for ${BASE}: `)).trim()
  const tty = process.stdin.isTTY
  if (tty) execFileSync('stty', ['-echo'], { stdio: 'inherit' })
  const password = await rl.question('Password: ').finally(() => {
    if (tty) execFileSync('stty', ['echo'], { stdio: 'inherit' })
    process.stdout.write('\n')
  })
  rl.close()
  const { user, token: value } = JSON.parse(await api('/api/native/v1/auth/login', { method: 'POST', body: { email, password }, auth: '' }))
  saveToken(value)
  console.log(`Signed in to ${BASE} as ${user.email}. The token is in ${STORE}.`)
}

async function logout() {
  if (token()) await api('/api/native/v1/auth/logout', { method: 'POST', body: {} }).catch(() => {})
  saveToken(null)
  console.log(`Signed out of ${BASE}.`)
}

const cmd = process.argv[2]
const run = cmd === 'login' ? login : cmd === 'logout' ? logout : cmd ? null : serve
if (!run) {
  console.error('Usage: finbites.mjs [login | logout]   (no argument: the MCP server on stdio)')
  process.exit(1)
}
run().catch((e) => {
  console.error(e.message)
  process.exit(1)
})
