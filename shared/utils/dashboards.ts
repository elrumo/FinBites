// AI dashboards (app/pages/tableros.vue): each is a list of widgets, and a widget is markdown the AI wrote (text,
// tables, ```chart fences, ```vue components), kept with the request that made it so it can be made again on today's data.
import { annual, byYear, type Payslip } from './payroll'

export type Widget = { id: string, title: string, prompt: string, body: string, wide?: boolean }
export type Dashboard = { id: string, title: string, widgets: Widget[], updatedAt?: string }

export const newId = () => Date.now().toString(36) + Math.random().toString(36).slice(2, 8)

/** The AI's answer → its widgets, one per `## Title` line outside code fences; anything before the first is dropped. */
export function toWidgets(text: string, prompt: string): Widget[] {
  const out: Omit<Widget, 'id'>[] = []
  let fence = false
  for (const line of text.split('\n')) {
    if (/^\s*(```|~~~)/.test(line)) fence = !fence
    const heading = !fence && /^##\s+(.+?)\s*#*\s*$/.exec(line)
    if (heading) out.push({ title: heading[1]!, prompt, body: '' })
    else if (out.length) out.at(-1)!.body += line + '\n'
  }
  return out.map(w => ({ ...w, id: newId(), body: w.body.trim() })).filter(w => w.body)
}

/** A dashboard as the page sent it, safe to store: bounded in widgets and size. */
export function cleanDashboard(body: any): Omit<Dashboard, 'id' | 'updatedAt'> {
  // ponytail: 40 widgets of up to 20 kB (~1 MB), under MongoDB's 16 MB per object.
  const widgets = (Array.isArray(body?.widgets) ? body.widgets : [])
    .filter((w: any) => typeof w?.body === 'string')
    .slice(0, 40)
    .map((w: any) => ({
      id: String(w.id || newId()).slice(0, 32),
      title: String(w.title || '').slice(0, 200),
      prompt: String(w.prompt || '').slice(0, 2000),
      body: w.body.slice(0, 20_000),
      wide: !!w.wide
    }))
  return { title: String(body?.title || 'Tablero').slice(0, 100), widgets }
}

/** The yearly summaries the assistant sees (without the renta profiles), for AI components (`data.years`). */
export function yearSummaries(ps: Payslip[]) {
  const years = byYear(ps)
  return [...years].map(([y, list]) => {
    const { last, taxIn, ...a } = annual(y, list, years.get(y + 1))
    return a
  })
}
