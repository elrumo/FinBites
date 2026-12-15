import { extractPayslip } from './server/utils/payslips'
import { createError } from 'h3'
import { readFileSync, writeFileSync } from 'node:fs'
import * as payroll from './shared/utils/payroll'
import { llmChat } from './server/utils/litellm'
const calls: string[] = []
Object.assign(globalThis, { createError, ...payroll, llmChat: (m: any, o: any) => {
  calls.push((m.length > 2 ? 'RETRY ' : 'first ') + (String(m[1].content).match(/Del [^\n]*?\d{4}/) || ['?'])[0])
  return llmChat(m, o)
} })

const D = './../nominas-dashboard/nominas/'
const files = ['26-07 IBM - Nomina Julio 2026.pdf', '21-12 IBM - Nomina Diciembre 2021.pdf', '22-02-Intentivo IBM - Nomina Febrero Intentivo 2022.pdf']
const out = await Promise.all(files.map(async (f) => {
  const t = Date.now()
  try { const d = await extractPayslip(new Uint8Array(readFileSync(D + f))); return { f, ms: Date.now() - t, check: payroll.check(d) || 'ok', d } }
  catch (e: any) { return { f, ms: Date.now() - t, error: e.statusMessage || e.message } }
}))
writeFileSync('/Volumes/Backup/dev-cache/claude-tmp/claude-501/s/404361429161/scratchpad/rerun.json', JSON.stringify(out, null, 1))
for (const r of out as any[]) console.log(r.f, r.ms + 'ms', r.error || r.check, r.d && JSON.stringify({ ssacc: r.d.ssacc, taxbaseacc: r.d.taxbaseacc, taxacc: r.d.taxacc, ssbase: r.d.ssbase, employer: r.d.employer.length, items: r.d.items.length }))
console.log('LLM calls:', calls.join(' | '))
