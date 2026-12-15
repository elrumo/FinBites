// The signed-in user's renta profiles, one per fiscal year (server/utils/renta.ts).
export default defineEventHandler(async event => listProfiles((await requireUser(event)).objectId))
