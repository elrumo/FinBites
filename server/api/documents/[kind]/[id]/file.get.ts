// A document's file as uploaded (?n=: which, for a broker's import of several PDFs), shown in the browser.
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  const id = (getRouterParam(event, 'id', { decode: true }) || '').slice(0, 80)
  const n = Math.max(0, Number.parseInt(String(getQuery(event).n || 0), 10) || 0)
  const f = await documentFile(user.objectId, getRouterParam(event, 'kind') || '', id, n)
  setResponseHeaders(event, {
    'Content-Type': f.type,
    'Content-Disposition': `inline; filename="documento"; filename*=UTF-8''${encodeURIComponent(f.name || 'documento')}`,
    'X-Content-Type-Options': 'nosniff',
    'Cache-Control': 'private, max-age=3600'
  })
  return f.body
})
