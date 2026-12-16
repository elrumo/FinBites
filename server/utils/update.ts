// The command that moves a running container to Docker Hub's newest image without losing data
// (shown by the update alert, server/api/version.get.ts).
// - Lite keeps the payslips, settings and chats in the browser, tied to the page's origin: the new container
//   publishes the same host port, or the browser would open it as a new, empty site. The one thing kept in
//   the container is the ChatGPT sign-in in /app/.data: it stays on its volume, or is copied into one first.
// - The full app's data is in the named volumes of the Compose project `financebites`, which `up` keeps.
// One line joined with &&, so a failed step (a copy) stops it before the old container is removed.

export type Where = {
  lite: boolean
  /** The host port the browser uses. */
  port: string
  /** This container: its id, or the README's name. */
  container: string
  /** The volume mounted on /app/.data, if any. */
  volume?: string
  /** /app/.data holds something (the ChatGPT sign-in). */
  data: boolean
}

/** The image on Docker Hub that this server runs. */
export const imageRepo = (lite: boolean) => lite ? 'elrumo/financebites-lite' : 'elrumo/financebites'

export function updateCommand(w: Where) {
  if (!w.lite) return `docker compose -f ${w.port === '3000' ? 'oci://docker.io/elrumo/financebites-compose' : 'financebites.yml'} up -d --pull always`
  const image = 'elrumo/financebites-lite:latest'
  const volume = w.volume || 'financebites-data'
  const run = `docker run -d --name financebites -p ${w.port}:3000 --restart unless-stopped -v ${volume}:/app/.data ${image}`
  if (w.volume || !w.data) return [`docker pull ${image}`, `docker rm -f ${w.container}`, run].join(' && ')
  return [
    `docker pull ${image}`,
    `docker stop ${w.container}`,
    `docker cp ${w.container}:/app/.data - | docker run --rm -i -v ${volume}:/app/.data --entrypoint tar ${image} -xC /app`,
    `docker rm ${w.container}`,
    run
  ].join(' && ')
}

/** The named volume on `dir`, from /proc/self/mountinfo (its root field is …/volumes/<name>/_data). */
export const volumeOn = (mountinfo: string, dir: string) =>
  mountinfo.split('\n').map(l => l.split(' ')).find(f => f[4] === dir)?.[3]?.match(/\/volumes\/([^/]+)\/_data$/)?.[1]
