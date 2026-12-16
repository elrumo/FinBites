// One conversation with its messages: { id, title, messages, updatedAt }.
export default defineEventHandler(async event => getChat((await requireBearer(event)).objectId, getRouterParam(event, 'id')!))
