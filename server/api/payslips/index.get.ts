export default defineEventHandler(async event => listPayslips((await requireUser(event)).objectId))
