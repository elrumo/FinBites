import ca from '../../app/locales/ca.json'
import en from '../../app/locales/en.json'
import es from '../../app/locales/es.json'
import eu from '../../app/locales/eu.json'
import gl from '../../app/locales/gl.json'
import oc from '../../app/locales/oc.json'
import type { Lang } from '../../shared/utils/i18n'
import { cleanReminders, patchReminders, reminderEmail, reminderId, remindersDue, type Upcoming } from '../../shared/utils/reminders'

// Reminders of the recurring payments to come (shared/utils/reminders.ts): the user's settings, and the emails, which go
// out through Mailgun (MAILGUN_API_KEY, MAILGUN_API_BASE_URL, MAILGUN_DOMAIN, MAILGUN_FROM_ADDRESS) once a day from
// server/plugins/reminders.ts. Those sent are kept on the user (`recurringRemindersSent`, `key|date`), so none goes twice.

export const mailReady = () => Boolean(process.env.MAILGUN_API_KEY && process.env.MAILGUN_DOMAIN && process.env.MAILGUN_FROM_ADDRESS)

/** The user's change to their reminders (patchReminders), in the language they made it in → the recurring payments. */
export async function saveReminders(userId: string, body: unknown, lang: Lang) {
  const [u, view] = await Promise.all([parseRequest<any>(`/users/${userId}`, { master: true }), recurringFor(userId)])
  const reminders = { ...patchReminders(cleanReminders(u?.recurringReminders), body, view.items.map(i => i.key)), lang }
  await parseRequest(`/users/${userId}`, { method: 'PUT', master: true, body: { recurringReminders: reminders } })
  return { ...view, reminders: { ...reminders, canEmail: mailReady() } }
}

export async function sendMail(m: { to: string, subject: string, text: string }) {
  const e = process.env
  const base = (e.MAILGUN_API_BASE_URL || 'https://api.mailgun.net').replace(/\/+$/, '').replace(/\/v3$/, '')
  const from = e.MAILGUN_FROM_ADDRESS!.includes('<') ? e.MAILGUN_FROM_ADDRESS! : `FinBites <${e.MAILGUN_FROM_ADDRESS}>`
  const res = await fetch(`${base}/v3/${e.MAILGUN_DOMAIN}/messages`, {
    method: 'POST',
    headers: { Authorization: `Basic ${Buffer.from(`api:${e.MAILGUN_API_KEY}`).toString('base64')}` },
    body: new URLSearchParams({ from, to: m.to, subject: m.subject, text: m.text }),
    signal: AbortSignal.timeout(20_000)
  })
  if (!res.ok) throw new Error(`Mailgun ${res.status}: ${(await res.text().catch(() => '')).slice(0, 200)}`)
}

const MESSAGES: Record<Lang, Record<string, string | Record<string, string>>> = { es, ca, en, eu, gl, oc }
/** useI18n's translate, for the server: a key missing in a language is the Spanish. */
const translator = (lang: Lang) => (key: string, params?: Record<string, string | number>) => {
  let m = MESSAGES[lang][key] ?? MESSAGES.es[key] ?? key
  if (typeof m !== 'string') {
    const n = Number(params?.n)
    m = m[lang === 'oc' ? (n === 1 ? 'one' : 'other') : new Intl.PluralRules(lang).select(n)] ?? m.other ?? key
  }
  return params ? m.replace(/\{(\w+)\}/g, (s, k: string) => k in params ? String(params[k]) : s) : m
}

/** One user's email for `today`, if something is due that wasn't sent → how many payments it named. */
async function remindUser(u: any, today: string) {
  const s = cleanReminders(u.recurringReminders)
  if (!s.email || !u.email) return 0
  const sent = (Array.isArray(u.recurringRemindersSent) ? u.recurringRemindersSent as string[] : []).filter(id => typeof id === 'string' && id.slice(-10) >= today)
  const { upcoming } = await recurringFor(u.objectId) as { upcoming: Upcoming[] }
  const due = remindersDue(upcoming, s, today).filter(d => !sent.includes(reminderId(d)))
  if (!due.length) return 0
  const names = new Map((await listPayeeProfiles(u.objectId)).map(p => [p.key, p.name]))
  const mail = reminderEmail(due.map(d => ({ ...d, name: names.get(d.key) || d.payee })), today, translator(s.lang), process.env.APP_URL || 'https://finance.eliasruiz.com')
  await sendMail({ to: u.email, ...mail })
  await parseRequest(`/users/${u.objectId}`, { method: 'PUT', master: true, body: { recurringRemindersSent: [...sent, ...due.map(reminderId)].slice(-500) } })
  return due.length
}

/**
 * Today's emails, to every user with them on. Run by one replica at a time (server/plugins/reminders.ts); a user whose
 * email fails is tried again on the next run. ponytail: every such user's recurring payments in turn, fine for
 * hundreds of users; a queue if there are many more.
 */
export async function sendDueReminders(today: string) {
  let after = '', sent = 0
  for (;;) {
    const where = { 'recurringReminders.email': true, ...after && { objectId: { $gt: after } } }
    const { results } = await parseRequest<{ results: any[] }>(`/users?order=objectId&limit=200&keys=email,recurringReminders,recurringRemindersSent&where=${encodeURIComponent(JSON.stringify(where))}`, { master: true })
    for (const u of results) sent += await remindUser(u, today).catch((e) => { console.error(`[reminders] ${u.objectId}: ${e?.message || e}`); return 0 })
    if (results.length < 200) return sent
    after = results.at(-1).objectId
  }
}
