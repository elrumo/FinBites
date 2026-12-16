// The privacy policy and terms, as published in HelpBites (project FinBites, public API: no key, no sign-in). This
// server fetches them, so the browser never talks to a third party, and keeps each for 10 minutes; if HelpBites is
// down it keeps serving the last copy. Drafts aren't public: until a document is published this answers 404.
const PROJECT = 'pk_3a053991e0197609803e5b62'
const SLUG = /^(privacy|terms)(-[a-z]{2})?$/
const TTL = 10 * 60_000

type Doc = { title: string, tldr: string, effectiveDate: string, version: number, locale: string, markdown: string, translations: { locale: string, slug: string }[] }
const memo = new Map<string, { at: number, doc: Doc | null }>()

const read = (d: any): Doc => ({
  title: String(d.title || ''), tldr: String(d.tldr || ''), effectiveDate: String(d.effectiveDate || ''), version: Number(d.version) || 0,
  locale: String(d.locale || 'es'), markdown: String(d.markdown || ''),
  translations: (d.translations || []).map((t: any) => ({ locale: String(t.locale), slug: String(t.path || '').split('/').pop() || '' }))
})

export default defineEventHandler(async (event) => {
  const slug = getRouterParam(event, 'slug') || ''
  if (!SLUG.test(slug)) throw createError({ statusCode: 404, statusMessage: 'No existe' })
  let hit = memo.get(slug)
  if (!hit || Date.now() - hit.at > TTL) {
    const res = await fetch(`https://helpbites.app/v1/legal/${PROJECT}/${slug}`, { signal: AbortSignal.timeout(10_000) }).catch(() => null)
    if (res?.ok || res?.status === 404) memo.set(slug, hit = { at: Date.now(), doc: res.ok ? read((await res.json()).document) : null })
    else if (!hit) throw createError({ statusCode: 502, statusMessage: 'No se pudo cargar el documento: inténtalo en un rato' })
  }
  if (!hit.doc) throw createError({ statusCode: 404, statusMessage: 'Este documento aún no está publicado' })
  return hit.doc
})
