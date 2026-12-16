// The renta profiles, one per fiscal year, oldest first.
export default defineEventHandler(async (event) => listProfiles((await requireBearer(event)).objectId))
