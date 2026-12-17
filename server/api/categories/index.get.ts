// The user's own categories (cleanCategories): [{ id, label, icon }].
export default defineEventHandler(async (event) => readCategories((await requireUser(event)).objectId))
