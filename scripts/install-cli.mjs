// Make `startbites` (and `sb`) available everywhere: bun link, then a symlink in /usr/local/bin if bun's bin dir is not on PATH.
// Re-run after moving the repo. `--uninstall` removes them.
import { execFileSync } from 'node:child_process'
import { chmodSync, existsSync, lstatSync, symlinkSync, unlinkSync } from 'node:fs'
import { join, resolve } from 'node:path'

const cli = resolve(import.meta.dir, '../cli')
const entry = join(cli, 'startbites.mjs')
const names = ['startbites', 'sb']
const onPath = n => { try { return execFileSync('which', [n], { encoding: 'utf8' }).trim() } catch { return '' } }
const dirs = ['/usr/local/bin']

if (process.argv.includes('--uninstall')) {
  try { execFileSync('bun', ['unlink'], { cwd: cli, stdio: 'inherit' }) } catch {}
  for (const d of dirs) for (const n of names) { const f = join(d, n); try { if (lstatSync(f).isSymbolicLink()) unlinkSync(f) } catch {} }
  console.log('Removed startbites and sb.')
  process.exit(0)
}

chmodSync(entry, 0o755)
execFileSync('bun', ['link'], { cwd: cli, stdio: 'inherit' })

for (const n of names) {
  if (onPath(n)) continue
  const link = join(dirs[0], n)
  try { if (existsSync(link) || lstatSync(link)) unlinkSync(link) } catch {}
  try { symlinkSync(entry, link) } catch { console.log(`Could not write ${link}. Run: sudo ln -sf ${entry} ${link}`) }
}
for (const n of names) console.log(onPath(n) ? `✓ ${n} -> ${onPath(n)}` : `✗ ${n} is not on PATH yet: open a new terminal`)
