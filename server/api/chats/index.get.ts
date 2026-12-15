export default defineEventHandler(async event => listChats((await requireUser(event)).objectId))
