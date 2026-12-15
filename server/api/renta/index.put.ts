// Replace one year's renta profile: the page removes an item or starts the year over.
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  return saveProfile(user.objectId, cleanProfile(await readBody(event)))
})
