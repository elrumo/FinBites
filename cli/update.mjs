// `startbites update`: bring a project's dependencies to the latest versions without breaking it.
// Minor/patch bumps go in together; each major bump goes in alone and is kept only if the check still passes.

import { readFileSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'
import { execSync } from 'node:child_process'

const SECTIONS = ['dependencies', 'devDependencies', 'optionalDependencies']
const RANGE = /^([\^~]?)(\d+)\.(\d+)\.(\d+)$/ // plain semver only: skips workspace:, git, file:, tags, ">=" ranges

const newer = (a, b) => { for (let i = 0; i < 3; i++) if (a[i] !== b[i]) return a[i] > b[i]; return false }

/** What would change: [{ name, section, from, to, major }], given { name: latestVersion }. */
export function planUpdates(pkg, latest) {
  const out = []
  for (const section of SECTIONS) for (const [name, spec] of Object.entries(pkg[section] || {})) {
    const cur = RANGE.exec(spec), next = RANGE.exec(latest[name] || '')
    if (!cur || !next || !newer(next.slice(2).map(Number), cur.slice(2).map(Number))) continue
    out.push({ name, section, from: spec, to: cur[1] + latest[name], major: cur[2] !== next[2] })
  }
  return out
}

export async function fetchLatest(names, get = name => fetch(`https://registry.npmjs.org/${name.replace('/', '%2F')}/latest`).then(r => r.ok ? r.json() : null)) {
  const found = await Promise.all(names.map(async n => [n, (await get(n).catch(() => null))?.version]))
  return Object.fromEntries(found.filter(([, v]) => v))
}

/** Updates the project at `root`. `run(cmd)` throws on failure; `check` is the verification command ('' = none). */
export async function updateProject(root, { check = '', dryRun = false, log = console.log, run = cmd => execSync(cmd, { cwd: root, stdio: 'inherit' }), latest } = {}) {
  const file = join(root, 'package.json')
  const read = () => JSON.parse(readFileSync(file, 'utf8'))
  const write = pkg => writeFileSync(file, JSON.stringify(pkg, null, 2) + '\n')
  const apply = (changes) => { const pkg = read(); for (const c of changes) pkg[c.section][c.name] = c.to; write(pkg) }

  const pkg = read()
  const names = SECTIONS.flatMap(s => Object.keys(pkg[s] || {}))
  const plan = planUpdates(pkg, latest || await fetchLatest(names))
  const safe = plan.filter(c => !c.major), majors = plan.filter(c => c.major)
  for (const c of plan) log(`  ${c.name}  ${c.from} -> ${c.to}${c.major ? '  (major)' : ''}`)
  if (!plan.length) { log('Everything is up to date.'); return { updated: [], held: [] } }
  if (dryRun) return { updated: [], held: [], plan }

  const original = readFileSync(file, 'utf8')
  const attempt = (changes) => {
    const before = readFileSync(file, 'utf8')
    apply(changes)
    try { run('bun install'); if (check) run(check); return true } catch {
      writeFileSync(file, before)
      try { run('bun install') } catch {}
      return false
    }
  }

  const updated = [], held = []
  if (safe.length) {
    if (attempt(safe)) updated.push(...safe)
    else { log('Minor/patch bumps failed the check together; trying them one at a time.'); for (const c of safe) (attempt([c]) ? updated : held).push(c) }
  }
  for (const c of majors) { log(`Trying ${c.name} ${c.to}…`); (attempt([c]) ? updated : held).push(c) }
  if (!updated.length) writeFileSync(file, original)
  log(`\nUpdated ${updated.length}, held back ${held.length}${held.length ? ': ' + held.map(c => `${c.name}@${c.to}`).join(', ') : ''}`)
  return { updated, held }
}
