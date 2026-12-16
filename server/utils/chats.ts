import { createError } from 'h3'

// The assistant's conversations (full image): the Parse class `Chat`, one object per conversation, owned like
// payslips (pointer + owner-only ACL; the master key is used, so the owner filter is the access control).
// Lite keeps them in the browser instead (app/composables/useChats.ts).

/**
 * An attachment, as the page reads it (useChats readAttachment): an image as a data: URL (scaled down there), or a
 * document's text (PDFs read in the browser, text files as they are). Stored inside the conversation.
 */
export type ChatFile = { name: string, type: string, url?: string, text?: string }
export type ChatTurn = { role: 'user' | 'assistant', content: string, files?: ChatFile[], steps?: unknown[] }
/** An answer's steps (its context, reasoning and tool calls, shown above it) when they're small enough to keep. */
const cleanSteps = (v: unknown) => {
  const json = Array.isArray(v) ? JSON.stringify(v.slice(0, 40)) : ''
  return json && json.length <= 60_000 ? JSON.parse(json) as unknown[] : undefined
}
const owner = (userId: string) => ({ __type: 'Pointer', className: '_User', objectId: userId })

/** A turn's attachments, safe to store and send: at most 10, images (data: URLs under ~3.7 MB) or text (50k characters). */
export function cleanFiles(files: unknown): ChatFile[] {
  return (Array.isArray(files) ? files : []).slice(0, 10).flatMap((f: any): ChatFile[] => {
    const name = String(f?.name || 'archivo').slice(0, 200)
    const type = String(f?.type || '').slice(0, 100)
    if (typeof f?.url === 'string' && /^data:image\/(png|jpeg|webp|gif);base64,/.test(f.url) && f.url.length <= 5_000_000) return [{ name, type, url: f.url }]
    if (typeof f?.text === 'string') return [{ name, type, text: f.text.slice(0, 50_000) }]
    return []
  })
}

/**
 * What the model gets for a turn: its text with the documents' text after it, and its images as image parts.
 * Attachments of older questions come by name only (shared/utils/chat.ts recentFiles): the model is told so.
 */
export function withFiles(text: string, files: unknown): ChatMessage['content'] {
  const fs = cleanFiles(files)
  const old = (Array.isArray(files) ? files : []).slice(0, 10)
    .filter((f: any) => f?.name && f.url === undefined && f.text === undefined).map((f: any) => String(f.name).slice(0, 200))
  const all = [
    text,
    ...fs.filter(f => f.text !== undefined).map(f => `[Adjunto: ${f.name}]\n${f.text}`),
    ...old.map(name => `[Adjunto de una pregunta anterior, que ya no se envía: ${name}. Si lo necesitas, pide que lo vuelva a adjuntar]`)
  ].filter(Boolean).join('\n\n')
  const images = fs.filter(f => f.url)
  return images.length ? [{ type: 'text', text: all || '(imagen adjunta)' }, ...images.map(f => ({ type: 'image' as const, url: f.url! }))] : all
}

/** A conversation as the page sent it, safe to store: user and assistant turns only, bounded in count and size. */
export function cleanChat(body: any) {
  // ponytail: images live inside the conversation, under MongoDB's 16 MB per object; move them to Parse files if chats outgrow it.
  const messages = (Array.isArray(body?.messages) ? body.messages : [])
    .filter((m: any) => (m?.role === 'user' || m?.role === 'assistant') && typeof m.content === 'string')
    .slice(-200)
    .map((m: any) => {
      const files = cleanFiles(m.files)
      const steps = m.role === 'assistant' ? cleanSteps(m.steps) : undefined
      return { role: m.role, content: m.content.slice(0, 20_000), ...(files.length && { files }), ...(steps && { steps }) } as ChatTurn
    })
  if (!messages.length) throw createError({ statusCode: 400, statusMessage: 'La conversación está vacía' })
  if (JSON.stringify(messages).length > 12_000_000) throw createError({ statusCode: 413, statusMessage: 'La conversación es demasiado grande: empieza una nueva' })
  return { title: String(body?.title || messages[0]!.content || messages[0]!.files?.[0]?.name || 'Conversación').slice(0, 100), messages }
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

/** Create (no `id`) or replace one of the user's conversations → its id and when it changed. */
export async function saveChat(userId: string, body: any): Promise<{ id: string, updatedAt: string }> {
  const chat = cleanChat(body)
  if (body?.id) {
    const { id } = await getChat(userId, String(body.id))
    const { updatedAt } = await parseRequest<{ updatedAt: string }>(`/classes/Chat/${id}`, { method: 'PUT', body: chat, master: true })
    return { id, updatedAt }
  }
  const { objectId, createdAt } = await parseRequest<{ objectId: string, createdAt: string }>('/classes/Chat', {
    body: { ...chat, owner: owner(userId), ACL: { [userId]: { read: true, write: true } } }, master: true
  })
  return { id: objectId, updatedAt: createdAt }
}

export async function deleteChat(userId: string, id: string) {
  await getChat(userId, id)
  await parseRequest(`/classes/Chat/${id}`, { method: 'DELETE', master: true })
}
