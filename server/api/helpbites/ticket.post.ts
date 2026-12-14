import { randomUUID } from 'node:crypto'

// File a support ticket for the signed-in user from your own UI (a "report a
// problem" form, say), instead of opening the chat widget.
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  await rateLimit(`hb-ticket:${user.objectId}`, 5, 600)
  const body = await readBody<{ subject?: string, body?: string, type?: string, fields?: Record<string, unknown> }>(event).catch(() => ({} as any))
  const subject = String(body?.subject || '').trim().slice(0, 200)
  const text = String(body?.body || '').trim().slice(0, 10_000)
  if (!text) throw createError({ statusCode: 400, statusMessage: 'Describe the problem' })

  // The browser may send an Idempotency-Key so a double click opens one ticket.
  const idempotencyKey = (getHeader(event, 'idempotency-key') || randomUUID()).slice(0, 120)
  const { conversation, created } = await helpbites.createTicket({ user, subject: subject || 'Support request', body: text, type: body.type, fields: body.fields, idempotencyKey })
  return { id: conversation.id, created }
})
