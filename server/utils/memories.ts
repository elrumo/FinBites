import type { Tool } from './litellm'

// Memories (shared/utils/memories.ts) on the server: the account's list on its Parse user (field `memories`, like the
// cards), the assistant's view of them (memoryRules, memoryList) and its tool to keep what it learns (memoryTool, ask.ts).

export async function readMemories(userId: string): Promise<Memory[]> {
  const u = await parseRequest(`/users/${userId}`, { master: true })
  return cleanMemories(u?.memories)
}

/** Replace the whole list (the page's edits) → as stored. */
export async function saveMemories(userId: string, memories: unknown): Promise<Memory[]> {
  const ms = cleanMemories(memories)
  await parseRequest(`/users/${userId}`, { method: 'PUT', master: true, body: { memories: ms } })
  return ms
}

/** One change on the list as stored now, so an edit made on the page during an answer isn't lost. */
export const changeMemories = async (userId: string, c: MemoryChange) => saveMemories(userId, mergeMemory(await readMemories(userId), c))

/** The memories for a prompt: what the model needs, without what it doesn't (one date, no empty fields). */
const forPrompt = (ms: Memory[]) => JSON.stringify(ms.map(({ updatedAt, ...m }) => ({ ...m, date: updatedAt.slice(0, 10) })))

/**
 * How the assistant uses the memories (askPrompt.ts): the same for every question, so they sit in the cached part of
 * the system prompt. The list changes when guardar_memoria saves, so it goes apart, after it (memoryList).
 */
export const memoryRules = () => `MEMORIA: lo que sabes de la persona además de sus nóminas, de otras conversaciones o porque lo escribió en Resumen › Memoria, está en MEMORIA, más abajo.
Tenlo en cuenta en cada respuesta, sin repetirlo si no viene al caso. Cuando te cuente algo duradero que sirva en otras conversaciones (condiciones de su empresa como el descuento del plan ESPP, bonus o beneficios; su situación personal o familiar; sus objetivos; cómo prefiere las respuestas), guárdalo con guardar_memoria, un dato por llamada; si cambia uno guardado, corrígelo con su id en vez de añadir otro. No guardes lo que ya dicen las nóminas, lo que solo cuenta para la renta de un ejercicio (eso va con guardar_renta) ni contraseñas, números de cuenta o documentos de identidad. Si pregunta qué recuerdas, díselo: puede verlo y cambiarlo en Resumen › Memoria.`

/** The memories, as the assistant reads them (see memoryRules). */
export const memoryList = (ms: Memory[]) => `MEMORIA (key y value: un dato que la app usa en sus cifras):
${ms.length ? forPrompt(ms) : '(nada todavía)'}`

/** What the renta wizard reads of the memories (renta.ts rentaWizardContext): nothing when there are none. */
export const memoryContext = (ms: Memory[]) => ms.length ? `\nLO QUE SABES DE LA PERSONA (su memoria en la app; no lo preguntes de nuevo, confírmalo si puede haber cambiado):\n${ms.map(m => `- ${m.text}`).join('\n')}\n` : ''

/** The assistant's tool to keep what it learns. `apply` stores one change → the whole list (and tells the page). */
export function memoryTool(apply: (c: MemoryChange) => Promise<Memory[]>): Tool {
  return {
    name: 'guardar_memoria',
    description: 'Guarda en la memoria de la persona un dato duradero que te cuenta, para tenerlo en cuenta en otras conversaciones y en el resto de la app. '
      + 'Con el id de uno guardado, lo corrige o (borrar: true) lo quita.',
    parameters: {
      type: 'object',
      properties: {
        texto: { type: 'string', description: 'El dato, en una frase, p. ej. "Su plan ESPP compra las acciones con un 15 % de descuento"' },
        id: { type: 'string', description: 'El id de un dato guardado, para corregirlo o quitarlo' },
        clave: { type: 'string', enum: Object.keys(MEMORY_KEYS), description: `Solo si el dato es uno que la app usa en sus cifras: ${Object.entries(MEMORY_KEYS).map(([k, v]) => `${k} = ${v}`).join('; ')}` },
        valor: { type: 'number', description: 'El número de la clave, p. ej. 15 para un 15 %' },
        borrar: { type: 'boolean', description: 'true para quitar el dato con ese id' }
      }
    },
    async run({ texto, id, clave, valor, borrar }) {
      const c: MemoryChange = { id: id ? String(id) : undefined, text: texto, key: clave, value: valor === undefined ? undefined : Number(valor), remove: borrar === true }
      if (c.remove && !c.id) return { error: 'Falta el id del dato que quitar' }
      if (!c.remove && !String(texto ?? '').trim() && !c.id && valor === undefined) return { error: 'Falta el texto del dato' }
      const ms = await apply(c)
      return c.remove ? { borrado: c.id } : { guardado: ms.find(m => m.id === c.id) ?? ms.find(m => c.key && m.key === c.key) ?? ms.at(-1) }
    }
  }
}
