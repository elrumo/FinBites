// One line at startup saying what is switched on: the first thing to read when something "doesn't work".
export default defineNitroPlugin(() => {
  const on = Object.entries(features()).filter(([, v]) => v && v !== 'gridfs' && v !== 'none').map(([k]) => k)
  const details = [
    `cache: ${cacheDriverName()}`,
    `files: ${features().files}`,
    `role: ${features().role}`,
  ]
  console.log(`[startbites] features: ${on.join(', ') || 'none'}${details.length ? ` (${details.join(', ')})` : ''}`)
})
