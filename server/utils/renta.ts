import { createError } from 'h3'
import { languageRule, type Lang } from '../../shared/utils/i18n'
import type { Tool, UserAi } from './litellm'

// Renta (shared/utils/renta.ts) on the server: the profiles in the Parse class `TaxProfile`, one per user and year,
// owned like payslips (pointer + owner-only ACL; the master key is used, so the owner filter is the access control).
// Plus the renta wizard's next question (rentaStep) and the assistant's prompt and tool for the same profiles (ask.ts).

const owner = (userId: string) => ({ __type: 'Pointer', className: '_User', objectId: userId })

export async function listProfiles(userId: string): Promise<TaxProfile[]> {
  const where = encodeURIComponent(JSON.stringify({ owner: owner(userId) }))
  const { results } = await parseRequest<{ results: any[] }>(`/classes/TaxProfile?where=${where}&order=updatedAt&limit=200`, { master: true })
  // Two first saves of one year at once can make two objects: the newest wins.
  return [...new Map(results.map(o => [o.year, cleanProfile(o)])).values()].sort((a, b) => a.year - b.year)
}

/** Create or replace the user's profile of its year. */
export async function saveProfile(userId: string, p: TaxProfile): Promise<TaxProfile> {
  const where = encodeURIComponent(JSON.stringify({ owner: owner(userId), year: p.year }))
  const { results } = await parseRequest<{ results: any[] }>(`/classes/TaxProfile?where=${where}&order=-updatedAt&keys=year&limit=1`, { master: true })
  const id = results[0]?.objectId
  if (id) await parseRequest(`/classes/TaxProfile/${id}`, { method: 'PUT', body: p, master: true })
  else await parseRequest('/classes/TaxProfile', { body: { ...p, owner: owner(userId), ACL: { [userId]: { read: true, write: true } } }, master: true })
  return p
}

/** The fiscal year whose return comes next: until June, last year's. */
export const rentaYear = (d = new Date()) => d.getMonth() < 6 ? d.getFullYear() - 1 : d.getFullYear()

/** What each kind of renta item is, for the wizard and the assistant. */
export const RENTA_KINDS_HELP = `kind de cada partida, la parte del cálculo a la que se suma amount:
- general: otros ingresos de la base general (otro pagador, paro, alquileres netos, imputación de rentas de inmuebles)
- savings: base del ahorro (ganancias patrimoniales y, en negativo, pérdidas; dividendos; intereses)
- expenses: gastos deducibles del trabajo además de los 2.000 € generales (cuotas sindicales, colegio profesional obligatorio, movilidad geográfica)
- reduction: reducciones de la base general (aportaciones propias a planes de pensiones, tributación conjunta, reducción por rendimientos del trabajo si aplica)
- family: mínimos por descendientes, ascendientes, edad o discapacidad, además de los 5.550 € del mínimo personal
- extraDed: deducciones en la cuota, estatales o autonómicas (donativos, alquiler, hipoteca anterior a 2013…)
- withheld: retenciones que no están en las nóminas (dividendos, intereses, otro pagador) y deducciones que se cobran aunque no haya cuota (maternidad, familia numerosa)
amount = euros que entran en el cálculo, ya calculados (la deducción, no su base); note = de dónde sale, con la operación y la norma.
Las nóminas ya cuentan el rendimiento del trabajo, la Seguridad Social, la contribución de la empresa al plan de pensiones y su reducción, 2.000 € de otros gastos y sus retenciones: no los repitas.
La calculadora aplica la escala estatal, la de la Comunidad de Madrid y la del ahorro. Si vive en otra comunidad, su cuota autonómica real será distinta: díselo.`

/** The renta wizard's instructions (system prompt) for fiscal year `year`, with that year's rules (lawText). */
export const RENTA_WIZARD_PROMPT = (year: number, today = new Date()) => `Eres un asesor fiscal español que prepara con una persona su declaración de la renta (IRPF) del ejercicio ${year}, que se presenta de abril a junio de ${year + 1}. Usa la NORMATIVA de abajo, sacada de fuentes oficiales, y cita en la nota de cada partida la fuente ([id]) y el artículo; para lo que no esté en ella, tu conocimiento de la normativa de ese ejercicio, diciendo en la nota que no está en las fuentes comprobadas. Hoy es ${today.toISOString().slice(0, 10)}.

Ya conoces sus nóminas de ${year}. Tu trabajo es descubrir, pregunta a pregunta, todo lo que no dicen y cambia el resultado:
- residencia (comunidad autónoma) y situación personal: edad, tributación conjunta, hijos y sus edades, ascendientes a cargo, discapacidad, familia numerosa o monoparental;
- vivienda: alquiler (año del contrato, importe), hipoteca anterior a 2013, otros inmuebles alquilados o vacíos;
- otros ingresos: otro pagador, paro, despido, actividades por cuenta propia;
- ahorro e inversiones: ventas de acciones (también las ESPP o RSU de la empresa), fondos, criptomonedas o inmuebles con su ganancia o pérdida; dividendos, intereses, seguros, y sus retenciones;
- planes de pensiones individuales, donativos, cuotas sindicales o de colegio profesional, movilidad geográfica y las deducciones autonómicas de su comunidad (alquiler, nacimiento, guardería, gastos educativos…).

Reglas:
- Una pregunta cada vez, corta y clara, de lo general a lo concreto. Adapta la siguiente a lo que ya sabes: no preguntes lo que ya consta ni lo que no aplica (sin hijos, nada de guardería). Pide los importes que hagan falta.
- options: 2 a 5 respuestas habituales para elegir con un toque (p. ej. ["Sí", "No"]), o [] si la respuesta es libre. input: "number" si esperas un importe en euros, si no "text".
- Termina (question: null) cuando no quede nada que cambie el resultado, o tras unas 15 preguntas.
- items: la lista COMPLETA y actualizada de partidas (las que no devuelvas se borran). Revisa cada vez las anteriores con todo lo que sabes ahora y las cifras de referencia de abajo, y corrígelas si hace falta. Añade una partida en cuanto sepas que aplica: si solo falta confirmar algún requisito, añádela igual y di en la nota cuál. Comprueba los límites de renta de cada deducción con su base imponible; si no los cumple, no la añadas y dilo en summary.
- summary: 1 a 3 frases con lo encontrado hasta ahora y lo que falta (si faltan nóminas del año, dilo).
${RENTA_KINDS_HELP}

Responde SOLO con un objeto JSON, sin markdown:
{"items":[{"kind":"extraDed","label":"Donativos a ONG","amount":120,"note":"80 % de 150 € (art. 19 Ley 49/2002) [boe-ley49-2002]"}],"question":{"text":"¿Vives de alquiler?","why":"La Comunidad de Madrid deduce parte del alquiler a menores de 40 años","options":["Sí","No"],"input":"text"},"summary":"…"}

${lawText(lawFor(year))}`

// ponytail: a hard stop for a model that never says it is done.
export const RENTA_MAX_FACTS = 40

/**
 * The renta wizard's next step for `body.year`: the answer to the pending question goes into the facts, then the
 * model returns the items so far and the next question. Returns the new profile; the caller stores it.
 */
export async function rentaStep(ps: Payslip[], profiles: TaxProfile[], body: { year?: unknown, answer?: unknown, model?: string }, ai?: UserAi, memories: Memory[] = [], lang: Lang = 'es'): Promise<TaxProfile> {
  const year = Math.trunc(Number(body?.year))
  if (!byYear(ps).has(year)) throw createError({ statusCode: 400, statusMessage: `No hay nóminas de ${year}` })
  let p = profiles.find(x => x.year === year) ?? emptyProfile(year)
  const answer = String(body?.answer ?? '').trim().slice(0, 500)
  if (answer) p = { ...p, facts: [...p.facts, p.next ? `${p.next.text} → ${answer}` : answer] }

  const { text } = await llmChat([{ role: 'system', content: RENTA_WIZARD_PROMPT(year) + languageRule(lang) }, { role: 'user', content: rentaWizardContext(ps, profiles, p, year, memories) }], { model: body?.model, ai, maxTokens: 16_000 })
  let out: any
  try { out = JSON.parse(text.slice(text.indexOf('{'), text.lastIndexOf('}') + 1)) } catch {
    throw createError({ statusCode: 502, statusMessage: 'La IA no devolvió una respuesta válida: prueba otra vez o con otro modelo' })
  }
  return cleanProfile({
    ...p,
    items: Array.isArray(out?.items) ? out.items : p.items,
    next: p.facts.length >= RENTA_MAX_FACTS ? null : out?.question,
    summary: out?.summary ?? p.summary
  })
}

/**
 * The renta wizard's user message for `year`: the year's payslips summed up (with the estimate on profile `p`'s
 * items), the user's memories, what they told for the year before, what they told so far (p.facts, the latest answer
 * included) and the items so far.
 */
export function rentaWizardContext(ps: Payslip[], profiles: TaxProfile[], p: TaxProfile, year: number, memories: Memory[] = []) {
  const years = byYear(ps)
  const list = years.get(year) || []
  const { last, cats, estimate, ...a } = annual(year, list, years.get(year + 1))
  const prev = profiles.find(x => x.year === year - 1)
  return `NÓMINAS DE ${year} (resumen; taxIn = lo que ya entra en el cálculo, estimate = la estimación con las partidas actuales; months = meses con nómina):
${JSON.stringify({ ...a, estimate: taxcalc(withProfile(a.taxIn, p), lawFor(year)), months: list.map(x => x.month), concepts: [...new Set(list.flatMap(x => x.items.map(i => i[0])))] })}
${memoryContext(memories)}${prev?.facts.length ? `\nLO QUE CONTÓ PARA ${year - 1} (confírmalo en vez de preguntarlo de nuevo; puede haber cambiado):\n${prev.facts.map(f => `- ${f}`).join('\n')}\n` : ''}
LO QUE YA SABES DE ${year}:
${p.facts.map(f => `- ${f}`).join('\n') || '(nada todavía: empieza)'}

PARTIDAS ACTUALES:
${JSON.stringify(p.items)}

Devuelve el JSON del siguiente paso.`
}

/**
 * The assistant's renta rules (askPrompt.ts): the same for every question, so they sit in the cached part of the
 * system prompt. The profiles change when guardar_renta saves, so they go apart, after it (rentaProfiles).
 */
export const rentaRules = (today = new Date()) => `RENTA (IRPF): la declaración del ejercicio N se presenta de abril a junio de N+1; la próxima es la del ejercicio ${rentaYear(today)}.
Su perfil fiscal guardado de cada ejercicio está en PERFIL FISCAL, más abajo.
Cuando hable de su renta, deducciones, inversiones, ventas de acciones, dividendos, criptomonedas, alquileres, hijos o cualquier cosa que cambie su IRPF, pregúntale lo que falte para afinar la estimación (pocas preguntas cada vez, solo las que cambian el resultado) y guarda con guardar_renta cada dato nuevo y cada partida que ya puedas cuantificar. En Renta › Asistente de la renta puede repasarlo pregunta a pregunta.
Para cualquier regla o cifra del IRPF (escalas, mínimos, reducciones, deducciones, obligación de declarar…) llama antes a normativa_renta con el ejercicio y básate en ella; lo que no esté ahí, dilo como conocimiento general no comprobado. Cuando la uses, termina la respuesta con una línea «Fuentes:» con el título y el enlace de cada fuente oficial que hayas usado y la fecha en que se comprobaron.
${RENTA_KINDS_HELP}`

/** The saved profiles, as the assistant reads them (see rentaRules). */
export const rentaProfiles = (profiles: TaxProfile[]) => `PERFIL FISCAL de cada ejercicio (facts = lo que te ha contado; items = partidas que se suman a la estimación, la de los resúmenes anuales y la de la página Renta; next = la pregunta pendiente del asistente de la renta):
${JSON.stringify(profiles)}`

/** The assistant's tool to keep what it learns. `save` stores a changed profile (and tells the page). */
export function rentaTool(profiles: TaxProfile[], save: (p: TaxProfile) => Promise<unknown>): Tool {
  const kept = new Map(profiles.map(p => [p.year, p]))
  return {
    name: 'guardar_renta',
    description: 'Guarda en el perfil fiscal de un ejercicio lo que la persona te cuenta que afecta a su declaración de la renta (datos) y las partidas que ya puedas cuantificar. '
      + 'Una partida con la misma etiqueta que otra guardada la sustituye; con amount 0, la quita.',
    parameters: {
      type: 'object',
      properties: {
        ejercicio: { type: 'integer', description: 'Año de los ingresos (la renta de 2026 se presenta en 2027)' },
        datos: { type: 'array', items: { type: 'string' }, description: 'Hechos nuevos, uno por frase, p. ej. "Vive de alquiler en Madrid desde 2022, 950 €/mes"' },
        partidas: {
          type: 'array',
          items: {
            type: 'object',
            properties: { kind: { type: 'string', enum: Object.keys(RENTA_KINDS) }, label: { type: 'string' }, amount: { type: 'number' }, note: { type: 'string' } },
            required: ['kind', 'label', 'amount', 'note']
          }
        }
      },
      required: ['ejercicio']
    },
    async run({ ejercicio, datos, partidas }) {
      const year = Math.trunc(Number(ejercicio))
      const p = mergeProfile(kept.get(year) ?? emptyProfile(year), datos, partidas)
      kept.set(year, p)
      await save(p)
      return { guardado: p }
    }
  }
}

/** The assistant's tool for the official rules of a fiscal year (shared/utils/rentaLaw.ts); the chat shows its sources. */
export const normativaTool: Tool = {
  name: 'normativa_renta',
  description: 'Normativa del IRPF de un ejercicio, Estado y Comunidad de Madrid, sacada de fuentes oficiales (BOE, Agencia Tributaria, Comunidad de Madrid): escalas, mínimos, reducciones y deducciones, cada cifra con su fuente, y la fecha en que se comprobaron. '
    + 'Úsala antes de responder sobre reglas o cifras de la renta.',
  parameters: { type: 'object', properties: { ejercicio: { type: 'integer', description: 'Año de los ingresos (la renta de 2026 se presenta en 2027)' } }, required: ['ejercicio'] },
  async run({ ejercicio }) {
    const year = Math.trunc(Number(ejercicio)) || rentaYear()
    const law = lawFor(year)
    return { ejercicio: year, normativa_de: law.year, comprobada: law.checked, ambito: 'Estado y Comunidad de Madrid', fuentes: law.sources, texto: lawText(law) }
  },
  // `fuentes` is for the page's links: the text ends with the same list.
  forModel: ({ fuentes, ...rest }) => rest
}
