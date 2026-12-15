export default defineEventHandler(async event => getDashboard((await requireBearer(event)).objectId, getRouterParam(event, 'id')!))
