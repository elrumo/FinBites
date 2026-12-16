import { execFile } from 'node:child_process'
import { createHash } from 'node:crypto'
import { mkdir, readdir, rename, rm, writeFile } from 'node:fs/promises'
import { promisify } from 'node:util'

// The update alert's button (server/api/update.post.ts): the app's code from Docker Hub's `latest` of this
// same image, without Docker access. It downloads the image layer that holds /app/.output (checked against
// its digest) into .data/release/<sha>, and scripts/start.mjs runs that from its next start on.
// ponytail: only the code moves; Bun, the base image and scripts/ stay the image's. A release that needs
// more bumps IMAGE_RUNTIME in the Dockerfile, and then only the alert's command updates.

export const RELEASES = '.data/release'
const REGISTRY = 'https://registry-1.docker.io/v2'
const ACCEPT = [
  'application/vnd.oci.image.index.v1+json', 'application/vnd.docker.distribution.manifest.list.v2+json',
  'application/vnd.oci.image.manifest.v1+json', 'application/vnd.docker.distribution.manifest.v2+json'
].join(', ')

type Layer = { digest: string, mediaType: string }
type Manifest = { manifests?: { digest: string, platform?: { os: string, architecture: string } }[], config: { digest: string }, layers: Layer[] }
type Config = { config: { Env?: string[] }, history: { created_by?: string, empty_layer?: boolean }[] }

/** The layer the Dockerfile's `COPY … /app/.output` made, and the image's env. Layers line up with the history entries that aren't empty. */
export function appLayer(manifest: Manifest, config: Config) {
  const i = config.history.filter(h => !h.empty_layer).findIndex(h => h.created_by?.includes('/app/.output'))
  const env = Object.fromEntries((config.config.Env || []).map(e => [e.slice(0, e.indexOf('=')), e.slice(e.indexOf('=') + 1)]))
  return { layer: i < 0 ? undefined : manifest.layers[i], sha: env.GIT_SHA, runtime: env.IMAGE_RUNTIME }
}

let running: Promise<string> | undefined

/** Downloads `repo:latest`'s code for this machine; resolves to its commit. Exit with 75 afterwards to run it. */
export function selfUpdate(repo: string) {
  return (running ||= download(repo).finally(() => { running = undefined }))
}

async function download(repo: string) {
  const image = process.env.IMAGE_SHA
  if (!image) throw createError({ statusCode: 409, statusMessage: 'Este contenedor no se actualiza solo: usa el comando' })
  const { token } = await $fetch<{ token: string }>('https://auth.docker.io/token', { query: { service: 'registry.docker.io', scope: `repository:${repo}:pull` } })
  const get = <T>(path: string) => $fetch<T>(`${REGISTRY}/${repo}/${path}`, { headers: { Authorization: `Bearer ${token}`, Accept: ACCEPT }, parseResponse: JSON.parse })
  const arch = process.arch === 'x64' ? 'amd64' : process.arch
  let manifest = await get<Manifest>('manifests/latest')
  if (manifest.manifests) {
    const mine = manifest.manifests.find(m => m.platform?.os === 'linux' && m.platform.architecture === arch)
    if (!mine) throw createError({ statusCode: 409, statusMessage: `No hay versión para ${arch}: usa el comando` })
    manifest = await get<Manifest>(`manifests/${mine.digest}`)
  }
  const { layer, sha, runtime } = appLayer(manifest, await get<Config>(`blobs/${manifest.config.digest}`))
  if (!layer || !sha || !layer.mediaType.endsWith('gzip')) throw createError({ statusCode: 409, statusMessage: 'Esta versión no se puede instalar desde aquí: usa el comando' })
  if ((runtime ?? '') !== (process.env.IMAGE_RUNTIME ?? '')) throw createError({ statusCode: 409, statusMessage: 'Esta versión cambia la imagen entera: usa el comando' })
  if (sha === process.env.GIT_SHA) return sha

  const blob = Buffer.from(await $fetch(`${REGISTRY}/${repo}/blobs/${layer.digest}`, { headers: { Authorization: `Bearer ${token}` }, responseType: 'arrayBuffer' }))
  if (`sha256:${createHash('sha256').update(blob).digest('hex')}` !== layer.digest) throw createError({ statusCode: 502, statusMessage: 'La descarga no coincide con Docker Hub: inténtalo de nuevo' })

  // Unpacked beside the others and renamed into place, then the pointer: a half-done download is never run.
  const part = `${RELEASES}/${sha}.part`
  await rm(part, { recursive: true, force: true })
  await mkdir(part, { recursive: true })
  await writeFile(`${part}.tgz`, blob)
  await promisify(execFile)('tar', ['-xzf', `${part}.tgz`, '-C', part, 'app/.output'])
  await rm(`${RELEASES}/${sha}`, { recursive: true, force: true })
  await rename(`${part}/app`, `${RELEASES}/${sha}`)
  await writeFile(`${RELEASES}/release.tmp`, JSON.stringify({ sha, image }))
  await rename(`${RELEASES}/release.tmp`, `${RELEASES}/release.json`)
  // The running release, if any, stays until the restart: it's the one serving this request.
  for (const f of await readdir(RELEASES)) if (![sha, 'release.json', process.env.GIT_SHA].includes(f)) await rm(`${RELEASES}/${f}`, { recursive: true, force: true })
  return sha
}
