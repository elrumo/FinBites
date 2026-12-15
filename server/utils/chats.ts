import { createError } from 'h3'

// The assistant's conversations (full image): the Parse class `Chat`, one object per conversation, owned like
// payslips (pointer + owner-only ACL; the master key is used, so the owner filter is the access control).
// Lite keeps them in the browser instead (app/composables/useChats.ts).

export type ChatTurn = { role: 'user' | 'assistant', content: string }
const owner = (userId: string) => ({ __type: 'Pointer', className: '_User', objectId: userId })

/** A conversation as the page sent it, safe to store: user and assistant turns only, bounded in count and size. */
export function cleanChat(body: any) {
  // ponytail: keeps the last 200 turns (~4 MB at most, under MongoDB's 16 MB per object); split long chats if anyone gets there.
  const messages = (Array.isArray(body?.messages) ? body.messages : [])
    .filter((m: any) => (m?.role === 'user' || m?.role === 'assistant') && typeof m.content === 'string')
    .slice(-200)
    .map((m: any) => ({ role: m.role, content: m.content.slice(0, 20_000) }) as ChatTurn)
  if (!messages.length) throw createError({ statusCode: 400, statusMessage: 'La conversación está vacía' })
  return { title: String(body?.title || messages[0]!.content).slice(0, 100), messages }
}

/** Newest first, without their messages. */
export async function listChats(userId: string) {
  const where = encodeURIComponent(JSON.stringify({ owner: owner(userId) }))
  // ponytail: the latest 1000; page if anyone keeps more.
  const { results } = await parseRequest<{ results: any[] }>(`/classes/Chat?where=${where}&keys=title&order=-updatedAt&limit=1000`, { master: true })
  return results.map(o => ({ id: o.objectId as string, title: o.title as string, updatedAt: o.updatedAt as string }))
}

export async function getChat(userId: string, id: string) {
  const o = /^[\w-]{1,32}$/.test(id) ? await parseRequest(`/classes/Chat/${id}`, { master: true }).catch(() => null) : null
  if (!o || o.owner?.objectId !== userId) throw createError({ statusCode: 404, statusMessage: 'Conversación no encontrada' })
  return { id: o.objectId as string, title: o.title as string, messages: (o.messages || []) as ChatTurn[], updatedAt: o.updatedAt as string }
}

/** Create (no `id`) or replace one of the user's conversations → its id. */
export async function saveChat(userId: string, body: any) {
  const chat = cleanChat(body)
  if (body?.id) {
    const { id } = await getChat(userId, String(body.id))
    await parseRequest(`/classes/Chat/${id}`, { method: 'PUT', body: chat, master: true })
    return { id }
  }
  const { objectId } = await parseRequest<{ objectId: string }>('/classes/Chat', {
    body: { ...chat, owner: owner(userId), ACL: { [userId]: { read: true, write: true } } }, master: true
  })
  return { id: objectId }
}

export async function deleteChat(userId: string, id: string) {
  await getChat(userId, id)
  await parseRequest(`/classes/Chat/${id}`, { method: 'DELETE', master: true })
}
