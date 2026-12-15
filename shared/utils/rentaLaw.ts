// The IRPF rules the renta estimate, the renta wizard and the assistant use, taken from official sources: each fiscal
// year's scales and minimums (what the calculator applies) and the other rules as text for the AIs, every one with
// its source. `checked` is when they were last compared with those sources; the Renta page and the assistant show it.
// Only the state and the Comunidad de Madrid so far. A new year: copy the last entry, check every figure, change
// `year` and `checked`.

export type Scale = [limit: number, rate: number][]
export type LawSource = { id: string, title: string, publisher: string, url: string, updated: string }
export type LawRule = { topic: string, text: string, source: string, ref: string }
export type RentaLaw = {
  /** The fiscal year these figures are for. */
  year: number
  checked: string
  sources: LawSource[]
  /** General scales, state and Madrid, and each half of the savings scale. [upper limit, rate], Infinity last. */
  state: Scale
  madrid: Scale
  savings: Scale
  /** Personal minimum, state and Madrid. */
  minimum: { state: number, madrid: number }
  rules: LawRule[]
}

export const LAWS: RentaLaw[] = [
  // FILLED BY RESEARCH
]

/** The rules for a fiscal year: its own entry, else the closest one before it, else the first. */
export const lawFor = (year: number) => LAWS.findLast(l => l.year <= year) ?? LAWS[0]!

const pct = (r: number) => `${(r * 100).toLocaleString('es-ES', { maximumFractionDigits: 2 })} %`
const scaleText = (s: Scale) => s.map(([limit, rate], i) => `${pct(rate)} ${Number.isFinite(limit) ? `hasta ${limit.toLocaleString('es-ES')} €` : 'el resto'}`).join(', ')

/** The rules as text for a model's prompt, each with its source, and the sources with their links. */
export function lawText(l: RentaLaw) {
  return `NORMATIVA IRPF DEL EJERCICIO ${l.year} (Estado y Comunidad de Madrid; cifras comprobadas el ${l.checked} en fuentes oficiales; cítalas por su título y enlace):
- Escala general estatal: ${scaleText(l.state)} [${l.sources[0]?.id}]
- Escala general de la Comunidad de Madrid: ${scaleText(l.madrid)}
- Escala del ahorro (cada mitad, estatal y autonómica): ${scaleText(l.savings)}
- Mínimo personal: ${l.minimum.state.toLocaleString('es-ES')} € estatal, ${l.minimum.madrid.toLocaleString('es-ES')} € en Madrid
${l.rules.map(r => `- ${r.topic}: ${r.text} (${r.ref}) [${r.source}]`).join('\n')}
FUENTES:
${l.sources.map(s => `[${s.id}] ${s.title} · ${s.publisher} · ${s.url} (actualizada ${s.updated})`).join('\n')}`
}
