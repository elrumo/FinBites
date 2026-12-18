import { afterAll, expect, test } from 'bun:test'
import { cleanReminders, patchReminders, remindersDue } from '../shared/utils/reminders'

const upcoming = [
  { date: '2026-12-15', key: 'luz', payee: 'IBERDROLA', amount: 5000 }, // late: already past
  { date: '2026-12-18', key: 'spotify', payee: 'SPOTIFY AB', amount: 999 },
  { date: '2026-12-20', key: 'sub:gym', payee: 'Gimnasio', amount: 3500 },
  { date: '2026-12-21', key: 'netflix', payee: 'NETFLIX.COM', amount: 1799 }
]

test('reminders: off by default, every payment, 2 days before; untrusted input is cleaned', () => {
  expect(cleanReminders(undefined)).toEqual({ app: false, email: false, all: true, keys: [], days: 2, lang: 'es' })
  expect(cleanReminders({ app: 'yes', email: true, all: false, keys: ['a', 'a', 3, ''], days: 99, lang: 'xx' }))
    .toEqual({ app: false, email: true, all: false, keys: ['a'], days: 30, lang: 'es' })
  expect(cleanReminders({ days: -4 }).days).toBe(0)
  expect(cleanReminders({ days: 'x' }).days).toBe(2)
})

test('reminders: picking payments, and taking one off while every one is on', () => {
  const s = cleanReminders({ email: true })
  const items = ['spotify', 'sub:gym', 'netflix']
  // Off while all are on: the others stay picked.
  const off = patchReminders(s, { key: 'netflix', on: false }, items)
  expect(off).toMatchObject({ all: false, keys: ['spotify', 'sub:gym'] })
  expect(patchReminders(off, { key: 'netflix', on: true }, items).keys).toEqual(['spotify', 'sub:gym', 'netflix'])
  expect(patchReminders(off, { key: 'spotify', on: false }, items).keys).toEqual(['sub:gym'])
  // On while all are on changes nothing; the settings themselves.
  expect(patchReminders(s, { key: 'netflix', on: true }, items)).toEqual(s)
  expect(patchReminders(s, { app: true, days: '5', all: false, keys: ['luz'] }, items)).toMatchObject({ app: true, email: true, days: 5, all: false, keys: ['luz'] })
})

test('reminders: due from today to `days` ahead, only those picked', () => {
  const s = cleanReminders({ email: true })
  expect(remindersDue(upcoming, s, '2026-12-18').map(u => u.key)).toEqual(['spotify', 'sub:gym'])
  expect(remindersDue(upcoming, { ...s, days: 0 }, '2026-12-18').map(u => u.key)).toEqual(['spotify'])
  expect(remindersDue(upcoming, { ...s, all: false, keys: ['netflix'] }, '2026-12-19').map(u => u.key)).toEqual(['netflix'])
})

// The daily job against a stand-in for Parse and Mailgun.
const env = { ...process.env }
afterAll(() => { process.env = env })

test('the daily email: in the user\'s language, through Mailgun, never twice for the same payment', async () => {
  Object.assign(process.env, { MAILGUN_API_KEY: 'key-test', MAILGUN_API_BASE_URL: 'https://api.eu.mailgun.net/v3/', MAILGUN_DOMAIN: 'mg.example.com', MAILGUN_FROM_ADDRESS: 'avisos@mg.example.com', APP_URL: 'https://finbites.example.com/' })
  const user: Record<string, any> = { objectId: 'u1', email: 'ana@example.com', recurringReminders: { email: true, days: 2, lang: 'en', all: false, keys: ['spotify', 'sub:gym', 'netflix'] } }
  const sent: { url: string, auth: string, form: URLSearchParams }[] = []
  Object.assign(globalThis, {
    parseRequest: async (path: string, o: { method?: string, body?: any }) => {
      if (o.method === 'PUT') return Object.assign(user, o.body)
      expect(decodeURIComponent(path)).toContain('"recurringReminders.email":true')
      return { results: [user, { objectId: 'u2', email: 'off@example.com', recurringReminders: { email: false } }] }
    },
    recurringFor: async () => ({ upcoming }),
    listPayeeProfiles: async () => [{ key: 'spotify', name: 'Spotify' }]
  })
  const realFetch = globalThis.fetch
  globalThis.fetch = (async (url: string, init: RequestInit) => {
    sent.push({ url, auth: (init.headers as Record<string, string>).Authorization!, form: init.body as URLSearchParams })
    return new Response('{"id":"x"}')
  }) as unknown as typeof fetch
  try {
    const { sendDueReminders } = await import('../server/utils/reminders')
    expect(await sendDueReminders('2026-12-18')).toBe(2)
    expect(sent).toHaveLength(1)
    const [m] = sent
    expect(m!.url).toBe('https://api.eu.mailgun.net/v3/mg.example.com/messages')
    expect(m!.auth).toBe(`Basic ${btoa('api:key-test')}`)
    expect(m!.form.get('from')).toBe('FinBites <avisos@mg.example.com>')
    expect(m!.form.get('to')).toBe('ana@example.com')
    expect(m!.form.get('subject')).toBe('Upcoming payments: Spotify, Gimnasio')
    expect(m!.form.get('text')!.replaceAll('\u00a0', ' ')).toContain('• Spotify: 9,99 €, today (18/12)\n• Gimnasio: 35,00 €, in 2 days (20/12)')
    expect(m!.form.get('text')).toContain('https://finbites.example.com/periodicos')
    expect(user.recurringRemindersSent).toEqual(['spotify|2026-12-18', 'sub:gym|2026-12-20'])

    // Again the same day (a restart, another replica): nothing new.
    expect(await sendDueReminders('2026-12-18')).toBe(0)
    // The next day only Netflix is new; the sent list forgets the days gone.
    expect(await sendDueReminders('2026-12-19')).toBe(1)
    expect(sent).toHaveLength(2)
    expect(sent[1]!.form.get('subject')).toBe('Upcoming payments: NETFLIX.COM')
    expect(user.recurringRemindersSent).toEqual(['sub:gym|2026-12-20', 'netflix|2026-12-21'])

    // Mailgun failing: nothing marked sent, so the next run tries again.
    globalThis.fetch = (async () => new Response('Forbidden', { status: 401 })) as unknown as typeof fetch
    const before = [...user.recurringRemindersSent]
    user.recurringReminders.keys.push('luz')
    expect(await sendDueReminders('2026-12-15')).toBe(0)
    expect(user.recurringRemindersSent).toEqual(before)
  } finally {
    globalThis.fetch = realFetch
  }
})
