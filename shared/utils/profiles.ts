// Payee profiles: who a payee is, beyond what the bank writes ("SQRUPS CIUDAD LINEAL"). One per payee key (payeeKey,
// shared/utils/analysis.ts): a clean name (the AI's, or the user's), a business or a person, a business's website (its
// logo, from logo.dev) and a person's contact (their name and photo, from the device's contacts). A payee's page gathers
// every payee with the same contact or website (profileKeys).

export type PayeeKind = 'business' | 'person'
export type PayeeProfile = {
  key: string, name: string, kind: PayeeKind
  /** A business's website, for its logo: "mercadona.es". */
  domain?: string
  /** A person's photo, from their contact: a small JPEG or PNG data URL. */
  photo?: string
  /** The contact the user matched: their name as in the contacts. */
  contact?: string
  /** The AI named it, or the user did (then the AI never changes it). */
  source: 'ai' | 'user'
  /** The user's categories for it: the first its main one, the rest secondary (category ids). */
  categories?: string[]
  /** Its movements get `categories`, past and to come (shared/utils/analysis.ts merchantCategories). */
  applyAll?: boolean
}
/** What the user changes: null takes a field away; reset goes back to what the bank writes. */
export type PayeeEdit = { name?: string, kind?: PayeeKind, domain?: string | null, photo?: string | null, contact?: string | null, categories?: string[] | null, applyAll?: boolean, reset?: boolean }

const text = (x: unknown, max: number) => typeof x === 'string' && x.trim() ? x.trim().replace(/\s+/g, ' ').slice(0, max) : undefined
/** Category ids, each once, up to 10; none → undefined. */
const categoryIds = (x: unknown) => {
  const ids = Array.isArray(x) ? [...new Set(x.map(s => String(s).trim().toLowerCase()))].filter(s => /^[a-z0-9-]{1,40}$/.test(s)).slice(0, 10) : []
  return ids.length ? ids : undefined
}

/** "https://www.Mercadona.es/tienda" → "mercadona.es"; anything that isn't a domain → undefined. */
export function cleanDomain(x: unknown) {
  const d = String(x ?? '').trim().toLowerCase().replace(/^[a-z]+:\/\//, '').replace(/^www\./, '').split(/[/?#:\s]/)[0] ?? ''
  return d.length <= 100 && /^[a-z0-9](?:[a-z0-9-]*[a-z0-9])?(?:\.[a-z0-9](?:[a-z0-9-]*[a-z0-9])?)+$/.test(d) ? d : undefined
}

const PHOTO = /^data:image\/(?:jpeg|png);base64,[A-Za-z0-9+/]+=*$/
/** A photo as the apps send it: a data URL of at most 60 KB. */
export const cleanPhoto = (x: unknown) => typeof x === 'string' && x.length <= 60_000 && PHOTO.test(x) ? x : undefined

/** A stored profile, or undefined when it has no key or name. */
export function cleanPayeeProfile(x: any): PayeeProfile | undefined {
  const key = text(x?.key, 120), name = text(x?.name, 80)
  if (!key || !name) return undefined
  const domain = cleanDomain(x.domain), photo = cleanPhoto(x.photo), contact = text(x.contact, 80), categories = categoryIds(x.categories)
  return { key, name, kind: x.kind === 'person' ? 'person' : 'business', ...(domain && { domain }), ...(photo && { photo }), ...(contact && { contact }), source: x.source === 'user' ? 'user' : 'ai', ...(categories && { categories }), ...(categories && x.applyAll === true && { applyAll: true }) }
}

/** What an app sends to change one. */
export function cleanPayeeEdit(x: any): PayeeEdit {
  if (x?.reset === true) return { reset: true }
  const out: PayeeEdit = {}
  const name = text(x?.name, 80)
  if (name) out.name = name
  if (x?.kind === 'business' || x?.kind === 'person') out.kind = x.kind
  if (x?.domain === null || x?.domain === '') out.domain = null
  else if (cleanDomain(x?.domain)) out.domain = cleanDomain(x.domain)
  if (x?.photo === null) out.photo = null
  else if (cleanPhoto(x?.photo)) out.photo = cleanPhoto(x.photo)
  if (x?.contact === null) out.contact = null
  else if (text(x?.contact, 80)) out.contact = text(x.contact, 80)
  if (x?.categories !== undefined) out.categories = categoryIds(x.categories) ?? null
  if (typeof x?.applyAll === 'boolean') out.applyAll = x.applyAll
  return out
}

/** The profile an edit leaves (`base`: the one there is, or the payee as the bank writes it). Unlinking a contact takes its photo too. */
export function applyPayeeEdit(base: PayeeProfile, e: PayeeEdit): PayeeProfile {
  const p: PayeeProfile = { ...base, source: 'user' }
  if (e.name) p.name = e.name
  if (e.kind) p.kind = e.kind
  for (const f of ['domain', 'photo', 'contact'] as const) {
    if (e[f] === null) delete p[f]
    else if (e[f]) p[f] = e[f]!
  }
  if (e.contact === null && e.photo === undefined) delete p.photo
  if (e.categories === null) delete p.categories
  else if (e.categories) p.categories = e.categories
  if (e.applyAll !== undefined) p.applyAll = e.applyAll
  if (!p.categories || !p.applyAll) delete p.applyAll
  return p
}

/** The payee keys a page shows: this one and every one with its contact (a person) or website (a business). */
export function profileKeys(ps: PayeeProfile[], key: string) {
  const p = ps.find(x => x.key === key)
  const same = (x: PayeeProfile) => p && (p.contact ? x.contact?.toLowerCase() === p.contact.toLowerCase() : !!p.domain && x.domain === p.domain && x.kind === p.kind)
  return [key, ...ps.filter(x => x.key !== key && same(x)).map(x => x.key)]
}

/** `text` without the words of the user's own name (3 letters or more, any case or accents): what may go to a web search. */
export function withoutName(text: string, name: string) {
  const plain = (s: string) => s.normalize('NFD').replace(/[\u0300-\u036f]/g, '')
  const words = plain(name).toLowerCase().split(/[^a-z0-9]+/).filter(w => w.length > 2)
  return words.length ? plain(text).replace(new RegExp(`\\b(?:${words.join('|')})\\b`, 'gi'), '#') : text
}

/** What the AI found on the web about a payee: who it is, what it does, and one of the user's category ids. */
export type WebLookup = { name: string, kind: 'business', domain?: string, about?: string, category?: string }

/**
 * The AI's answer after searching the web (a JSON object, maybe in a code fence or after some words) → what it found,
 * or undefined: a person (never looked up), nothing found, or not JSON. Its text came from web pages, so only these
 * fields go through, short, and a category only when it's one of `categories`.
 */
export function readWebLookup(answer: string, categories: Set<string>): WebLookup | undefined {
  const end = answer.lastIndexOf('}')
  let x: any
  for (let i = answer.indexOf('{'); i >= 0 && i < end && !x; i = answer.indexOf('{', i + 1)) {
    try { x = JSON.parse(answer.slice(i, end + 1)) } catch { /* not where the object starts */ }
  }
  const name = text(x?.name, 80)
  if (!name || x.kind === 'person') return undefined
  const domain = cleanDomain(x.domain), about = text(x.about, 140), category = typeof x.category === 'string' && categories.has(x.category) ? x.category : undefined
  return { name, kind: 'business', ...(domain && { domain }), ...(about && { about }), ...(category && { category }) }
}

/** A logo from logo.dev's CDN (its publishable key): PNG, 2×, and a 404 rather than a made-up monogram. */
export const logoUrl = (domain: string, token: string, size = 64) =>
  `https://img.logo.dev/${encodeURIComponent(domain)}?token=${encodeURIComponent(token)}&size=${size}&format=png&retina=true&fallback=404`

/** Initials for an avatar without a picture: "Juan Pérez García" → "JP", "Mercadona" → "ME". */
export function payeeInitials(name: string) {
  const words = name.replace(/[^\p{L}\p{N} ]+/gu, ' ').split(/\s+/).filter(Boolean)
  return (words.length > 1 ? words[0]![0]! + words[1]![0]! : (words[0] ?? '?').slice(0, 2)).toUpperCase()
}
