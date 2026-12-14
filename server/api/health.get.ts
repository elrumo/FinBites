// For the container healthcheck and load balancers. In the full stack `?deep=1` also checks every
// peer of each component and answers 503 when a component has none left.
export default defineEventHandler(async (event) => {
  const role = roleOf('APP')
  setResponseHeader(event, 'X-Node-Role', role || 'single')
  if (!getQuery(event).deep) return { ok: true, role }
  const summary = summarize(await clusterStatus())
  const ok = Object.values(summary.components).every(c => c.state !== 'down')
  setResponseStatus(event, ok ? 200 : 503)
  return { ok, ...summary }
})
