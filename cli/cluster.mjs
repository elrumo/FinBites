// The `cluster` feature: run the same project on two or three servers.
// Writes .env.cluster (shared secrets and the ordered peer lists); the per-server
// parts (role, bind address, profiles) are added at deploy time. See docs/CLUSTER.md.

import { randomBytes } from 'node:crypto'
import { CLUSTER_ENV, readEnv, secret, writeEnv, writeManifest, readManifest, slugify } from './lib.mjs'
import { join } from 'node:path'

export const ROLES = ['primary', 'secondary', 'tertiary']
export const COMPONENTS = ['app', 'parse', 'mongo', 'redis', 'meili', 'rustfs', 'dashboard']

/** `mongo=primary,parse=secondary` -> { MONGO_ROLE: 'primary', PARSE_ROLE: 'secondary' } */
export function parseComponentRoles(text) {
  const out = {}
  for (const pair of String(text || '').split(',').map(s => s.trim()).filter(Boolean)) {
    const [component, role] = pair.split('=')
    if (!COMPONENTS.includes(component) || !ROLES.includes(role)) throw new Error(`--roles: "${pair}" is not component=role (components: ${COMPONENTS.join(', ')}; roles: ${ROLES.join(', ')})`)
    out[`${component.toUpperCase()}_ROLE`] = role
  }
  return out
}

/** The ordered env lists for the servers given as { primary: '10.0.0.1', … }. */
export function buildClusterEnv({ servers, features, existing = {}, dbName = 'app' }) {
  const roles = ROLES.filter(r => servers[r])
  const list = (port, mk = h => h) => roles.map(r => mk(`${servers[r]}:${port}`)).join(',')
  const redisPassword = existing.REDIS_PASSWORD || secret(18)
  const mongoPassword = existing.MONGO_ROOT_PASSWORD || secret(18).replace(/[^a-zA-Z0-9]/g, 'x')
  const env = {
    MONGO_REPLICA_SET: 'rs0',
    MONGO_ROOT_USER: 'root',
    MONGO_ROOT_PASSWORD: mongoPassword,
    // Mongo wants a base64 keyfile (standard alphabet).
    MONGO_KEYFILE: existing.MONGO_KEYFILE || randomBytes(48).toString('base64'),
    MONGO_PEERS: list(27017),
    MONGO_URI: `mongodb://root:${mongoPassword}@${list(27017)}/${dbName}?replicaSet=rs0&authSource=admin`,
    REDIS_PASSWORD: redisPassword,
    REDIS_PEERS: list(6379, h => `redis://:${redisPassword}@${h}`),
    PARSE_PEERS: list(1337, h => `http://${h}/parse`),
    MEILI_PEERS: features.meilisearch ? list(7700, h => `http://${h}`) : '',
    S3_PEERS: features.rustfs ? list(9000, h => `http://${h}`) : '',
    // Parse reaches RustFS through the gateway, which fails over between servers.
    S3_ENDPOINT_URL: features.rustfs ? 'http://sb-gateway:9100' : '',
    S3_SYNC_INTERVAL: existing.S3_SYNC_INTERVAL || '300'
  }
  return env
}

export const clusterFeature = {
  id: 'cluster', label: 'Several servers (redundancy)',
  detect(_env, root) {
    const cluster = readEnv(join(root, CLUSTER_ENV))
    if (!cluster.MONGO_PEERS) return { state: 'off', note: 'one server' }
    const n = cluster.MONGO_PEERS.split(',').length
    const deployed = Object.keys(readManifest(root).deployments || {}).filter(k => k !== 'main')
    return { state: 'on', note: `${n} servers; deployed: ${deployed.join(', ') || 'none yet'}` }
  },
  async enable({ p, root, env, features }) {
    const count = Number(await p.choose('How many servers?', [{ value: '2', label: '2 (primary + secondary; MongoDB needs a majority, so losing one makes it read-only)' }, { value: '3', label: '3 (primary + secondary + tertiary; survives losing any one)' }], '3', { key: 'CLUSTER_SERVERS' }))
    console.log('Each server needs an address the others can reach it on: a private/VPN/VPC IP or hostname (Tailscale and WireGuard work well). Never a public one: MongoDB, Redis and Parse are published there.')
    const servers = {}
    for (const role of ROLES.slice(0, count)) servers[role] = await p.ask(`Private address of the ${role} server`, '', { key: `${role.toUpperCase()}_ADDRESS` })
    if (Object.values(servers).some(v => !v)) throw new Error('Every server needs an address')

    const existing = readEnv(join(root, CLUSTER_ENV))
    const clusterEnv = buildClusterEnv({ servers, features, existing, dbName: env.PARSE_DB_NAME || slugify(env.APP_NAME || 'app') })
    writeEnv(join(root, CLUSTER_ENV), clusterEnv)
    writeManifest(root, { cluster: { servers: Object.fromEntries(Object.entries(servers).map(([r, address]) => [r, { address }])) } })
    console.log(`Wrote ${CLUSTER_ENV} (secrets and peer lists). Deploy each server with: startbites deploy --role ${Object.keys(servers).join(' | ')}`)
    return {}
  },
  disable() { return {} },
  /** Removing the cluster deletes its settings; existing deployments keep running until redeployed. */
  async onDisable(root) {
    const { unlinkSync, existsSync } = await import('node:fs')
    if (existsSync(join(root, CLUSTER_ENV))) unlinkSync(join(root, CLUSTER_ENV))
    writeManifest(root, { cluster: undefined })
  }
}
