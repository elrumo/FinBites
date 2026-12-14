// mongosh script: make the replica set match MONGO_PEERS (ordered primary, secondary, tertiary).
const env = process.env
const peers = env.MONGO_PEERS.split(',').map(s => s.trim()).filter(Boolean)
const priorities = [3, 2, 1]
const mine = peers[0] // only the primary-role server runs this, and it is first in the list

let status = null
try { status = rs.status() } catch (e) { if (e.codeName !== 'NotYetInitialized') throw e }

if (!status || !status.ok) {
  printjson(rs.initiate({ _id: env.MONGO_REPLICA_SET, members: [{ _id: 0, host: mine, priority: priorities[0] }] }))
  print('[startbites] replica set initiated with ' + mine)
} else {
  const conf = rs.conf()
  const have = new Set(conf.members.map(m => m.host))
  peers.forEach((host, i) => {
    if (have.has(host)) return
    try { printjson(rs.add({ host, priority: priorities[i] })); print('[startbites] added ' + host) } catch (e) { print('[startbites] cannot add ' + host + ' yet: ' + e.message) }
  })
  const fresh = rs.conf()
  let changed = false
  fresh.members.forEach((m) => {
    const i = peers.indexOf(m.host)
    if (i >= 0 && m.priority !== priorities[i]) { m.priority = priorities[i]; changed = true }
  })
  if (changed) { rs.reconfig(fresh); print('[startbites] priorities updated') }
}
