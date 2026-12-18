// The native API's contract, end to end: signs up, syncs, uploads PDFs with on-device readings, edits with
// conflicts, and deletes the account, the way the Swift app does. Against a server running on fake-parse.ts:
//   bun apple/contract/fake-parse.ts &
//   bun run build && PORT=3100 PARSE_URL=http://localhost:4999/parse PARSE_ID=app PARSE_MASTER_KEY=mk bun .output/server/index.mjs &
//   BASE=http://localhost:3100 bun apple/contract/smoke.ts
// Each run signs up ana@example.es and deletes her at the end. Login is rate limited per IP (10 every 5 minutes):
// restart the server between runs.
const base = process.env.BASE || 'http://localhost:3100'
let failures = 0
const ok = (cond: unknown, label: string, extra?: unknown) => {
  if (!cond) failures++
  console.log(`${cond ? 'ok  ' : 'FAIL'} ${label}${!cond && extra !== undefined ? ` → ${JSON.stringify(extra).slice(0, 400)}` : ''}`)
}
async function call(method: string, path: string, o: { token?: string, json?: unknown, form?: FormData, headers?: Record<string, string> } = {}) {
  const headers: Record<string, string> = { ...o.headers }
  if (o.token) headers.authorization = `Bearer ${o.token}`
  if (o.json !== undefined) headers['content-type'] = 'application/json'
  const res = await fetch(base + path, { method, headers, body: o.form ?? (o.json !== undefined ? JSON.stringify(o.json) : undefined) })
  const type = res.headers.get('content-type') || ''
  const body = type.includes('json') ? await res.json() : type.includes('event-stream') ? await res.text() : new Uint8Array(await res.arrayBuffer())
  return { status: res.status, body: body as any, headers: res.headers }
}
const v1 = (p: string) => `/api/native/v1${p}`
const pdf = (text: string) => new File([`%PDF-1.4\n% ${text}\n%%EOF`], `${text}.pdf`, { type: 'application/pdf' })
const reading = (month: number, extra: object = {}) => ({ year: 2026, month, kind: 'Ordinaria', items: [['Salario base', 3000, 0, 'fixed'], ['IRPF', 0, 600, 'tax'], ['Cotización', 0, 200, 'ss']], employer: [['Contingencias comunes', 700]], gross: 3000, ded: 800, net: 2200, rate: 20, ...extra })

let r = await call('GET', '/api/native/info')
ok(r.status === 200 && r.body.mode === 'full' && r.body.api[0] === 1 && r.body.signup === 'open' && r.body.ai.server === false, 'info: full server, API v1, open sign-ups, no server AI', r.body)

r = await call('POST', v1('/auth/signup'), { json: { email: 'Ana@Example.es', password: 'correct-horse', name: 'Ana' } })
ok(r.status === 200 && r.body.token?.startsWith('r:') && r.body.user.email === 'ana@example.es', 'signup returns user and token', r.body)
r = await call('POST', v1('/auth/signup'), { json: { email: 'ana@example.es', password: 'correct-horse' } })
ok(r.status === 409, 'signup again with the same email is a 409', r)
r = await call('POST', v1('/auth/login'), { json: { email: 'ana@example.es', password: 'wrong' } })
ok(r.status === 401, 'login with a wrong password is a 401', r)
r = await call('POST', v1('/auth/login'), { json: { email: 'ana@example.es', password: 'correct-horse' } })
let token = r.body.token
ok(r.status === 200 && token?.startsWith('r:') && !r.headers.get('set-cookie'), 'login returns a token and sets no cookie', r.body)

ok((await call('GET', v1('/me'))).status === 401, 'me without a token is a 401')
ok((await call('GET', v1('/me'), { headers: { cookie: `sb_session=${token}` } })).status === 401, 'me with only the web cookie is a 401 (bearer only)')
r = await call('GET', v1('/me'), { token })
ok(r.status === 200 && r.body.user.name === 'Ana', 'me with the bearer token', r.body)

r = await call('GET', v1('/sync'), { token })
const first = r.body
ok(r.status === 200 && first.full && first.payslips.changed.length === 0 && first.cards === null && Array.isArray(first.chats), 'first sync: everything, empty', r.body)

let form = new FormData()
form.append('file', pdf('enero-febrero'))
form.append('readings', JSON.stringify([reading(1), reading(2, { net: 2000 })]))
r = await call('POST', v1('/payslips'), { token, form })
ok(r.status === 200 && r.body.length === 2 && r.body[0].status === 'ok' && r.body[1].status === 'review' && r.body[0].hasPdf && r.body[0].updatedAt, 'upload with on-device readings: stored, status from the server check', r.body)
const [jan, feb] = r.body
form = new FormData()
form.append('file', pdf('enero-febrero'))
form.append('readings', JSON.stringify([reading(1)]))
ok((await call('POST', v1('/payslips'), { token, form })).status === 409, 'the same PDF again is a 409')
form = new FormData()
form.append('file', pdf('marzo'))
ok((await call('POST', v1('/payslips'), { token, form })).status === 503, 'upload without readings on a server without AI is a 503')

form = new FormData()
form.append('file', pdf('marzo'))
form.append('readings', JSON.stringify([reading(3)]))
r = await call('POST', v1('/payslips'), { token, form, headers: { accept: 'text/event-stream' } })
ok(r.status === 200 && r.body.includes('event: step') && r.body.includes('event: result'), 'upload with accept: text/event-stream streams step then result', r.body)

r = await call('GET', v1(`/payslips/${jan.id}/pdf`), { token })
ok(r.status === 200 && r.headers.get('content-type') === 'application/pdf' && new TextDecoder().decode(r.body).includes('enero-febrero') && r.headers.get('etag'), 'PDF download with an ETag', r.status)

r = await call('PUT', v1(`/payslips/${feb.id}`), { token, json: { ...reading(2), baseUpdatedAt: '2020-01-01T00:00:00.000Z' } })
ok(r.status === 409 && r.body.data?.current?.id === feb.id, 'edit on a stale version: 409 with the current copy', r.body)
r = await call('PUT', v1(`/payslips/${feb.id}`), { token, json: { ...reading(2), baseUpdatedAt: feb.updatedAt } })
ok(r.status === 200 && r.body.status === 'ok' && r.body.net === 2200 && r.body.updatedAt !== feb.updatedAt && r.body.hasPdf, 'edit on the current version: saved, re-checked, keeps its PDF', r.body)

r = await call('GET', v1(`/sync?since=${encodeURIComponent(first.serverTime)}`), { token })
ok(r.status === 200 && !r.body.full && r.body.payslips.ids.length === 3 && r.body.payslips.changed.length === 3, 'sync since: the changes and every id', r.body)
ok((await call('DELETE', v1(`/payslips/${jan.id}`), { token })).status === 200, 'delete a payslip')
r = await call('GET', v1(`/sync?since=${encodeURIComponent(first.serverTime)}`), { token })
ok(!r.body.payslips.ids.includes(jan.id) && r.body.payslips.ids.length === 2, 'sync since: a deleted payslip is gone from ids', r.body.payslips.ids)
ok((await call('GET', v1('/sync?since=yesterday'), { token })).status === 400, 'sync with a bad since is a 400')

r = await call('POST', v1('/payslips/import'), { token, json: [reading(4), reading(4)] })
ok(r.status === 200 && r.body.imported === 1 && r.body.skipped === 1, 'import: idempotent', r.body)

r = await call('POST', v1('/chats'), { token, json: { messages: [{ role: 'user', content: '¿Cuánto IRPF?' }, { role: 'assistant', content: '600 €' }] } })
const chat = r.body
ok(r.status === 200 && chat.id && chat.updatedAt, 'create a chat → id and updatedAt', r.body)
r = await call('PUT', v1(`/chats/${chat.id}`), { token, json: { messages: [{ role: 'user', content: 'x' }], baseUpdatedAt: '2020-01-01T00:00:00Z' } })
ok(r.status === 409, 'replace a chat on a stale version is a 409', r.body)
r = await call('PUT', v1(`/chats/${chat.id}`), { token, json: { title: 'IRPF', messages: [{ role: 'user', content: 'x' }], baseUpdatedAt: chat.updatedAt } })
ok(r.status === 200 && r.body.id === chat.id && r.body.updatedAt !== chat.updatedAt, 'replace a chat on its version', r.body)
r = await call('GET', v1(`/chats/${chat.id}`), { token })
ok(r.status === 200 && r.body.title === 'IRPF' && r.body.messages.length === 1, 'read a chat with its messages', r.body)
r = await call('GET', v1('/chats'), { token })
ok(r.body.length === 1 && !('messages' in r.body[0]), 'chat list has no messages', r.body)
ok((await call('DELETE', v1(`/chats/${chat.id}`), { token })).status === 200 && (await call('GET', v1(`/chats/${chat.id}`), { token })).status === 404, 'delete a chat')

r = await call('POST', v1('/dashboards'), { token, json: { title: 'Mi tablero', widgets: [{ title: 'Neto', prompt: 'neto', body: '**2.200 €**' }] } })
const board = r.body
ok(r.status === 200 && board.id, 'create a dashboard', r.body)
r = await call('PUT', v1(`/dashboards/${board.id}`), { token, json: { title: 'Renombrado', widgets: [], baseUpdatedAt: board.updatedAt } })
ok(r.status === 200, 'replace a dashboard', r.body)
r = await call('GET', v1(`/dashboards/${board.id}`), { token })
ok(r.body.title === 'Renombrado', 'read a dashboard', r.body)
ok((await call('DELETE', v1(`/dashboards/${board.id}`), { token })).status === 200, 'delete a dashboard')

r = await call('PUT', v1('/renta/2026'), { token, json: { facts: ['Vive de alquiler'], items: [{ kind: 'extraDed', label: 'Alquiler', amount: 400, note: 'Madrid' }], next: null, summary: '' } })
ok(r.status === 200 && r.body.year === 2026 && r.body.items.length === 1, 'save a renta profile', r.body)
ok((await call('PUT', v1('/renta/1800'), { token, json: {} })).status === 400, 'a renta profile with a bad year is a 400')
r = await call('PUT', v1('/cards'), { token, json: { cards: [{ id: 'x', label: 'Neto', icon: 'i-lucide-wallet', value: '{eur(a.net)}', hint: '', tone: '' }] } })
ok(r.status === 200 && r.body.cards.length === 1, 'save cards', r.body)
r = await call('GET', v1('/sync'), { token })
ok(r.body.renta.length === 1 && r.body.cards.length === 1 && r.body.dashboards.ids.length === 0, 'sync carries renta and cards', r.body)

// Money: the app calls the web's own routes with its bearer token, and reads what changed through sync.
r = await call('POST', '/api/accounts', { token, json: { name: 'Efectivo', type: 'cash', currency: 'EUR', balance: 5000 } })
const cash = r.body
ok(r.status === 200 && cash.id && cash.balance === 5000 && cash.provider === 'manual', 'a manual account, with the bearer token', r.body)
const csv = 'Fecha;Concepto;Importe\n03/11/2026;COMPRA MERCADONA;-12,30\n05/11/2026;NOMINA ACME;2.200,00\n05/11/2026;CAFE BAR PEPE;-1,50\n'
const statement = (account: string, text = csv) => { const f = new FormData(); f.append('file', new File([text], 'extracto.csv', { type: 'text/csv' })); f.append('account', account); return f }
r = await call('POST', '/api/imports/preview', { token, form: statement(cash.id) })
ok(r.status === 200 && r.body.format === 'csv' && r.body.count === 3 && r.body.duplicates === 0 && r.body.rows[0].amount === -1230, 'import preview: a CSV read, nothing stored yet', r.body)
r = await call('POST', '/api/imports/commit', { token, form: statement(cash.id) })
ok(r.status === 200 && r.body.inserted === 3 && r.body.skipped === 0, 'import commit: three movements', r.body)
r = await call('POST', '/api/imports/commit', { token, form: statement(cash.id) })
ok(r.status === 200 && r.body.inserted === 0 && r.body.skipped === 3, 'the same statement again adds nothing', r.body)
r = await call('GET', v1(`/sync?since=${encodeURIComponent(first.serverTime)}`), { token })
const moneySync = r.body
const bar = moneySync.transactions?.changed?.find((t: any) => t.description === 'CAFE BAR PEPE')
ok(r.status === 200 && moneySync.accounts.length === 1 && moneySync.transactions.changed.length === 3 && moneySync.transactions.ids.length === 3 && /^\d{4}-\d{2}-\d{2}$/.test(moneySync.transactions.window) && Array.isArray(moneySync.holdings) && Array.isArray(moneySync.snapshots), 'sync since: accounts, the new movements and the ids in their window', moneySync)
r = await call('PUT', '/api/transactions', { token, json: { ids: [bar.id], category: 'restaurantes', note: 'con Luis', tags: ['viaje'] } })
ok(r.status === 200 && r.body.updated === 1, 'edit a movement: category, note and tags', r.body)
r = await call('GET', v1(`/sync?since=${encodeURIComponent(moneySync.serverTime)}`), { token })
const edited = r.body.transactions.changed.find((t: any) => t.id === bar.id)
ok(edited?.category === 'restaurantes' && edited.categorySource === 'user' && edited.note === 'con Luis' && edited.tags[0] === 'viaje', 'sync since: the edit, as the user\'s', r.body.transactions)
r = await call('GET', '/api/transactions', { token })
ok(r.status === 200 && r.body.eur.in === 220000 && r.body.eur.out === -1380 && r.body.moved.count === 0, 'list totals: in and out, nothing moved between accounts', r.body)
r = await call('GET', `/api/transactions/${bar.id}`, { token })
ok(r.status === 200 && r.body.txn.id === bar.id && r.body.pair === null && r.body.payee.count === 1 && r.body.txns[0].id === bar.id, 'a movement\'s page: it and its payee\'s history', r.body)
r = await call('GET', `/api/payees/${encodeURIComponent(r.body.payee.key)}`, { token })
ok(r.status === 200 && r.body.payee.out === 150, 'a payee\'s page', r.body)
ok((await call('GET', '/api/payees/nadie', { token })).status === 404, 'an unknown payee is a 404')
r = await call('GET', '/api/analysis/items?period=2026-11&bucket=spending&category=restaurantes', { token })
ok(r.status === 200 && r.body.count === 1 && r.body.items[0].id === bar.id && r.body.total === 150, 'what one of Análisis\'s figures is made of', r.body)
ok((await call('GET', '/api/analysis?period=all', { token })).body.period?.id === 'all', 'Análisis of all the data')
const barKey = (await call('GET', `/api/transactions/${bar.id}`, { token })).body.payee.key
r = await call('PUT', '/api/recurring', { token, json: { key: barKey, every: 'month' } })
ok(r.status === 200 && r.body.items[0]?.source === 'user' && r.body.items[0].every === 'month' && r.body.rules[barKey] === 'month' && r.body.upcoming.length >= 2, 'mark a payee as recurring: it and its next ones', r.body)
r = await call('PUT', '/api/recurring', { token, json: { key: barKey, every: 'month', amounts: [1099, 'x'], keys: ['otro bar'], from: '2020-01-01' } })
ok(r.status === 200 && JSON.stringify(r.body.rules[barKey]) === JSON.stringify({ every: 'month', amounts: [1099], keys: ['otro bar'], from: '2020-01-01' }) && Array.isArray(r.body.items[0]?.charges ?? []), 'recurring: only some amounts, other names and a first day', r.body)
r = await call('PUT', '/api/recurring', { token, json: { key: barKey, every: 'auto' } })
ok(r.status === 200 && r.body.items.length === 0 && !(barKey in r.body.rules), 'recurring: back to what the app finds', r.body)
ok((await call('PUT', '/api/recurring', { token, json: { key: barKey, every: 'daily' } })).status === 400, 'recurring: a frequency that isn\'t one is a 400')
r = await call('PUT', '/api/recurring/own', { token, json: { name: 'Spotify', amount: 1099, every: 'month', start: '2020-01-31', domain: 'spotify.com', account: cash.id } })
const spotify = r.body.items?.find((i: any) => i.source === 'manual')
ok(r.status === 200 && spotify?.payee === 'Spotify' && spotify.key === `sub:${spotify.id}` && spotify.domain === 'spotify.com' && r.body.monthly >= 1099 && r.body.upcoming.some((u: any) => u.key === spotify.key) && r.body.past.some((p: any) => p.key === spotify.key), 'add a subscription by hand: it, its next ones and the ones before', r.body)
r = await call('PUT', '/api/recurring/own', { token, json: { id: spotify.id, name: 'Spotify Familiar', amount: 1799, every: 'month', start: '2020-01-31' } })
ok(r.status === 200 && r.body.items.find((i: any) => i.id === spotify.id)?.amount === 1799 && r.body.items.filter((i: any) => i.source === 'manual').length === 1, 'change it', r.body)
ok(spotify.account === cash.id && r.body.items.find((i: any) => i.id === spotify.id)?.account === cash.id, 'its account, kept when a change doesn\'t send one', r.body)
ok(r.body.reminders?.app === false && r.body.reminders.email === false && r.body.reminders.all === true && r.body.reminders.days === 2, 'reminders: off, every payment, 2 days before', r.body.reminders)
r = await call('PUT', '/api/recurring/reminders', { token, json: { app: true, email: true, days: 3 } })
ok(r.status === 200 && r.body.reminders.app && r.body.reminders.email && r.body.reminders.days === 3 && typeof r.body.reminders.canEmail === 'boolean', 'reminders: on, 3 days before', r.body.reminders)
r = await call('PUT', '/api/recurring/reminders', { token, json: { key: spotify.key, on: false } })
ok(r.status === 200 && r.body.reminders.all === false && !r.body.reminders.keys.includes(spotify.key), 'reminders: one taken off leaves the others picked', r.body.reminders)
ok((await call('PUT', '/api/recurring/own', { token, json: { name: 'Sin importe', amount: 0, every: 'month', start: '2020-01-01' } })).status === 400, 'a subscription without its amount is a 400')
r = await call('PUT', '/api/recurring/own', { token, json: { id: spotify.id, remove: true } })
ok(r.status === 200 && !r.body.items.some((i: any) => i.source === 'manual'), 'delete it', r.body)
const slip = (await call('GET', '/api/payslips', { token })).body[0]
const nomina = moneySync.transactions.changed.find((t: any) => t.description === 'NOMINA ACME')
r = await call('GET', `/api/payslips/${slip.id}/deposit`, { token })
ok(r.status === 200 && r.body.match === null && r.body.manual === false && Array.isArray(r.body.candidates), 'a payslip from before the bank\'s data: no deposit', r.body)
r = await call('PUT', `/api/payslips/${slip.id}/deposit`, { token, json: { txn: nomina.id } })
ok(r.status === 200 && r.body.manual === true && r.body.match?.manual === true && r.body.match.txn.id === nomina.id && r.body.match.payslips.includes(slip.id), 'pick its deposit by hand', r.body)
ok((await call('GET', '/api/analysis?period=12m', { token })).body.pay.matches.some((m: any) => m.manual && m.txn.id === nomina.id), 'Análisis shows the one picked')
ok((await call('PUT', `/api/payslips/${slip.id}/deposit`, { token, json: { txn: 'nope' } })).status === 400, 'a movement that isn\'t theirs is a 400')
r = await call('PUT', `/api/payslips/${slip.id}/deposit`, { token, json: { txn: null } })
ok(r.status === 200 && r.body.manual === false && r.body.match === null, 'back to the matching', r.body)
ok((await call('GET', '/api/payslips/nope/deposit', { token })).status === 404, 'another payslip is a 404')
r = await call('GET', '/api/profiles', { token })
ok(r.status === 200 && Array.isArray(r.body.profiles) && r.body.pending > 0 && typeof r.body.logoKey === 'string', 'payee profiles: none yet, and how many payees have none', r.body)
r = await call('PUT', '/api/profiles', { token, json: { key: barKey, name: 'Bar Pepe', kind: 'business', domain: 'https://www.Bar-Pepe.es/menu' } })
ok(r.status === 200 && r.body.profiles.some((p: any) => p.key === barKey && p.name === 'Bar Pepe' && p.domain === 'bar-pepe.es' && p.source === 'user'), 'name a payee and give it its website', r.body)
r = await call('PUT', '/api/profiles', { token, json: [{ key: barKey, kind: 'person', name: 'Pepe', contact: 'Pepe Pérez', photo: 'data:image/jpeg;base64,/9j/AA==', domain: null }] })
const pepe = r.body.profiles?.find((p: any) => p.key === barKey)
ok(r.status === 200 && pepe?.kind === 'person' && pepe.contact === 'Pepe Pérez' && pepe.photo && !pepe.domain && !pepe.logo, 'a list of edits: the payee is a contact now, with their photo', r.body)
r = await call('GET', `/api/payees/${encodeURIComponent(barKey)}`, { token })
ok(r.status === 200 && r.body.profile?.name === 'Pepe' && r.body.keys.includes(barKey), 'the payee\'s page carries its profile', r.body)
r = await call('PUT', '/api/profiles', { token, json: { key: barKey, reset: true } })
ok(r.status === 200 && !r.body.profiles.some((p: any) => p.key === barKey), 'back to what the bank writes', r.body)
ok((await call('PUT', '/api/profiles', { token, json: { name: 'x' } })).status === 400, 'a profile without its payee is a 400')
// Secondary categories, the same shop's movements from another account offered, and a shop's own categories.
const other = (await call('POST', '/api/accounts', { token, json: { name: 'Tarjeta', type: 'cash', currency: 'EUR' } })).body
const card = new FormData()
card.append('file', new File(['Fecha;Concepto;Importe\n10/11/2026;COMPRA MERCADONA;-20,00\n'], 'tarjeta.csv', { type: 'text/csv' }))
card.append('account', other.id)
ok((await call('POST', '/api/imports/commit', { token, form: card })).body.inserted === 1, 'a second account with the same shop')
const mercadona = moneySync.transactions.changed.find((t: any) => t.description === 'COMPRA MERCADONA')
r = await call('PUT', '/api/transactions', { token, json: { ids: [mercadona.id], category: 'supermercado', subcategories: ['Casa', 'casa', 'no vale'], suggest: true } })
const twin = r.body.suggestions?.[0]
ok(r.status === 200 && r.body.updated === 1 && r.body.suggestions.length === 1 && twin.account === other.id, 'file one with a secondary category: the same shop\'s movement in another account is suggested', r.body)
await call('PUT', '/api/transactions', { token, json: { ids: [twin.id], addSubcategories: ['casa', 'trabajo'] } })
r = await call('PUT', '/api/transactions', { token, json: { ids: [mercadona.id, twin.id], removeSubcategories: ['trabajo'] } })
ok(r.status === 200 && r.body.updated === 2 && !r.body.suggestions, 'one more, then one fewer secondary category on several', r.body)
r = await call('GET', '/api/transactions?category=casa', { token })
ok(r.status === 200 && r.body.items.length === 2 && r.body.items.every((t: any) => t.subcategories?.join() === 'casa'), 'a secondary category finds its movements', r.body)
const shopKey = (await call('GET', `/api/transactions/${mercadona.id}`, { token })).body.payee.key
r = await call('PUT', '/api/profiles', { token, json: { key: shopKey, categories: ['supermercado', 'casa'], applyAll: true } })
// `filed` is 0 when a categorise run (the import's) still holds the user's lock; the movement is checked next.
ok(r.status === 200 && typeof r.body.filed === 'number' && r.body.profiles.some((p: any) => p.key === shopKey && p.categories?.join() === 'supermercado,casa' && p.applyAll === true), 'a shop\'s own categories go to all its movements', r.body)
ok((await call('GET', `/api/transactions/${twin.id}`, { token })).body.txn.category === 'supermercado', 'its movement without a category gets the shop\'s')
ok((await call('DELETE', `/api/accounts/${other.id}`, { token })).status === 200, 'delete the second account')
r = await call('PUT', '/api/categories', { token, json: [{ label: 'Mascotas', icon: 'i-lucide-dog' }, { label: 'Ocio' }] })
ok(r.status === 200 && r.body.length === 1 && r.body[0].id === 'mascotas', 'the user\'s own categories: one new, one the app has', r.body)
ok((await call('GET', '/api/categories', { token })).body[0]?.label === 'Mascotas', 'read them back')
// A card paid from another account: the server pairs the two, and the card learns what pays it (`repay`, nextCharge).
const paidCard = (await call('POST', '/api/accounts', { token, json: { name: 'Tarjeta', type: 'card', currency: 'EUR', balance: -41580 } })).body
await call('POST', '/api/imports/commit', { token, form: statement(paidCard.id, 'Fecha;Concepto;Importe\n27/11/2026;PAGO RECIBIDO GRACIAS;372,00\n') })
await call('POST', '/api/imports/commit', { token, form: statement(cash.id, 'Fecha;Concepto;Importe\n30/11/2026;RECIBO TARJETA;-372,00\n') })
r = await call('GET', v1('/sync'), { token })
const repaid = r.body.accounts.find((a: any) => a.id === paidCard.id)
ok(repaid?.repay?.from === cash.id && repaid.repay.last === '2026-11-30', 'sync carries what pays a card', r.body.accounts)
ok((await call('DELETE', `/api/accounts/${paidCard.id}`, { token })).status === 200, 'delete the card')
ok((await call('DELETE', `/api/accounts/${cash.id}`, { token })).status === 200, 'delete the account and its movements')
r = await call('GET', v1(`/sync?since=${encodeURIComponent(moneySync.serverTime)}`), { token })
ok(r.body.accounts.length === 0 && r.body.transactions.ids.length === 0, 'sync since: the account and its movements are gone', r.body)
ok((await call('GET', '/api/accounts')).status === 401, 'money routes need a token')

r = await call('POST', v1('/workdocs'), { token, json: { kind: 'convenio', name: 'Convenio de oficinas', text: 'Artículo 25. Vacaciones. 23 días laborables al año. Cuenta ES91 2100 0418 4502 0005 1332.' } })
const doc = r.body
ok(r.status === 200 && doc.id && doc.kind === 'convenio' && doc.text === '', 'store a work document (its text, read on the device)', r.body)
ok((await call('POST', v1('/workdocs'), { token, json: { kind: 'nope', text: 'x'.repeat(30) } })).status === 400, 'a document of no known kind is a 400')
r = await call('GET', v1('/workdocs'), { token })
ok(r.body.length === 1 && r.body[0].name === 'Convenio de oficinas' && r.body[0].chars > 0, 'list the work documents, without their text', r.body)
ok((await call('DELETE', v1(`/workdocs/${doc.id}`), { token })).status === 200 && (await call('GET', v1('/workdocs'), { token })).body.length === 0, 'delete one')
r = await call('POST', v1('/payslips/concepts'), { token, json: {} })
ok(r.status === 200 && typeof r.body.descriptions === 'object' && r.body.missing > 0, 'concept descriptions: none kept yet', r.body)
ok((await call('POST', v1('/payslips/concepts'), { token, json: { ai: true } })).status === 503, 'writing them without server AI is a 503')
ok((await call('GET', v1('/models'), { token })).body.length === 0, 'no server AI → no models')
ok((await call('POST', v1('/ask'), { token, json: { messages: [{ role: 'user', content: 'hola' }] } })).status === 503, 'ask without server AI is a 503')
ok((await call('POST', v1('/renta/wizard'), { token, json: { year: 2026 } })).status === 503, 'wizard without server AI is a 503')
ok((await call('POST', v1('/renta/scan'), { token, json: { year: 2026 } })).status === 503, 'renta scan without server AI is a 503')
r = await call('GET', v1('/renta/moves?year=2026&ticker=IBM'), { token })
ok(r.status === 200 && Array.isArray(r.body.sales) && Array.isArray(r.body.lots) && Array.isArray(r.body.securities), 'renta moves: sales, lots and securities', r.body)
ok((await call('GET', v1('/market/quote?symbol=IBM'))).status === 401, 'market needs a token')

r = await call('POST', v1('/auth/password'), { token, json: { current: 'correct-horse', next: 'battery-staple' } })
const fresh = r.body.token
ok(r.status === 200 && fresh?.startsWith('r:') && fresh !== token, 'password change returns a fresh token', r.body)
ok((await call('GET', v1('/me'), { token })).status === 401, 'the old token is dead')
ok((await call('GET', v1('/me'), { token: fresh })).status === 200, 'the fresh token works')
token = fresh

// The web app still signs in with its cookie, and doesn't see the bearer routes as its own.
r = await call('POST', '/api/auth/login', { json: { email: 'ana@example.es', password: 'battery-staple' } })
const cookie = (r.headers.get('set-cookie') || '').split(';')[0]
ok(r.status === 200 && cookie.startsWith('sb_session=r') && !('token' in r.body), 'web login: cookie, no token in the body', r.body)
r = await call('GET', '/api/payslips', { headers: { cookie } })
ok(r.status === 200 && r.body.length === 3, 'web payslips with the cookie', r.body)

r = await call('DELETE', v1('/account'), { token, json: { password: 'nope' } })
ok(r.status === 401, 'delete account with a wrong password is a 401', r.body)
r = await call('DELETE', v1('/account'), { token, json: { password: 'battery-staple' } })
ok(r.status === 200, 'delete account', r.body)
ok((await call('GET', v1('/me'), { token })).status === 401, 'its token is dead')
ok((await call('POST', v1('/auth/login'), { json: { email: 'ana@example.es', password: 'battery-staple' } })).status === 401, 'it can\'t sign in')
ok((await call('GET', '/api/payslips', { headers: { cookie } })).status === 401, 'its web session is dead too')
ok((await call('POST', v1('/auth/logout'), { token })).status === 200, 'logout with a dead token is fine')

console.log(failures ? `\n${failures} FAILED` : '\nall passed')
process.exit(failures ? 1 : 0)
