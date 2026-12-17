import { afterAll, expect, test } from 'bun:test'
import { createApp, createError, createRouter, defineEventHandler, toWebHandler } from 'h3'
import { withProgress } from '../server/utils/sse'
import { postWithProgress } from '../app/composables/usePayslips'

// The upload dialog's round trip: withProgress on the server, postWithProgress in the browser.
const app = createApp().use(createRouter()
  .post('/ok', defineEventHandler(event => withProgress(event, async (step) => {
    step({ stage: 'text' })
    step({ stage: 'ai', pages: 2 })
    return [{ id: 'a' }]
  })))
  .post('/bad', defineEventHandler(event => withProgress(event, async (step) => {
    step({ stage: 'ai', pages: 1 })
    throw createError({ statusCode: 502, statusMessage: 'El modelo no devolvió una nómina válida', data: { problems: ['Enero 2025: no cuadra'], answer: 'nope' } })
  })))
  .post('/early', defineEventHandler(() => { throw createError({ statusCode: 413, statusMessage: 'El PDF supera 10 MB' }) }))
  // A reading that takes a while, then is stored: `saved` counts what reached the store.
  .post('/slow', defineEventHandler(event => withProgress(event, async (step) => {
    step({ stage: 'ai', pages: 1 })
    await Bun.sleep(300)
    step({ stage: 'save' })
    saved++
    return [{ id: 'b' }]
  }))))
let saved = 0
const server = Bun.serve({ port: 0, fetch: toWebHandler(app) })
afterAll(() => server.stop())
const url = (path: string) => `http://localhost:${server.port}${path}`

test('postWithProgress: each step as it comes, then the result', async () => {
  const steps: unknown[] = []
  expect(await postWithProgress(url('/ok'), new FormData(), p => steps.push(p))).toEqual([{ id: 'a' }])
  expect(steps).toEqual([{ stage: 'text' }, { stage: 'ai', pages: 2 }])
})

test('postWithProgress: a failure midway keeps its status, message and details', async () => {
  const e: any = await postWithProgress(url('/bad'), new FormData()).catch(e => e)
  expect([e.statusCode, e.statusMessage]).toEqual([502, 'El modelo no devolvió una nómina válida'])
  expect(e.data).toEqual({ problems: ['Enero 2025: no cuadra'], answer: 'nope' })
})

test('postWithProgress: a failure before streaming, and a plain request without progress', async () => {
  const e: any = await postWithProgress(url('/early'), new FormData()).catch(e => e)
  expect([e.statusCode, e.statusMessage]).toEqual([413, 'El PDF supera 10 MB'])
  expect(await (await fetch(url('/ok'), { method: 'POST' })).json()).toEqual([{ id: 'a' }])
})

test('withProgress: a client that hangs up (the upload\'s «Cancelar») stops it before anything is stored', async () => {
  const abort = new AbortController()
  const e = await postWithProgress(url('/slow'), new FormData(), () => abort.abort(), {}, abort.signal).catch(e => e)
  expect(e).toBeInstanceOf(Error)
  await Bun.sleep(500)
  expect(saved).toBe(0)
  expect(await postWithProgress(url('/slow'), new FormData())).toEqual([{ id: 'b' }])
  expect(saved).toBe(1)
})
