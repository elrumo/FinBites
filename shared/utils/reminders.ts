import { LANGUAGES, type Lang } from './i18n'
import { fmtMoney } from './money'

// Reminders of the recurring payments to come (Pagos periódicos), `days` before each, for every one or only those the
// user picked: as notifications in the Apple app (each device schedules its own from GET /api/recurring's `upcoming`)
// and by email (the server's daily job, server/plugins/reminders.ts). On the user's Parse user (`recurringReminders`);
// `lang` is the language the emails are written in, the one the user last changed them in.
export type Reminders = { app: boolean, email: boolean, all: boolean, keys: string[], days: number, lang: Lang }
export type Upcoming = { date: string, key: string, payee: string, amount: number }
export const REMINDER_DAYS = 2

const DAY = 86_400_000
const dayNum = (d: string) => Math.floor(Date.parse(`${d.slice(0, 10)}T00:00:00Z`) / DAY)
const isoDay = (n: number) => new Date(n * DAY).toISOString().slice(0, 10)

export function cleanReminders(x: unknown): Reminders {
  const o = (x && typeof x === 'object' && !Array.isArray(x) ? x : {}) as Record<string, unknown>
  const days = Math.round(Number(o.days ?? REMINDER_DAYS))
  const keys = Array.isArray(o.keys) ? o.keys.filter((k): k is string => typeof k === 'string' && !!k.trim() && k.length <= 80) : []
  return {
    app: o.app === true,
    email: o.email === true,
    all: o.all !== false,
    keys: [...new Set(keys)].slice(0, 300),
    days: Number.isFinite(days) ? Math.min(30, Math.max(0, days)) : REMINDER_DAYS,
    lang: typeof o.lang === 'string' && o.lang in LANGUAGES ? o.lang as Lang : 'es'
  }
}

/**
 * The user's change: any of `app`, `email`, `all`, `days` and `keys`, or one payment on or off (`key`, `on`). One taken
 * off while every one is reminded leaves every other of `items` (the recurring payments' keys) picked.
 */
export function patchReminders(s: Reminders, b: any, items: string[]): Reminders {
  const next = { ...s }
  for (const k of ['app', 'email', 'all'] as const) if (typeof b?.[k] === 'boolean') next[k] = b[k]
  if (b?.days !== undefined) next.days = Number(b.days)
  if (Array.isArray(b?.keys)) next.keys = b.keys
  if (typeof b?.key === 'string' && typeof b?.on === 'boolean') {
    if (next.all && !b.on) Object.assign(next, { all: false, keys: items.filter(k => k !== b.key) })
    else if (!next.all) next.keys = b.on ? [...next.keys, b.key] : next.keys.filter(k => k !== b.key)
  }
  return cleanReminders(next)
}

/** Whether a recurring payment (its key) is reminded of. */
export const reminded = (s: Reminders, key: string) => s.all || s.keys.includes(key)

/** What to remind of on `today`: the payments from today to `days` ahead, those picked. Soonest first, as `upcoming`. */
export function remindersDue(upcoming: Upcoming[], s: Reminders, today: string) {
  const until = isoDay(dayNum(today) + s.days)
  return upcoming.filter(u => u.date >= today && u.date <= until && reminded(s, u.key))
}

/** One reminder, so none goes out twice: a payment and its day. */
export const reminderId = (u: Pick<Upcoming, 'key' | 'date'>) => `${u.key}|${u.date}`

type T = (key: string, params?: Record<string, string | number>) => string

/** The email: the payments due (with the name the user knows them by), soonest first, and a link to the page. */
export function reminderEmail(due: (Upcoming & { name: string })[], today: string, t: T, url: string) {
  const when = (d: string) => {
    const n = dayNum(d) - dayNum(today)
    return (n === 0 ? t('Hoy') : n === 1 ? t('Mañana') : t('En {n} días', { n })).toLowerCase()
  }
  const lines = due.map(u => `• ${u.name}: ${fmtMoney(u.amount)}, ${when(u.date)} (${u.date.slice(8, 10)}/${u.date.slice(5, 7)})`)
  const names = [...new Set(due.map(u => u.name))].join(', ')
  return {
    subject: `${t('Próximos pagos')}: ${names.length > 100 ? `${names.slice(0, 99)}…` : names}`,
    text: [
      t('Estos pagos periódicos llegan pronto:'), '', ...lines, '',
      `${t('Ver tus pagos periódicos')}: ${url.replace(/\/+$/, '')}/periodicos`, '',
      t('Te escribimos porque activaste los avisos por email de tus pagos periódicos en FinBites. Puedes cambiarlos en Pagos periódicos › Avisos de pagos.')
    ].join('\n')
  }
}
