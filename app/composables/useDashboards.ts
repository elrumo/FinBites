// AI dashboards (pages/tableros.vue): the account's, in Parse (/api/dashboards), or (lite) this browser's, in localStorage.
import type { Dashboard } from '#shared/utils/dashboards'

const KEY = 'fb:dashboards' // newest first
const stored = (): Dashboard[] => {
  try { return JSON.parse(localStorage.getItem(KEY) || '[]') } catch { return [] }
}

/** `list` (shared, newest first, widgets included) and `save` (→ its id; a new one has none yet) and `remove`. */
export function useDashboards() {
  if (useRuntimeConfig().public.lite) {
    const list = useState<Dashboard[]>('dashboards', stored)
    const write = (ds: Dashboard[]) => {
      localStorage.setItem(KEY, JSON.stringify(ds))
      list.value = ds
    }
    return {
      list,
      async save(d: Dashboard) {
        const saved = { ...cleanDashboard(d), id: d.id || newId(), updatedAt: new Date().toISOString() }
        write([saved, ...stored().filter(x => x.id !== saved.id)])
        return saved.id
      },
      remove: async (id: string) => write(stored().filter(d => d.id !== id))
    }
  }
  // Deep: the page edits a dashboard in place, then saves it.
  const { data: list } = useFetch<Dashboard[]>('/api/dashboards', { key: 'dashboards', default: () => [], deep: true })
  return {
    list,
    async save(d: Dashboard) {
      const { id } = await $fetch<{ id: string }>('/api/dashboards', { method: 'POST', body: d })
      list.value = [{ ...d, id, updatedAt: new Date().toISOString() }, ...list.value.filter(x => x.id !== id)]
      return id
    },
    async remove(id: string) {
      await $fetch(`/api/dashboards/${encodeURIComponent(id)}`, { method: 'DELETE' })
      list.value = list.value.filter(d => d.id !== id)
    }
  }
}
