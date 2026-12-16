// The account's memories (shared/utils/memories.ts), oldest first.
export default defineEventHandler(async event => readMemories((await requireUser(event)).objectId))
