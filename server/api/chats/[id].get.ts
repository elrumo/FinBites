export default defineEventHandler(async event => getChat((await requireUser(event)).objectId, getRouterParam(event, 'id')!))
