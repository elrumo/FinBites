// Which peers of each component answer, from this server's point of view.
//   bun scripts/cluster-status.mjs
import { clusterStatus } from '../server/utils/cluster.ts'

const status = await clusterStatus()
console.log(`this server: app ${status.role || 'single (no REPLICA_ROLE)'}`)
console.log('roles:', Object.entries(status.roles).map(([k, v]) => `${k}=${v || '-'}`).join('  '))
let down = 0
for (const [name, list] of Object.entries(status.components)) {
  console.log(`\n${name}`)
  list.forEach((e, i) => {
    if (!e.up) down++
    console.log(`  ${i + 1}. ${e.up ? '●' : '○'} ${e.endpoint}  ${e.up ? `${e.ms}ms` : e.error}`)
  })
}
process.exit(down ? 1 : 0)
