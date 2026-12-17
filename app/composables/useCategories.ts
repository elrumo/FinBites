import { TXN_CATEGORIES, categoryId, type Txn, type UserCategory } from '../../shared/utils/money'

/**
 * The categories a movement may have: the app's own (translated) and the user's (/api/categories), shared by every
 * page. A category the user removed shows by its id until its movements are filed again.
 */
export function useCategories() {
  const { t } = useI18n()
  const { data: own } = useFetch<UserCategory[]>('/api/categories', { key: 'categories', default: () => [] })
  const all = computed(() => [...TXN_CATEGORIES.map(c => ({ ...c, label: t(c.label) })), ...own.value])
  const find = (id?: string) => all.value.find(c => c.id === id)
  const label = (id?: string) => !id || id === '-' ? t('Sin categoría') : find(id)?.label || id
  /** For a USelect or a menu: '-' is no category (their items can't have '' as a value). */
  const items = computed(() => [{ value: '-', label: t('Sin categoría'), icon: 'i-lucide-circle-dashed' }, ...all.value.map(c => ({ value: c.id, label: c.label, icon: c.icon }))])
  /** A movement's secondary categories, but its main one. */
  const secondary = (x: Pick<Txn, 'category' | 'subcategories'>) => (x.subcategories ?? []).filter(s => s !== x.category)
  /** A movement's categories in a line: «Suscripciones › Tech, Software». */
  const line = (x: Pick<Txn, 'category' | 'subcategories'>) => [label(x.category), ...secondary(x).length ? [secondary(x).map(label).join(', ')] : []].join(' › ')
  /** Adds one (the server keeps the whole list) → it, or the app's own of that name. */
  async function create(name: string, icon?: string) {
    own.value = await $fetch<UserCategory[]>('/api/categories', { method: 'PUT', body: [...own.value.map(c => ({ label: c.label, icon: c.icon })), { label: name, icon }] })
    return find(categoryId(name))
  }
  return { own, all, find, label, items, secondary, line, create }
}
