// Creates (or finds) the HelpBites project for this app with an admin API key
// (`ak_…`, HelpBites panel → API keys) and returns what the app needs in .env.
// The admin key is used for this call only; it is never written to disk.

import { normalizeUrl } from './lib.mjs'

export async function setupHelpbites({ url, adminKey, name, siteUrl, origins }) {
  const base = normalizeUrl(url)
  const call = async (path, init = {}) => {
    const res = await fetch(`${base}${path}`, { ...init, headers: { 'content-type': 'application/json', authorization: `Bearer ${adminKey}` } })
    const data = await res.json().catch(() => ({}))
    if (!res.ok) throw new Error(`HelpBites ${init.method || 'GET'} ${path} -> ${res.status} ${data.statusMessage || data.message || ''}`.trim())
    return data
  }

  const { projects } = await call('/v1/admin/projects')
  let project = projects.find(p => String(p.name).toLowerCase() === name.toLowerCase())
  const existed = Boolean(project)
  let secret
  const allowedOrigins = [...new Set([...(project?.allowedOrigins || []), ...origins.filter(Boolean)])]

  if (project) {
    secret = (await call(`/v1/admin/projects/${project.id}/secret`)).secret
    await call(`/v1/admin/projects/${project.id}`, { method: 'PATCH', body: JSON.stringify({ allowedOrigins, ...(project.siteUrl ? {} : { siteUrl }) }) })
  } else {
    ({ project, secret } = await call('/v1/admin/projects', { method: 'POST', body: JSON.stringify({ name, siteUrl, allowedOrigins, fromName: name }) }))
  }
  if (!project?.publicKey || !secret) throw new Error('HelpBites returned a project without keys')
  return { id: project.id, projectKey: project.publicKey, secret, existed }
}
