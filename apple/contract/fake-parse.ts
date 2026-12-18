// A tiny in-memory stand-in for Parse Server's REST API: only what the native endpoints (/api/native/*) and the money
// routes the app calls (/api/accounts, transactions, imports) use, for running the server against it while building the
// app (no MongoDB, no Docker) and for apple/contract/smoke.ts.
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

const iso = (x: any) => x?.iso ?? x
/** One field against a condition: a value (one of an array's), a pointer, or operators ($gt, $gte, $lt, $lte, $ne, $in, $regex, $exists). */
function test(val: any, v: any): boolean {
  if (v && typeof v === 'object' && v.__type === 'Pointer') return val === v.objectId
  // As Mongo: a value matches an array field that has it.
  if (!v || typeof v !== 'object' || Array.isArray(v)) return val === v || (Array.isArray(val) && !Array.isArray(v) && val.includes(v))
  return Object.entries(v).every(([op, x]: [string, any]) => {
    if (op === '$gt') return val != null && val > iso(x)
    if (op === '$gte') return val != null && val >= iso(x)
    if (op === '$lt') return val != null && val < iso(x)
    if (op === '$lte') return val != null && val <= iso(x)
    if (op === '$ne') return val !== x
    if (op === '$in') return x.includes(val ?? null)
    if (op === '$regex') return new RegExp(x, v.$options).test(String(val ?? ''))
    if (op === '$exists') return (val !== undefined) === x
    return op === '$options'
  })
}
function matches(o: Obj, where: Obj): boolean {
  return Object.entries(where).every(([k, v]) => {
    if (k === '$or') return (v as Obj[]).some(w => matches(o, w))
    if (k === '$and') return (v as Obj[]).every(w => matches(o, w))
    // A field of an object field, as Parse reads `recurringReminders.email`.
    return test(k === 'owner' || k === 'user' ? o[k]?.objectId : k.split('.').reduce((x: any, f) => x?.[f], o), v)
  })
}
/** Parse's `order`: fields by comma, `-` for descending. */
const sorter = (order: string) => (x: Obj, y: Obj) => {
  for (const f of order.split(',').filter(Boolean)) {
    const k = f.replace(/^-/, ''), d = f.startsWith('-') ? -1 : 1
    if (x[k] < y[k] || (x[k] == null && y[k] != null)) return -d
    if (x[k] > y[k] || (y[k] == null && x[k] != null)) return d
  }
  return 0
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

async function handle(req: Request): Promise<Response> {
  const url = new URL(req.url)
  const path = url.pathname.replace(/^\/parse/, '')
  const master = req.headers.get('x-parse-master-key') === 'mk'
  const token = req.headers.get('x-parse-session-token')
  const body = req.method === 'GET' || req.method === 'DELETE' ? undefined : req.headers.get('content-type')?.includes('json') ? await req.json() : new Uint8Array(await req.arrayBuffer())
  const [, a, b, c] = path.split('/')

  if (path === '/config') return Response.json({ params: {} })
  // Many writes in one request: each answered { success } or { error }, in order.
  if (path === '/batch') {
    if (!master) return err(119, 'master only')
    const out = []
    for (const r of (body as Obj).requests as { method: string, path: string, body?: Obj }[]) {
      const res = await handle(new Request(url.origin + r.path, { method: r.method, headers: { 'x-parse-master-key': 'mk', 'content-type': 'application/json' }, body: r.body ? JSON.stringify(r.body) : undefined }))
      out.push(res.ok ? { success: await res.json() } : { error: await res.json() })
    }
    return Response.json(out)
  }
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
    const results = [...store.values()].filter(o => matches(o, where)).sort(sorter(url.searchParams.get('order') || ''))
    const skip = Number(url.searchParams.get('skip') ?? 0)
    const limit = Number(url.searchParams.get('limit') ?? 100)
    return Response.json({ results: results.slice(skip, skip + limit).map(o => pick(o, url.searchParams.get('keys'))), ...(url.searchParams.get('count') && { count: results.length }) })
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
      const op = v && typeof v === 'object' ? (v as Obj).__op : undefined
      const had: any[] = Array.isArray(o[k]) ? o[k] : []
      if (op === 'Delete') delete o[k]
      else if (op === 'AddUnique') o[k] = [...had, ...(v as Obj).objects.filter((x: any) => !had.includes(x))]
      else if (op === 'Remove') o[k] = had.filter(x => !(v as Obj).objects.includes(x))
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

Bun.serve({ port, fetch: handle })
console.log(`fake parse on ${port}`)
