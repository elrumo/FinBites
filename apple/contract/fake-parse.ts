// A tiny in-memory stand-in for Parse Server's REST API: only what the native endpoints (/api/native/*) use, for
// running the server against it while building the app (no MongoDB, no Docker) and for apple/contract/smoke.ts.
// Not Parse: no ACLs, no schema, no persistence; everything is gone when it stops. Never deploy it.
//   bun apple/contract/fake-parse.ts                       (FAKE_PORT=4999 by default)
//   PARSE_URL=http://localhost:4999/parse PARSE_ID=app PARSE_MASTER_KEY=mk bun run dev
const port = Number(process.env.FAKE_PORT || 4999)
type Obj = Record<string, any>
const db: Record<string, Map<string, Obj>> = {}
const files = new Map<string, Uint8Array>()
const cls = (c: string) => (db[c] ??= new Map())
let n = 0
const id = () => `o${(++n).toString().padStart(8, '0')}`
let tick = 0
const now = () => new Date(tick = Math.max(Date.now(), tick + 1)).toISOString()
const err = (code: number, error: string, status = 400) => Response.json({ code, error }, { status })

function matches(o: Obj, where: Obj): boolean {
  return Object.entries(where).every(([k, v]) => {
    const val = k === 'owner' || k === 'user' ? o[k]?.objectId : o[k]
    if (v && typeof v === 'object' && v.__type === 'Pointer') return val === v.objectId
    if (v && typeof v === 'object' && '$gt' in v) return String(val) > (v.$gt.iso ?? v.$gt)
    if (v && typeof v === 'object' && '$ne' in v) return val !== v.$ne
    return val === v
  })
}
const pick = (o: Obj, keys?: string | null) => keys ? Object.fromEntries(Object.entries(o).filter(([k]) => ['objectId', 'createdAt', 'updatedAt', ...keys.split(',')].includes(k))) : o

function sessionUser(token: string | null) {
  const s = [...cls('_Session').values()].find(s => s.sessionToken === token)
  return s && cls('_User').get(s.user.objectId)
}
function newSession(userId: string) {
  const token = `r:${crypto.randomUUID().replace(/-/g, '')}`
  const sid = id()
  cls('_Session').set(sid, { objectId: sid, sessionToken: token, user: { __type: 'Pointer', className: '_User', objectId: userId }, createdAt: now() })
  return token
}

Bun.serve({
  port,
  async fetch(req) {
    const url = new URL(req.url)
    const path = url.pathname.replace(/^\/parse/, '')
    const master = req.headers.get('x-parse-master-key') === 'mk'
    const token = req.headers.get('x-parse-session-token')
    const body = req.method === 'GET' || req.method === 'DELETE' ? undefined : req.headers.get('content-type')?.includes('json') ? await req.json() : new Uint8Array(await req.arrayBuffer())
    const [, a, b, c] = path.split('/')

    if (path === '/config') return Response.json({ params: {} })
    if (path === '/login') {
      const u = [...cls('_User').values()].find(u => u.username === (body as Obj).username && u.password === (body as Obj).password)
      if (!u) return err(101, 'Invalid username/password.', 404)
      const { password, ...pub } = u
      return Response.json({ ...pub, sessionToken: newSession(u.objectId) })
    }
    if (path === '/logout') {
      for (const [k, s] of cls('_Session')) if (s.sessionToken === token) cls('_Session').delete(k)
      return Response.json({})
    }
    if (a === 'files') {
      if (req.method === 'POST') { const name = `f_${b}`; files.set(name, body as Uint8Array); return Response.json({ name, url: `/files/app/${name}` }) }
      if (req.method === 'DELETE') { if (!master) return err(119, 'master'); files.delete(decodeURIComponent(b!)); return Response.json({}) }
      const f = files.get(decodeURIComponent(c!))
      return f ? new Response(f, { headers: { 'content-type': 'application/pdf' } }) : new Response('nf', { status: 404 })
    }
    const className = a === 'users' ? '_User' : a === 'sessions' ? '_Session' : a === 'classes' ? b! : ''
    const objectId = a === 'classes' ? c : b
    if (!className) return err(0, 'unknown path ' + path, 404)
    if (a === 'users' && objectId === 'me') {
      const u = sessionUser(token)
      if (!u) return err(209, 'Invalid session token', 400)
      const { password, ...pub } = u
      return Response.json(pub)
    }
    const store = cls(className)
    if (!objectId && req.method === 'GET') {
      if (!master) return err(119, 'master only')
      const where = JSON.parse(url.searchParams.get('where') || '{}')
      let results = [...store.values()].filter(o => matches(o, where))
      const order = url.searchParams.get('order') || ''
      if (order === '-updatedAt') results.sort((x, y) => y.updatedAt.localeCompare(x.updatedAt))
      if (order === 'updatedAt') results.sort((x, y) => x.updatedAt.localeCompare(y.updatedAt))
      const limit = Number(url.searchParams.get('limit') ?? 100)
      return Response.json({ results: results.slice(0, limit).map(o => pick(o, url.searchParams.get('keys'))), ...(url.searchParams.get('count') && { count: results.length }) })
    }
    if (!objectId && req.method === 'POST') {
      const oid = id()
      const t = now()
      const o = { ...(body as Obj), objectId: oid, createdAt: t, updatedAt: t }
      if (className === '_User') {
        if ([...store.values()].some(u => u.username === o.username)) return err(202, 'taken')
        store.set(oid, o)
        return Response.json({ objectId: oid, createdAt: t, sessionToken: newSession(oid) }, { status: 201 })
      }
      store.set(oid, o)
      return Response.json({ objectId: oid, createdAt: t }, { status: 201 })
    }
    const o = store.get(objectId!)
    if (!o) return err(101, 'Object not found.', 404)
    if (req.method === 'GET') return Response.json(o)
    if (req.method === 'PUT') {
      const t = now()
      for (const [k, v] of Object.entries(body as Obj)) {
        if (v && typeof v === 'object' && (v as Obj).__op === 'Delete') delete o[k]
        else o[k] = v
      }
      o.updatedAt = t
      if (className === '_User' && (body as Obj).password) {
        // Parse ends the other sessions when the password changes.
        for (const [k, s] of cls('_Session')) if (s.user.objectId === o.objectId && s.sessionToken !== token) cls('_Session').delete(k)
      }
      return Response.json({ updatedAt: t })
    }
    if (req.method === 'DELETE') { store.delete(objectId!); return Response.json({}) }
    return err(0, 'unsupported', 400)
  }
})
console.log(`fake parse on ${port}`)
