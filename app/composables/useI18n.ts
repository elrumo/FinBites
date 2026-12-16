import { ca as uiCa, en as uiEn, es as uiEs, eu as uiEu, gl as uiGl } from '@nuxt/ui/locale'
import ca from '~/locales/ca.json'
import en from '~/locales/en.json'
import es from '~/locales/es.json'
import eu from '~/locales/eu.json'
import gl from '~/locales/gl.json'
import oc from '~/locales/oc.json'
import uiOc from '~/locales/ui-oc'

// Spanish is the source: its strings are the keys (as in the Apple app's String Catalog), so es.json only holds
// plural forms and keys split by context (`Valor|bolsa`). A key missing from a language shows in Spanish.
// Plurals: the message is an object of Intl.PluralRules categories and `t` picks one by `params.n`.
// LANGUAGES, Lang and pickLang: shared/utils/i18n.ts (the server reads the language too, for the AI).
type Message = string | Record<string, string>
const MESSAGES: Record<Lang, Record<string, Message>> = { es, ca, eu, gl, oc, en }
export const UI_LOCALES = { es: uiEs, ca: uiCa, eu: uiEu, gl: uiGl, oc: uiOc, en: uiEn }
const SHORT_MONTHS = ['Ene', 'Feb', 'Mar', 'Abr', 'May', 'Jun', 'Jul', 'Ago', 'Sep', 'Oct', 'Nov', 'Dic']

export function translate(lang: Lang, key: string, params?: Record<string, string | number>): string {
  let m = MESSAGES[lang][key] ?? MESSAGES.es[key] ?? key
  if (typeof m !== 'string') {
    const n = Number(params?.n)
    // ICU has no plural rules for Occitan (everything is `other`): 1 is singular, as in Catalan.
    const cat = lang === 'oc' ? (n === 1 ? 'one' : 'other') : new Intl.PluralRules(lang).select(n)
    m = m[cat] ?? m.other ?? key
  }
  return params ? m.replace(/\{(\w+)\}/g, (s, k: string) => k in params ? String(params[k]) : s) : m
}

export function useI18n() {
  // A language picked in the preferences; none follows the browser. A cookie, so the server renders in it too.
  const picked = useCookie<Lang | null>('lang', { default: () => null, maxAge: 60 * 60 * 24 * 365 })
  const lang = useState<Lang>('lang', () => picked.value && picked.value in LANGUAGES
    ? picked.value
    : pickLang(import.meta.server ? (useRequestHeaders(['accept-language'])['accept-language'] ?? '').split(',') : navigator.languages))
  const t = (key: string, params?: Record<string, string | number>) => translate(lang.value, key, params)
  const month = (m: number) => t(MONTHS[m - 1]!)
  const shortMonth = (m: number) => t(SHORT_MONTHS[m - 1]!)
  const period = (p: { month: number, year: number }) => t('{month} {year}', { month: month(p.month), year: p.year })
  // Dates are numeric, as in Spain, in every language but English (British): browsers often lack Basque, Galician
  // and Occitan date names while the server has them, so a server-rendered date would change on hydration.
  const dateLocale = lang.value === 'en' ? 'en-GB' : 'es-ES'
  // "16 dic 2026" with the app's own month names.
  const shortDate = (iso: string | number | Date) => {
    const d = new Date(iso)
    const m = shortMonth(d.getMonth() + 1)
    return `${d.getDate()} ${lang.value === 'en' ? m : m.toLowerCase()} ${d.getFullYear()}`
  }
  // Reloads, so labels a setup builds once (tab lists, menus) come out in the new language too.
  const setLang = async (code: Lang | null) => {
    picked.value = code
    await nextTick()
    reloadNuxtApp({ force: true })
  }
  return { lang, picked, t, month, shortMonth, period, dateLocale, shortDate, setLang }
}
