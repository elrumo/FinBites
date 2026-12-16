// Inversiones: every portfolio (value, holdings, movements, history), the Trade Republic login there is, whether this
// server can log in to Trade Republic and read PDFs, and the accounts a portfolio can be linked to.
export default defineEventHandler(async (event) => {
  const user = await requireUser(event)
  const [summary, connections, accounts] = await Promise.all([investmentsFor(user.objectId), listConnections(user.objectId), listAccounts(user.objectId)])
  return {
    ...summary,
    connections: connections.filter(c => c.provider === 'traderepublic'),
    cashAccounts: accounts.filter(a => a.type !== 'brokerage' && !a.archived).map(a => ({ id: a.id, name: a.customName || a.name, institution: a.institution?.name })),
    can: { traderepublic: trConfigured(), pdf: llmConfigured() }
  }
})
