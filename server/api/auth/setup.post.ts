// First run: make the admin account and store the settings. Later: the admin changes the settings.
let busy = false // ponytail: one first-run at a time in this process; the compose install runs one app

export default defineEventHandler(async (event) => {
  const { first, admin } = await setupAccess(event)
  if (!first && !admin) throw createError({ statusCode: 403, statusMessage: 'Solo la cuenta administradora puede cambiar esto' })
  await rateLimit(`setup:${clientIp(event)}`, 20, 600)
  const body = await readBody<any>(event).catch(() => ({}))
  const next = nextSettings(await settings(), body)
  if (next.ai) await llmModels({ provider: 'openai', url: next.ai.url, key: next.ai.key })
  if (next.s3) await checkS3(next.s3)
  // A new Enable Banking key: one call proves the id and key go together.
  if (next.banking && next.banking !== (await settings()).banking) {
    await ebAspsps({ appId: next.banking.appId, key: unseal(next.banking.key) }, 'ES').catch((e) => { throw createError({ statusCode: 400, statusMessage: `Enable Banking: ${e.message}` }) })
  }
  if (!first) {
    await saveSettings(next)
    return { ok: true }
  }

  const email = String(body?.email || '').trim().toLowerCase()
  const password = String(body?.password || '')
  const name = String(body?.name || '').trim().slice(0, 120)
  if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email) || email.length > 200) throw createError({ statusCode: 400, statusMessage: 'Escribe un email válido' })
  if (password.length < 8 || password.length > 200) throw createError({ statusCode: 400, statusMessage: 'La contraseña debe tener entre 8 y 200 caracteres' })
  if (busy) throw createError({ statusCode: 409, statusMessage: 'La configuración ya está en marcha' })
  busy = true
  try {
    if (!(await setupNeeded())) throw createError({ statusCode: 409, statusMessage: 'Este servidor ya está configurado' })
    const created = await parseRequest<{ objectId: string, sessionToken: string }>('/users', { body: { username: email, email, password, name } })
      .catch((e) => { throw parseErrorToHttp(e) })
    await saveSettings({ ...next, done: true, admin: created.objectId })
    setSession(event, created.sessionToken)
    return { ok: true, user: serializeUser({ objectId: created.objectId, email, username: email, name }) }
  } finally {
    busy = false
  }
})
