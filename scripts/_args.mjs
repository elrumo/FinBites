// Tiny argument parser shared by the ops scripts: `name --flag --key value --key=value`.
export function args(argv) {
  const out = { _: [], flags: new Set(), values: {} }
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i]
    if (!a.startsWith('--')) { out._.push(a); continue }
    const [name, inline] = a.slice(2).split(/=(.*)/s)
    if (inline !== undefined) out.values[name] = inline
    else if (argv[i + 1] !== undefined && !argv[i + 1].startsWith('--') && VALUE.has(name)) out.values[name] = argv[++i]
    else out.flags.add(name)
  }
  return out
}
const VALUE = new Set(['endpoint', 'batch', 'from', 'token', 'role'])
