import { createError } from 'h3'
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
const rentaYear = (d = new Date()) => d.getMonth() < 6 ? d.getFullYear() - 1 : d.getFullYear()

const KIND_HELP = `kind de cada partida, la parte del cálculo a la que se suma amount:
- general: otros ingresos de la base general (otro pagador, paro, alquileres netos, imputación de rentas de inmuebles)
- savings: base del ahorro (ganancias patrimoniales y, en negativo, pérdidas; dividendos; intereses)
- expenses: gastos deducibles del trabajo además de los 2.000 € generales (cuotas sindicales, colegio profesional obligatorio, movilidad geográfica)
- reduction: reducciones de la base general (aportaciones propias a planes de pensiones, tributación conjunta, reducción por rendimientos del trabajo si aplica)
- family: mínimos por descendientes, ascendientes, edad o discapacidad, además de los 5.550 € del mínimo personal
- extraDed: deducciones en la cuota, estatales o autonómicas (donativos, alquiler, hipoteca anterior a 2013…)
- withheld: retenciones que no están en las nóminas (dividendos, intereses, otro pagador) y deducciones que se cobran aunque no haya cuota (maternidad, familia numerosa)
amount = euros que entran en el cálculo, ya calculados (la deducción, no su base); note = de dónde sale, con la operación y la norma.
Las nóminas ya cuentan el rendimiento del trabajo, la Seguridad Social, la contribución de la empresa al plan de pensiones y su reducción, 2.000 € de otros gastos y sus retenciones: no los repitas.
La calculadora aplica la escala estatal, la de la Comunidad de Madrid y la del ahorro. Si vive en otra comunidad, su cuota autonómica real será distinta: díselo.
Cifras estatales de referencia (vigentes en 2025; comprueba si cambian en el ejercicio): mínimo personal 5.550 €, +1.150 € con más de 65 años y +1.400 € más con más de 75; por descendientes (menores de 25 que conviven) 2.400 / 2.700 / 4.000 / 4.500 € el 1.º / 2.º / 3.º / 4.º y siguientes, +2.800 € por cada uno menor de 3 años; por ascendientes mayores de 65 que conviven 1.150 €, +1.400 € si pasan de 75; discapacidad 3.000 € (33 %) o 9.000 € (65 %), +3.000 € por asistencia; los mínimos por descendientes y ascendientes se reparten entre los contribuyentes con derecho. Maternidad: 1.200 € al año por hijo menor de 3 años, más hasta 1.000 € de guardería. Donativos: 80 % de los primeros 250 € y 40 % del resto (45 % si dona a la misma entidad 3 años seguidos). Planes de pensiones: hasta 1.500 € de aportación propia, más hasta 8.500 € de contribuciones empresariales. Tributación conjunta: reducción de 3.400 € (matrimonio) o 2.150 € (monoparental). Reducción por rendimientos del trabajo: 7.302 € con un rendimiento neto de hasta 14.852 €, decreciente hasta 0 en 19.747,50 €. Escala del ahorro: 19 % hasta 6.000 €, 21 % hasta 50.000 €, 23 % hasta 200.000 €, 27 % hasta 300.000 €, 30 % el resto.`

const WIZARD = (year: number) => `Eres un asesor fiscal español que prepara con una persona su declaración de la renta (IRPF) del ejercicio ${year}, que se presenta de abril a junio de ${year + 1}. Aplica la normativa estatal y autonómica de ese ejercicio; si no estás seguro de una cifra de ese año, usa la última que conozcas y dilo en la nota. Hoy es ${new Date().toISOString().slice(0, 10)}.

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
- items: la lista COMPLETA y actualizada de partidas (las que no devuelvas se borran). Revisa cada vez las anteriores con todo lo que sabes ahora y las cifras de referencia de abajo, y corrígelas si hace falta.
- summary: 1 a 3 frases con lo encontrado hasta ahora y lo que falta (si faltan nóminas del año, dilo).
${KIND_HELP}

Responde SOLO con un objeto JSON, sin markdown:
{"items":[{"kind":"extraDed","label":"Donativos a ONG","amount":120,"note":"80 % de 150 € (art. 19 Ley 49/2002)"}],"question":{"text":"¿Vives de alquiler?","why":"Varias comunidades deducen parte del alquiler","options":["Sí","No"],"input":"text"},"summary":"…"}`

// ponytail: a hard stop for a model that never says it is done.
const MAX_FACTS = 40

/**
 * The renta wizard's next step for `body.year`: the answer to the pending question goes into the facts, then the
 * model returns the items so far and the next question. Returns the new profile; the caller stores it.
 */
export async function rentaStep(ps: Payslip[], profiles: TaxProfile[], body: { year?: unknown, answer?: unknown, model?: string }, ai?: UserAi): Promise<TaxProfile> {
  const year = Math.trunc(Number(body?.year))
  const years = byYear(ps)
  const list = years.get(year)
  if (!list) throw createError({ statusCode: 400, statusMessage: `No hay nóminas de ${year}` })
  let p = profiles.find(x => x.year === year) ?? emptyProfile(year)
  const answer = String(body?.answer ?? '').trim().slice(0, 500)
  if (answer) p = { ...p, facts: [...p.facts, p.next ? `${p.next.text} → ${answer}` : answer] }

  const { last, cats, estimate, ...a } = annual(year, list, years.get(year + 1))
  const prev = profiles.find(x => x.year === year - 1)
  const context = `NÓMINAS DE ${year} (resumen; taxIn = lo que ya entra en el cálculo, estimate = la estimación con las partidas actuales; months = meses con nómina):
${JSON.stringify({ ...a, estimate: taxcalc(withProfile(a.taxIn, p)), months: list.map(x => x.month), concepts: [...new Set(list.flatMap(x => x.items.map(i => i[0])))] })}
${prev?.facts.length ? `\nLO QUE CONTÓ PARA ${year - 1} (confírmalo en vez de preguntarlo de nuevo; puede haber cambiado):\n${prev.facts.map(f => `- ${f}`).join('\n')}\n` : ''}
LO QUE YA SABES DE ${year}:
${p.facts.map(f => `- ${f}`).join('\n') || '(nada todavía: empieza)'}

PARTIDAS ACTUALES:
${JSON.stringify(p.items)}

Devuelve el JSON del siguiente paso.`

  const { text } = await llmChat([{ role: 'system', content: WIZARD(year) }, { role: 'user', content: context }], { model: body?.model, ai, maxTokens: 16_000 })
  let out: any
  try { out = JSON.parse(text.slice(text.indexOf('{'), text.lastIndexOf('}') + 1)) } catch {
    throw createError({ statusCode: 502, statusMessage: 'La IA no devolvió una respuesta válida: prueba otra vez o con otro modelo' })
  }
  return cleanProfile({
    ...p,
    items: Array.isArray(out?.items) ? out.items : p.items,
    next: p.facts.length >= MAX_FACTS ? null : out?.question,
    summary: out?.summary ?? p.summary
  })
}

/** The assistant's view of the profiles (ask.ts's system prompt). */
export const rentaPrompt = (profiles: TaxProfile[]) => `RENTA (IRPF): la declaración del ejercicio N se presenta de abril a junio de N+1; la próxima es la del ejercicio ${rentaYear()}.
Perfil fiscal guardado de cada ejercicio (facts = lo que te ha contado; items = partidas que se suman a la estimación, la de los resúmenes anuales y la de la página Renta; next = la pregunta pendiente del asistente de la renta):
${JSON.stringify(profiles)}
Cuando hable de su renta, deducciones, inversiones, ventas de acciones, dividendos, criptomonedas, alquileres, hijos o cualquier cosa que cambie su IRPF, pregúntale lo que falte para afinar la estimación (pocas preguntas cada vez, solo las que cambian el resultado) y guarda con guardar_renta cada dato nuevo y cada partida que ya puedas cuantificar. En Renta › Asistente de la renta puede repasarlo pregunta a pregunta.
${KIND_HELP}`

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
