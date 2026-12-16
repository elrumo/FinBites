// The memories (shared/utils/memories.ts), oldest first.
export default defineEventHandler(async event => readMemories((await requireBearer(event)).objectId))
