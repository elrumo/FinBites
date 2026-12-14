// Shared plumbing for the StartBites CLI: arguments, .env files, prompts, git.
// No dependencies on purpose: the CLI must run before `bun install` has.

import { randomBytes } from 'node:crypto'
import { execFileSync } from 'node:child_process'
import { existsSync, readFileSync, writeFileSync, mkdirSync, chmodSync } from 'node:fs'
import { homedir } from 'node:os'
import { createInterface } from 'node:readline/promises'
import { join, dirname } from 'node:path'

export const MANIFEST = 'startbites.json'
/** Settings that only exist when the app runs on several servers. Kept apart from .env so a laptop running `bun run dev` never inherits production peers. */
export const CLUSTER_ENV = '.env.cluster'

// ---- arguments ---------------------------------------------------------------

const BOOLEAN_FLAGS = new Set(['yes', 'y', 'help', 'h', 'json', 'no-install', 'no-git', 'dry-run', 'no-check', 'sync', 'app-only', 'lite'])

/** `{ _: positionals, flags: Set, values: {}, set: {KEY: value} }`. `--set KEY=VALUE` may repeat and pre-answers a prompt. */
export function parseArgs(argv) {
  const args = { _: [], flags: new Set(), values: {}, set: {} }
  for (let i = 0; i < argv.length; i++) {
    const arg = argv[i]
    if (!arg.startsWith('-') || arg === '-') { args._.push(arg); continue }
    const [name, inline] = arg.replace(/^--?/, '').split(/=(.*)/s)
    if (BOOLEAN_FLAGS.has(name)) { args.flags.add(name === 'y' ? 'yes' : name === 'h' ? 'help' : name); continue }
    const value = inline ?? argv[++i]
    if (value === undefined) throw new Error(`--${name} needs a value`)
    if (name === 'set') {
      const [key, ...rest] = value.split('=')
      if (!key || !rest.length) throw new Error('--set needs KEY=VALUE')
      args.set[key] = rest.join('=')
    } else args.values[name] = value
  }
  return args
}

// ---- .env files --------------------------------------------------------------

const LINE = /^\s*([A-Za-z_][A-Za-z0-9_]*)\s*=(.*)$/

function unquote(raw) {
  const v = raw.trim()
  if (v.length >= 2 && ((v[0] === '"' && v.at(-1) === '"') || (v[0] === "'" && v.at(-1) === "'"))) return v.slice(1, -1)
  return v.replace(/\s+#.*$/, '')
}

/** The values of an env file as an object (later duplicates win). Missing file = {}. */
export function readEnv(file) {
  if (!existsSync(file)) return {}
  const out = {}
  for (const line of readFileSync(file, 'utf8').split('\n')) {
    const m = LINE.exec(line)
    if (m) out[m[1]] = unquote(m[2])
  }
  return out
}

const needsQuotes = v => /[\s#"'$]/.test(v) || v === ''
const format = (k, v) => `${k}=${needsQuotes(v) && v !== '' ? `"${v.replace(/\\/g, '\\\\').replace(/"/g, '\\"')}"` : v}`

/** Update keys in place (comments and order kept); keys not present are appended. Empty string blanks a key. */
export function updateEnvText(text, updates) {
  const pending = new Map(Object.entries(updates).filter(([, v]) => v !== undefined))
  const lines = text.split('\n').map((line) => {
    const m = LINE.exec(line)
    if (!m || !pending.has(m[1])) return line
    const v = String(pending.get(m[1]))
    pending.delete(m[1])
    return format(m[1], v)
  })
  while (lines.length && lines.at(-1) === '') lines.pop()
  for (const [k, v] of pending) lines.push(format(k, String(v)))
  return lines.join('\n') + '\n'
}

/** .env plus .env.cluster: everything a deployment would see. */
export const readAllEnv = root => ({ ...readEnv(join(root, '.env')), ...readEnv(join(root, CLUSTER_ENV)) })

export function writeEnv(file, updates) {
  writeFileSync(file, updateEnvText(existsSync(file) ? readFileSync(file, 'utf8') : '', updates), { mode: 0o600 })
}

/** Machine-wide settings (Dokploy URL/key, Bunny key) so a new project does not ask for them again. Never inside a project. */
export const GLOBAL_ENV = process.env.STARTBITES_CONFIG || join(homedir(), '.startbites', 'config.env')
export const readGlobalEnv = () => readEnv(GLOBAL_ENV)
export function saveGlobalEnv(updates) {
  mkdirSync(dirname(GLOBAL_ENV), { recursive: true })
  writeEnv(GLOBAL_ENV, updates)
  chmodSync(GLOBAL_ENV, 0o600)
}

export const secret = (bytes = 24) => randomBytes(bytes).toString('base64url')

export const slugify = s => String(s).toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-+|-+$/g, '') || 'app'

/** The names that must differ per project on one machine (containers, Parse app id, MongoDB), with the template defaults they replace. */
const TEMPLATE_NAMES = { PROJECT_NAME: 'start-bites', PARSE_ID: 'startbites', PARSE_DB_NAME: 'app' }
export function projectNames(appName, env, keys = Object.keys(TEMPLATE_NAMES)) {
  const slug = slugify(appName)
  const own = { PROJECT_NAME: slug, PARSE_ID: slug, PARSE_DB_NAME: slug.replace(/-/g, '_') }
  return Object.fromEntries(keys.filter(k => !env[k] || env[k] === TEMPLATE_NAMES[k]).map(k => [k, own[k]]))
}

// ---- manifest ----------------------------------------------------------------

export function readManifest(root) {
  const file = join(root, MANIFEST)
  return existsSync(file) ? JSON.parse(readFileSync(file, 'utf8')) : {}
}

export function writeManifest(root, patch) {
  const next = { ...readManifest(root), ...patch }
  writeFileSync(join(root, MANIFEST), JSON.stringify(next, null, 2) + '\n')
  return next
}

/** A StartBites project: the manifest, plus the compose file (full stack) or a trimmed `mode` (app, lite). */
export const isProject = root => existsSync(join(root, MANIFEST)) && (existsSync(join(root, 'docker-compose.yml')) || ['app', 'lite'].includes(readManifest(root).mode))

// ---- prompts -----------------------------------------------------------------

let rl
const readline = () => (rl ||= createInterface({ input: process.stdin, output: process.stdout }))
export const closePrompts = () => rl?.close()

// ---- remembered answers ------------------------------------------------------

const PROGRESS = process.env.STARTBITES_PROGRESS || join(homedir(), '.startbites', 'progress.json')
const readProgress = () => { try { return JSON.parse(readFileSync(PROGRESS, 'utf8')) } catch { return {} } }

/**
 * Answers given to a command that did not finish (error, Ctrl-C) are kept per command + folder and offered
 * as the defaults next time; a successful run clears them. Keys and passwords are stored too (the file is 0600, like .env) but shown only as "saved".
 */
export function makeSession(id) {
  const saved = readProgress()[id] || {}
  const write = (fn) => {
    const all = readProgress()
    fn(all)
    mkdirSync(dirname(PROGRESS), { recursive: true })
    writeFileSync(PROGRESS, JSON.stringify(all, null, 2) + '\n', { mode: 0o600 })
    chmodSync(PROGRESS, 0o600)
  }
  return {
    saved,
    resumed: Object.keys(saved).length > 0,
    remember: (question, answer) => write((all) => { (all[id] ||= {})[question] = answer }),
    clear: () => write((all) => { delete all[id] })
  }
}

/** Prompts are skipped (defaults used) with --yes or when there is no terminal. */
export function makePrompter(args, session) {
  const quiet = args.flags.has('yes') || !process.stdin.isTTY
  const secretive = (question, opts) => opts?.secret || /key|secret|password|token/i.test(`${question} ${opts?.key || ''}`)
  const earlier = question => (quiet ? undefined : session?.saved[question])
  const keep = (question, answer) => { if (!quiet) session?.remember(question, answer); return answer }
  const shown = (question, opts, d) => (d && secretive(question, opts) ? 'saved, Enter to keep' : d)
  return {
    quiet,
    resumed: Boolean(session?.resumed),
    async ask(question, def = '', opts = {}) {
      const { key } = opts
      if (key && args.set[key] !== undefined) return args.set[key]
      if (quiet) return def
      const d = earlier(question) ?? def
      const shownDef = shown(question, opts, d)
      const answer = (await readline().question(`${question}${shownDef ? ` (${shownDef})` : ''}: `)).trim()
      return keep(question, answer || d)
    },
    async confirm(question, def = false, opts = {}) {
      const { key } = opts
      if (key && args.set[key] !== undefined) return /^(1|true|y|yes)$/i.test(args.set[key])
      if (quiet) return def
      const d = earlier(question) ?? def
      const answer = (await readline().question(`${question} [${d ? 'Y/n' : 'y/N'}] `)).trim().toLowerCase()
      return keep(question, answer ? answer.startsWith('y') : d)
    },
    async choose(question, options, def = options[0].value, opts = {}) {
      const { key } = opts
      if (key && args.set[key] !== undefined) return args.set[key]
      if (quiet) return def
      const before = earlier(question)
      const d = options.some(o => o.value === before) ? before : def
      console.log(question)
      options.forEach((o, i) => console.log(`  ${i + 1}. ${o.label}`))
      const answer = (await readline().question(`Choose [${options.findIndex(o => o.value === d) + 1}]: `)).trim()
      return keep(question, options[Number(answer) - 1]?.value ?? d)
    }
  }
}

// ---- git ---------------------------------------------------------------------

export function git(args, { cwd, allowFail = false } = {}) {
  try {
    return execFileSync('git', args, { cwd, encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] }).trim()
  } catch (error) {
    if (allowFail) return ''
    throw new Error(`git ${args.join(' ')} failed: ${(error.stderr || error.message).toString().trim()}`)
  }
}

/** `{ owner, repo }` from an https or ssh GitHub remote URL, else null. */
export function parseGithubRemote(url) {
  const m = /github\.com[:/]([^/\s]+)\/([^/\s]+?)(?:\.git)?\/?$/.exec(url || '')
  return m ? { owner: m[1], repo: m[2] } : null
}

// ---- output ------------------------------------------------------------------

const paint = code => s => process.stdout.isTTY ? `\x1b[${code}m${s}\x1b[0m` : String(s)
export const bold = paint(1)
export const dim = paint(2)
export const green = paint(32)
export const yellow = paint(33)
export const red = paint(31)

export function fail(message) {
  console.error(`${red('✗')} ${message}`)
  process.exit(1)
}

export const normalizeUrl = (u) => {
  const s = String(u || '').trim().replace(/\/+$/, '')
  return s && !/^https?:\/\//i.test(s) ? `https://${s}` : s
}
