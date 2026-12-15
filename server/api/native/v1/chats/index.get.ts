// The conversations, newest first, without their messages: [{ id, title, updatedAt }].
export default defineEventHandler(async event => listChats((await requireBearer(event)).objectId))
