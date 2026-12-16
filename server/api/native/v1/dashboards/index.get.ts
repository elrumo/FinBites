// Every dashboard with its widgets, newest first.
export default defineEventHandler(async event => listDashboards((await requireBearer(event)).objectId))
