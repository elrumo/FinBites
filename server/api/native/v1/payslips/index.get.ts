// Every payslip, oldest first, with updatedAt (sync.get also has them, with only what changed).
export default defineEventHandler(async (event) => {
  const user = await requireBearer(event)
  const where = encodeURIComponent(JSON.stringify({ owner: { __type: 'Pointer', className: '_User', objectId: user.objectId } }))
  const { results } = await parseRequest<{ results: any[] }>(`/classes/Payslip?where=${where}&limit=1000&order=year,month,createdAt`, { master: true })
  return results.map(nativePayslip)
})
