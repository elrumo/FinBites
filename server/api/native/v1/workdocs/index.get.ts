// The account's work documents, without their text: [{ id, kind, name, chars, createdAt }].
export default defineEventHandler(async (event) => listDocs((await requireBearer(event)).objectId))
