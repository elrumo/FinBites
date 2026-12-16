import { readdir, readFile } from 'node:fs/promises'
import { hostname } from 'node:os'
import { resolve } from 'node:path'

// Asked on every page load: is there a newer image on Docker Hub than this one, and the command that
// updates to it keeping the data (server/utils/update.ts). Null when there's nothing to say.
// A published image knows its commit from the GIT_SHA build arg, which is also its tag on Docker Hub;
// without it (dev, an image built by hand) or with a tag Hub doesn't have, there is nothing to compare.

type Tags = { results: { name: string, digest?: string }[] }
const hub = <T>(repo: string, path: string) => $fetch<T>(`https://hub.docker.com/v2/repositories/${repo}/tags${path}`, { timeout: 5000 })

// ponytail: one Docker Hub lookup per server every 5 minutes, so page loads stay well under Hub's rate limit.
const newerTag = defineCachedFunction(async (repo: string, sha: string) => {
  const [list, mine] = await Promise.all([hub<Tags>(repo, '?page_size=25'), hub<{ digest?: string }>(repo, `/${sha}`)]).catch(() => [undefined, undefined])
  const tags = list?.results ?? []
  const latest = tags.find(t => t.name === 'latest')
  if (!latest?.digest || !mine?.digest || latest.digest === mine.digest) return null
  // `latest` is also tagged with its commit (the other tags, <sha>-amd64/-arm64, have their own digests).
  return tags.find(t => t.digest === latest.digest && t.name !== 'latest')?.name || 'latest'
}, { name: 'docker-hub-update', maxAge: 300, getKey: (repo: string, sha: string) => `${repo}:${sha}` })

export default defineEventHandler(async (event) => {
  const sha = process.env.GIT_SHA
  const { lite } = useRuntimeConfig(event).public
  if (!sha) return null
  // The full app: only its admin runs the server.
  if (!lite && !(await setupAccess(event).catch(() => null))?.admin) return null
  const version = await newerTag(imageRepo(lite), sha)
  if (!version) return null

  const port = String(getQuery(event).port || '')
  const dir = resolve('.data') // /app/.data in the image (server/utils/chatgpt.ts)
  return {
    version,
    /** Started by scripts/start.mjs, so the alert's button can download the code and restart (server/api/update.post.ts). */
    self: Boolean(process.env.IMAGE_SHA),
    command: updateCommand({
      lite,
      port: /^\d{1,5}$/.test(port) ? port : '3000',
      container: /^[0-9a-f]{12}$/.test(hostname()) ? hostname() : 'financebites', // Docker names a container's host after its id
      volume: volumeOn(await readFile('/proc/self/mountinfo', 'utf8').catch(() => ''), dir),
      data: Boolean((await readdir(dir).catch(() => [])).length)
    })
  }
})
