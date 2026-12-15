// What of a conversation goes back to the model with each question (the assistant: app/pages/asistente.vue sends it,
// server/utils/ask.ts enforces it). Every question re-sends the whole conversation, so old attachments would be paid
// for again and again: the latest FILE_TURNS questions keep theirs, older ones keep only their names.

/** Questions, counted from the latest, whose attachments go whole. */
export const FILE_TURNS = 3

type FileLike = { name: string, type?: string, url?: string, text?: string }

/** The turns with the attachments of older questions reduced to name and type. */
export function recentFiles<T extends { role: string, files?: FileLike[] }>(turns: T[], keep = FILE_TURNS): T[] {
  let questions = 0
  return turns.toReversed().map((t) => {
    if (t.role !== 'user' || ++questions <= keep || !t.files?.length) return t
    return { ...t, files: t.files.map(({ name, type }) => ({ name, type })) }
  }).toReversed()
}
