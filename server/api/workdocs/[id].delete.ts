export default defineEventHandler(async (event) => dropDoc((await requireUser(event)).objectId, String(getRouterParam(event, 'id') || '')))
