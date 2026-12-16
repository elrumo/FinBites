import { createError } from 'h3'
import { cleanDashboard } from '../../shared/utils/dashboards'

// AI dashboards (full image): the Parse class `Dashboard`, one object per dashboard, owned like chats (pointer +
// owner-only ACL; the master key is used, so the owner filter is the access control). Lite keeps them in the
// browser instead (app/composables/useDashboards.ts).

const owner = (userId: string) => ({ __type: 'Pointer', className: '_User', objectId: userId })
export const toDashboard = (o: any) => ({ id: o.objectId as string, title: o.title as string, widgets: o.widgets || [], updatedAt: o.updatedAt as string })

/** All of the user's dashboards, widgets included, newest first. */
export async function listDashboards(userId: string) {
  const where = encodeURIComponent(JSON.stringify({ owner: owner(userId) }))
  // ponytail: the latest 100, whole; list titles only and load one at a time if anyone keeps more.
  const { results } = await parseRequest<{ results: any[] }>(`/classes/Dashboard?where=${where}&order=-updatedAt&limit=100`, { master: true })
  return results.map(toDashboard)
}

/** One of the user's dashboards; 404 when it isn't theirs. */
export async function getDashboard(userId: string, id: string) {
  const o = /^[\w-]{1,32}$/.test(id) ? await parseRequest(`/classes/Dashboard/${id}`, { master: true }).catch(() => null) : null
  if (!o || o.owner?.objectId !== userId) throw createError({ statusCode: 404, statusMessage: 'Tablero no encontrado' })
  return toDashboard(o)
}
const own = async (userId: string, id: string) => (await getDashboard(userId, id)).id

/** Create (no `id`) or replace one of the user's dashboards → its id and when it changed. */
export async function saveDashboard(userId: string, body: any): Promise<{ id: string, updatedAt: string }> {
  const d = cleanDashboard(body)
  if (body?.id) {
    const id = await own(userId, String(body.id))
    const { updatedAt } = await parseRequest<{ updatedAt: string }>(`/classes/Dashboard/${id}`, { method: 'PUT', body: d, master: true })
    return { id, updatedAt }
  }
  const { objectId, createdAt } = await parseRequest<{ objectId: string, createdAt: string }>('/classes/Dashboard', {
    body: { ...d, owner: owner(userId), ACL: { [userId]: { read: true, write: true } } }, master: true
  })
  return { id: objectId, updatedAt: createdAt }
}

export async function deleteDashboard(userId: string, id: string) {
  await parseRequest(`/classes/Dashboard/${await own(userId, id)}`, { method: 'DELETE', master: true })
}
