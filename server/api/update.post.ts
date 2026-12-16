// The update alert's button: downloads Docker Hub's newest code for this image (server/utils/self-update.ts)
// and exits so scripts/start.mjs starts it. It only ever installs `latest` of this same image. The full app:
// only its admin. Lite has no accounts, so whoever can open the page can update it, as they can use it.
export default defineEventHandler(async (event) => {
  const { lite } = useRuntimeConfig(event).public
  // A page on another site can't send this header: it would need CORS, which this server doesn't answer.
  if (getRequestHeader(event, 'x-requested-with') !== 'financebites') throw createError({ statusCode: 403 })
  if (!lite && !(await setupAccess(event).catch(() => null))?.admin) throw createError({ statusCode: 403 })
  const version = await selfUpdate(imageRepo(lite))
  if (version !== process.env.GIT_SHA) setTimeout(() => process.exit(75), 300) // after this answer is sent
  return { version }
})
