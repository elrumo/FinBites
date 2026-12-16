// The image's command (Dockerfile CMD): runs the server, from the image or from a newer release the app
// downloaded itself into .data/release (server/utils/self-update.ts), and starts it again when it exits with
// RESTART after a download. The child gets GIT_SHA = the code it runs, IMAGE_SHA = the image's own.
import { spawn } from 'node:child_process'
import { existsSync, readFileSync, rmSync } from 'node:fs'

const dir = '.data/release'
const RESTART = 75
const image = process.env.GIT_SHA || ''

function pick() {
  try {
    const { sha, image: base } = JSON.parse(readFileSync(`${dir}/release.json`, 'utf8'))
    const entry = `${dir}/${sha}/.output/server/index.mjs`
    // Only on the image it was downloaded on: after a `docker pull` of a newer image, the image's code wins.
    if (base === image && existsSync(entry)) return { entry, sha, downloaded: true }
    rmSync(dir, { recursive: true, force: true })
  } catch {}
  return { entry: '.output/server/index.mjs', sha: image, downloaded: false }
}

let child
let stopping = false
for (const signal of ['SIGTERM', 'SIGINT']) process.on(signal, () => { stopping = true; child?.kill(signal) })

function run() {
  const { entry, sha, downloaded } = pick()
  const started = Date.now()
  child = spawn(process.execPath, [entry], { stdio: 'inherit', env: { ...process.env, GIT_SHA: sha, IMAGE_SHA: image } })
  child.on('exit', (code) => {
    if (stopping) process.exit(code ?? 0)
    if (code === RESTART) return run()
    // A downloaded release that dies on start is dropped, and the image's own code runs again.
    if (downloaded && Date.now() - started < 60_000) {
      console.error(`release ${sha} exited with ${code}: back to the image's ${image}`)
      rmSync(dir, { recursive: true, force: true })
      return run()
    }
    process.exit(code ?? 1)
  })
}
run()
