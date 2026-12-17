<script setup lang="ts">
// A Vue component the AI wrote (a ```vue fence; the format is in server/utils/askPrompt.ts, DRAW), run in a sandboxed iframe:
// an opaque origin (no cookies, storage or access to this page) under a CSP with no network, so the payslips it gets
// can't leave. It gets `data` = { payslips, years, shares } and asks this page for quotes (`quote(symbol)`) by postMessage.
// `shares` are Tus acciones' lots, with the ESPP discount from the memories, so the AI's figures match the app's.
// Vue's browser build, template compiler included, goes inline; it loads with the first such component.
const props = defineProps<{ code: string, streaming?: boolean }>()
const { data } = usePayslips()
const { lots, discount, quote } = useShares()
const colorMode = useColorMode()
const { t } = useI18n()
const frame = ref<HTMLIFrameElement>()
const height = ref(160)
const vue = ref('')
const vars = ref('')

// The theme's colours, under short names (the prompt lists them).
const VARS: Record<string, string> = { text: 'ui-text', muted: 'ui-text-muted', border: 'ui-border', 'bg-elevated': 'ui-bg-elevated', primary: 'ui-primary' }
for (let i = 1; i <= 6; i++) VARS[`chart-${i}`] = `chart-${i}`
function readVars() {
  const root = getComputedStyle(document.documentElement)
  vars.value = Object.entries(VARS).map(([k, v]) => `--${k}:${root.getPropertyValue(`--${v}`).trim()}`).join(';') + `;color-scheme:${colorMode.value}`
}
watch(() => colorMode.value, () => requestAnimationFrame(readVars))

// Runs inside the iframe (stringified: it must not use anything from this file). `failed`: the error message, translated here.
function runner(code: string, failed: string) {
  const block = (tag: string, greedy?: boolean) => (new RegExp(`<${tag}\\b[^>]*>([\\s\\S]${greedy ? '*' : '*?'})</${tag}>`).exec(code) || [])[1] || ''
  const fail = (e: any) => {
    const p = document.createElement('p')
    p.id = 'err'
    p.textContent = failed.replace('{error}', () => String(e?.message || e))
    document.getElementById('app')!.replaceChildren(p)
  }
  const pending = new Map<number, { resolve: (v: any) => void, reject: (e: Error) => void }>()
  let n = 0
  ;(window as any).quote = (symbol: string) => new Promise((resolve, reject) => {
    pending.set(++n, { resolve, reject })
    parent.postMessage({ type: 'quote', id: n, symbol: String(symbol) }, '*')
  })
  // The body's own height (flow-root: its children's margins count): the page's would never fall below the iframe's.
  new ResizeObserver(() => parent.postMessage({ type: 'height', height: Math.ceil(document.body.getBoundingClientRect().height) }, '*')).observe(document.body)
  const style = document.createElement('style')
  style.textContent = block('style')
  document.head.append(style)
  const Vue = (window as any).Vue
  let app: any
  addEventListener('message', (e) => {
    if (e.source !== parent) return
    const m = e.data || {}
    if (m.type === 'quote') {
      const p = pending.get(m.id)
      pending.delete(m.id)
      if (m.error) p?.reject(new Error(m.error))
      else p?.resolve(m.value)
    }
    if (m.type !== 'data') return
    try {
      app?.unmount()
      // `import { ref } from 'vue'` → the global; `export default {…}` → the options.
      const src = block('script')
        .replace(/import\s*\{([^}]*)\}\s*from\s*['"]vue['"];?/g, (_, names: string) => `const {${names.replace(/\s+as\s+/g, ': ')}} = Vue;`)
        .replace(/export\s+default/, 'return')
      const options = { props: ['data'], ...(src.trim() ? new Function('Vue', 'quote', src)(Vue, (window as any).quote) : {}) }
      const template = block('template', true)
      if (template) options.template = template
      app = Vue.createApp(options, { data: m.data })
      app.config.errorHandler = fail
      app.mount('#app')
    } catch (e) { fail(e) }
  })
}

const json = (v: unknown) => JSON.stringify(v).replace(/</g, '\\u003c')
const doc = computed(() => vue.value && vars.value && !props.streaming
  ? `<!doctype html><html><head><meta charset="utf-8">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline' 'unsafe-eval'; style-src 'unsafe-inline'; img-src data:">
<style>:root{${vars.value}}body{display:flow-root;margin:0;font:14px/1.5 system-ui,sans-serif;color:var(--text);background:transparent}#err{color:var(--muted);font-size:12px}</style>
</head><body><div id="app"></div>
<script>${vue.value.replace(/<\/script/gi, '<\\/script')}<\/script>
<script>(${runner.toString()})(${json(props.code)}, ${json(t('No se pudo mostrar este componente: {error}'))})<\/script></body></html>`
  : '')

const send = () => frame.value?.contentWindow?.postMessage({ type: 'data', data: JSON.parse(JSON.stringify({
  payslips: data.value, years: yearSummaries(data.value),
  shares: { discount: discount.value ?? 0, lots: lots.value, years: holdingsByYear(lots.value).map(y => quoted(y, quote.value)) }
})) }, '*')
watch([data, lots], send)

function onMessage(e: MessageEvent) {
  const win = frame.value?.contentWindow
  if (!win || e.source !== win) return
  const m = e.data || {}
  if (m.type === 'height') height.value = Math.min(Math.max(Number(m.height) || 0, 16), 2000)
  if (m.type === 'quote') {
    $fetch('/api/market/quote', { query: { symbol: String(m.symbol).slice(0, 20) } }).then(
      value => win.postMessage({ type: 'quote', id: m.id, value: JSON.parse(JSON.stringify(value)) }, '*'),
      (err: any) => win.postMessage({ type: 'quote', id: m.id, error: err?.data?.statusMessage ? serverText(err.data.statusMessage, t) : t('No se pudo consultar la cotización') }, '*')
    )
  }
}
onMounted(async () => {
  addEventListener('message', onMessage)
  readVars()
  vue.value = (await import('vue/dist/vue.global.prod.js?raw')).default
})
onBeforeUnmount(() => removeEventListener('message', onMessage))
</script>

<template>
  <iframe
    v-if="doc"
    ref="frame"
    :srcdoc="doc"
    sandbox="allow-scripts"
    :title="t('Componente creado por la IA')"
    class="my-4 block w-full border-0"
    :style="{ height: `${height}px` }"
    @load="send"
  />
  <USkeleton v-else class="my-4 h-40" />
</template>
