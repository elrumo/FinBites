// Feature flags configured in HelpBites, evaluated for the signed-in user.
export default defineEventHandler(async (event) => ({ flags: await helpbites.flagsFor(await requireUser(event)) }))
