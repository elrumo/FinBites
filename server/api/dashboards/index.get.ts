// The user's AI dashboards, widgets included (pages/tableros.vue).
export default defineEventHandler(async event => listDashboards((await requireUser(event)).objectId))
