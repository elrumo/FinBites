// Bunny DNS (bunny.net): point the app's domains at the Dokploy server by creating A records.
// Opt-in: only runs when a Bunny API key is given (--bunny-key, BUNNY_API_KEY). Idempotent.

import { lookup } from 'node:dns/promises'
import { isIP } from 'node:net'

const A = 0 // Bunny record type for A

export function bunnyClient(apiKey, base = process.env.BUNNY_API_URL || 'https://api.bunny.net') {
  async function call(path, { method = 'GET', body } = {}) {
    const res = await fetch(`${base}${path}`, { method, headers: { AccessKey: apiKey, 'content-type': 'application/json', accept: 'application/json' }, body: body ? JSON.stringify(body) : undefined, signal: AbortSignal.timeout(30_000) })
    const text = await res.text()
    if (!res.ok) throw new Error(`Bunny ${method} ${path} -> ${res.status} ${text.slice(0, 200)}`)
    return text ? JSON.parse(text) : null
  }
  return { get: p => call(p), put: (p, body) => call(p, { method: 'PUT', body }), post: (p, body) => call(p, { method: 'POST', body }) }
}

/** Where the machine-wide config remembers the IP for one Dokploy instance (and one of its remote servers). */
export const ipKey = (dokployUrl, serverId) => `SERVER_IP_${new URL(dokployUrl).hostname.toUpperCase().replace(/[^A-Z0-9]+/g, '_')}${serverId ? `_${serverId.replace(/[^A-Za-z0-9]+/g, '_')}` : ''}`

/**
 * The IP the domains should point at, and where it came from: --server-ip, the one saved for this Dokploy instance,
 * the remote server's address, what Dokploy reports for itself, and last of all what the Dokploy URL resolves to
 * (wrong when that name sits behind a proxy or CDN).
 */
export async function serverIp({ args, api, serverId, dokployUrl, known = {} }) {
  const flag = args.values['server-ip'] || args.set?.SERVER_IP
  if (flag) return { ip: flag, source: 'given' }
  const saved = known[ipKey(dokployUrl, serverId)]
  if (saved) return { ip: saved, source: 'saved' }
  if (serverId) { const s = await api.get('server.one', { serverId }); if (s?.ipAddress) return { ip: s.ipAddress, source: 'the Dokploy server' } }
  else { const ip = await api.get('settings.getIp').catch(() => ''); if (isIP(ip)) return { ip, source: 'reported by Dokploy' } }
  return { ip: (await lookup(new URL(dokployUrl).hostname, { family: 4 })).address, source: 'resolved from the Dokploy URL, which may be a proxy' }
}

/** Create an A record per host (in the existing Bunny zone that contains it, else a new zone). Returns what was done. */
export async function pointDomains({ bunny, hosts, ip, zoneName, log = console.log }) {
  const zones = (await bunny.get('/dnszone?perPage=1000')).Items || []
  const done = []
  for (const host of hosts) {
    let zone = zones.filter(z => host === z.Domain || host.endsWith(`.${z.Domain}`)).sort((a, b) => b.Domain.length - a.Domain.length)[0]
    if (!zone) {
      // ponytail: zone = last two labels unless --dns-zone says otherwise (wrong for co.uk-style suffixes)
      const Domain = zoneName || host.split('.').slice(-2).join('.')
      zone = await bunny.post('/dnszone', { Domain })
      zones.push(zone)
      log(`  created Bunny DNS zone ${Domain}: set your registrar's nameservers to kiki.bunny.net and coco.bunny.net`)
    }
    const name = host === zone.Domain ? '' : host.slice(0, -zone.Domain.length - 1)
    const records = (await bunny.get(`/dnszone/${zone.Id}`)).Records || []
    const same = records.find(r => r.Type === A && r.Name === name)
    if (same?.Value === ip) { done.push({ host, ip, state: 'exists' }); continue }
    if (same) await bunny.post(`/dnszone/${zone.Id}/records/${same.Id}`, { ...same, Value: ip })
    else await bunny.put(`/dnszone/${zone.Id}/records`, { Type: A, Name: name, Value: ip, Ttl: 300 })
    done.push({ host, ip, state: same ? 'updated' : 'created' })
  }
  return done
}
