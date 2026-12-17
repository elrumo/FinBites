export default defineEventHandler(async (event) => dropDoc((await requireBearer(event)).objectId, String(getRouterParam(event, 'id') || '')))
