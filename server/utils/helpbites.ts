import { createHmac } from 'node:crypto'
import { createError } from 'h3'

// HelpBites connector: support chat, tickets and feature flags for the app's
// own users, who keep their accounts here. Reusable anywhere on the server:
//   const token = helpbites.mintToken(user)          identity token for the widget / API
//   await helpbites.createTicket({ user, subject, body })
//   const flags = await helpbites.flagsFor(user)
// Env: HELPBITES_URL, HELPBITES_PROJECT_KEY (pk_…), HELPBITES_PROJECT_SECRET (sk_…, server only).
// `bun startbites add helpbites --admin-key ak_…` creates the project and fills these in.

const TOKEN_TTL_SECONDS = 3600

export const helpbitesConfigured = () => Boolean(process.env.HELPBITES_URL && process.env.HELPBITES_PROJECT_KEY)

function config() {
  const url = (process.env.HELPBITES_URL || '').replace(/\/+$/, '')
  const projectKey = process.env.HELPBITES_PROJECT_KEY || ''
  const secret = process.env.HELPBITES_PROJECT_SECRET || ''
  if (!url || !projectKey) throw createError({ statusCode: 503, statusMessage: 'HelpBites is not configured' })
  return { url, projectKey, secret }
}

const b64 = (value: unknown) => Buffer.from(JSON.stringify(value)).toString('base64url')

/** A short-lived HS256 identity token for one of your users (the contract is in HelpBites' docs/CONNECTING.md). */
function mintToken(user: { objectId: string, name?: string, email?: string, username?: string }): string {
  const { projectKey, secret } = config()
  if (!secret) throw createError({ statusCode: 503, statusMessage: 'HELPBITES_PROJECT_SECRET is not set' })
  const admins = (process.env.HELPBITES_ADMIN_EMAILS || '').toLowerCase().split(',').map(s => s.trim()).filter(Boolean)
  const now = Math.floor(Date.now() / 1000)
  const head = b64({ alg: 'HS256', typ: 'JWT' })
  const body = b64({
    iss: projectKey, sub: user.objectId, name: user.name || undefined, email: user.email || undefined, username: user.username || undefined,
    ...(user.email && admins.includes(user.email.toLowerCase()) ? { role: 'admin' } : {}),
    iat: now, exp: now + TOKEN_TTL_SECONDS
  })
  return `${head}.${body}.${createHmac('sha256', secret).update(`${head}.${body}`).digest('base64url')}`
}

async function request<T>(path: string, bearer: string, init: RequestInit = {}): Promise<T> {
  const { url } = config()
  const res = await fetch(`${url}${path}`, {
    ...init,
    headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${bearer}`, ...(init.headers || {}) },
    signal: AbortSignal.timeout(10_000)
  })
  if (!res.ok) {
    console.error('[helpbites]', res.status, path, (await res.text()).slice(0, 300))
    throw createError({ statusCode: res.status === 400 ? 400 : 502, statusMessage: 'The support service rejected the request' })
  }
  return await res.json() as T
}

export type TicketInput = {
  user: { objectId: string, name?: string, email?: string }
  subject: string
  body: string
  /** A ticket type configured in HelpBites; `support` exists on every project. */
  type?: string
  fields?: Record<string, unknown>
  /** What the ticket is about, e.g. `{ type: 'order', id: '42', label: 'Order #42', url }`. */
  subjectRef?: { type: string, id: string, label: string, url?: string }
  /** Repeating a call with the same key returns the first ticket instead of opening another. */
  idempotencyKey: string
}

export const helpbites = {
  configured: helpbitesConfigured,
  mintToken,
  /** What the browser needs to load the widget. Nothing secret. */
  publicConfig: () => helpbitesConfigured() ? { enabled: true, url: config().url, projectKey: config().projectKey, widget: process.env.HELPBITES_WIDGET !== 'false' } : { enabled: false },
  /** Open a ticket for one of your users, server to server. */
  createTicket: (input: TicketInput) => request<{ conversation: { id: string }, created: boolean }>('/v1/tickets', config().secret, {
    method: 'POST',
    body: JSON.stringify({
      externalId: input.user.objectId, name: input.user.name, email: input.user.email,
      type: input.type || 'support', subject: input.subject, body: input.body, fields: input.fields, subjectRef: input.subjectRef, idempotencyKey: input.idempotencyKey
    })
  }),
  /** Feature flags as evaluated for this user (admins-only flags honour HELPBITES_ADMIN_EMAILS). */
  flagsFor: (user: Parameters<typeof mintToken>[0]) =>
    cache.wrap(`helpbites:flags:${user.objectId}`, 30, async () => (await request<{ flags: Record<string, { enabled: boolean }> }>('/v1/flags', mintToken(user))).flags, { tags: ['helpbites-flags'] })
}
