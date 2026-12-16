// The app's languages (docs/I18N.md), for the web app (useI18n) and for the server, which tells the AI which one to
// write in. Each in its own name; Spanish is the source.
export const LANGUAGES = { es: 'Español', ca: 'Català', eu: 'Euskara', gl: 'Galego', oc: 'Occitan', en: 'English' } as const
export type Lang = keyof typeof LANGUAGES

// The first of the person's languages the app has, in their order: `ca-ES-valencia` → ca, `oc-aranes` → oc.
// None of them: Spanish, the app's own language (the Apple app falls back to it too).
export const pickLang = (prefs: readonly string[]): Lang =>
  (prefs.map(p => p.trim().split(/[-_;]/)[0]!.toLowerCase()).find(c => c in LANGUAGES) as Lang | undefined) ?? 'es'

// A request's language: the one picked in the web app's preferences (`lang` cookie), else its Accept-Language (the
// browser's, or the Apple app's own language, which it sends).
export const langOf = (cookie: string | undefined, acceptLanguage: string | undefined): Lang =>
  cookie && cookie in LANGUAGES ? cookie as Lang : pickLang((acceptLanguage ?? '').split(','))

const NAMES: Record<Lang, string> = { es: 'español', ca: 'catalán', eu: 'euskera', gl: 'gallego', oc: 'aranés (el occitano del Valle de Arán)', en: 'inglés (británico)' }

/**
 * What the prompts add so the AI writes in the person's language: nothing in Spanish, the prompts' own. Appended to
 * the assistant's, the cards' and the renta wizard's system prompts, here and in the Apple app (prompts.json).
 */
export const languageRule = (lang: Lang) => lang === 'es'
  ? ''
  : `\n\nIDIOMA: la persona usa la app en ${NAMES[lang]}. Escribe en ${NAMES[lang]} todo lo que vaya a leer (respuestas, títulos, textos, preguntas y opciones), aunque estas instrucciones y los datos estén en español; si te escribe en otro idioma, contéstale en el suyo. Los conceptos de las nóminas, los nombres de leyes y modelos de Hacienda, el código y los nombres de funciones y campos de las fórmulas se quedan como están.`
