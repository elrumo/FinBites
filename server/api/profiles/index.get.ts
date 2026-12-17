// The payee profiles (shared/utils/profiles.ts): { profiles, pending, ai, logos, search }.
export default defineEventHandler(async event => profilesFor((await requireUser(event)).objectId))
