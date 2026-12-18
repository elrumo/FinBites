// The app's sections (apple/docs/DESIGN.md, "Navigation"), read by the sidebar, the phone tab bar, the ⌘K palette and
// the tabs at the top of Sueldo and Asistente. Lite has payslips only: its home is the payslip dashboard.
export function useNav() {
  const { t } = useI18n()
  const { lite } = useRuntimeConfig().public
  const route = useRoute()
  const at = (...paths: string[]) => paths.some(p => p === '/' ? route.path === '/' : route.path === p || route.path.startsWith(`${p}/`))

  const s = {
    inicio: { label: t('Inicio'), icon: 'i-lucide-house', to: '/', hint: t('Cómo va tu dinero hoy') },
    cuentas: { label: t('Cuentas'), icon: 'i-lucide-wallet', to: '/cuentas', hint: t('Tus bancos, tarjetas e inversiones') },
    movimientos: { label: t('Movimientos'), icon: 'i-lucide-arrow-left-right', to: '/movimientos', hint: t('Todo lo que entra y sale') },
    analisis: { label: t('Análisis'), icon: 'i-lucide-chart-column', to: '/analisis', hint: t('A dónde va tu dinero, mes a mes') },
    inversiones: { label: t('Inversiones'), icon: 'i-lucide-chart-candlestick', to: '/inversiones', hint: t('Tus carteras, lo que valen y lo que han dado') },
    documentos: { label: t('Documentos'), icon: 'i-lucide-folder-open', to: '/documentos', hint: t('Todo lo que has subido y lo que trajo cada uno') },
    sueldo: { label: t('Sueldo'), icon: 'i-lucide-banknote', to: lite ? '/' : '/sueldo', hint: t('Lo que cobras, lo que pagas y cómo cambia') },
    nominas: { label: t('Nóminas'), icon: 'i-lucide-receipt-text', to: '/nominas', hint: t('Cada nómina y sus conceptos') },
    desglose: { label: t('Desglose'), icon: 'i-lucide-chart-pie', to: '/desglose', hint: t('Cada concepto del año y tus acciones') },
    renta: { label: t('Renta'), icon: 'i-lucide-landmark', to: '/renta', hint: t('Lo que te devolverán o tendrás que pagar') },
    asistente: { label: t('Asistente'), icon: 'i-lucide-sparkles', to: '/asistente', hint: t('Pregunta por tu sueldo, tus impuestos y tu renta') },
    tableros: { label: t('Tableros'), icon: 'i-lucide-layout-grid', to: '/tableros', hint: t('Paneles a medida que monta la IA') },
    ajustes: { label: t('Ajustes'), icon: 'i-lucide-settings', to: lite ? '/ajustes' : '/account', hint: lite ? t('Tu IA y tus datos en este navegador') : t('Tu cuenta, tu contraseña y cómo se ve la app') }
  }

  // Sueldo and Asistente stand for the pages under them (their tabs).
  const sidebar = computed(() => lite
    ? [
        [{ label: t('Tu sueldo'), type: 'label' as const }, s.inicio, s.nominas, s.desglose],
        [{ label: t('Impuestos'), type: 'label' as const }, s.renta],
        [{ label: t('Con IA'), type: 'label' as const }, { ...s.asistente, active: at('/asistente', '/tableros') }],
        [s.ajustes]
      ]
    : [
        [{ label: t('Tu dinero'), type: 'label' as const }, s.inicio, s.cuentas, s.movimientos, s.analisis, s.inversiones, s.documentos],
        [{ label: t('Sueldo e impuestos'), type: 'label' as const }, { ...s.sueldo, active: at('/sueldo', '/nominas', '/desglose') }, s.renta],
        [{ label: t('Con IA'), type: 'label' as const }, { ...s.asistente, active: at('/asistente', '/tableros') }],
        [s.ajustes]
      ])

  // Phones: four tabs and «Más» for the rest.
  const tab = (x: typeof s.inicio, also: string[] = []) => ({ ...x, also })
  const tabs = lite
    ? [tab(s.inicio), tab(s.nominas), tab(s.renta), tab(s.asistente, ['/tableros'])]
    : [tab(s.inicio), tab(s.movimientos), tab(s.analisis), tab(s.sueldo, ['/nominas', '/desglose'])]
  const more = lite ? [s.desglose, s.tableros, s.ajustes] : [s.cuentas, s.inversiones, s.documentos, s.renta, s.asistente, s.tableros, s.ajustes]

  // The tabs at the top of a section with pages under it. Lite lists Nóminas and Desglose in the sidebar instead.
  const sectionTabs = {
    sueldo: lite ? [] : [{ label: t('Resumen'), icon: 'i-lucide-banknote', to: '/sueldo' }, s.nominas, s.desglose],
    ia: [{ label: t('Chat'), icon: 'i-lucide-message-circle', to: '/asistente' }, s.tableros]
  }

  return { s, at, sidebar, tabs, more, sectionTabs, lite }
}

/**
 * «Añadir», wherever it's offered: payslips (UploadModal) or, with accounts, a statement, a broker's PDFs, a bank or an
 * account (the sheets in layouts/default.vue). `add.value = 'import'` opens that one; `files` set first go into it
 * (files dropped on the app, DropSort.vue).
 */
export type AddWhat = 'import' | 'broker' | 'bank' | 'account'
export function useAdd() {
  const { t } = useI18n()
  const { lite } = useRuntimeConfig().public
  const uploading = useState('upload', () => false)
  const add = useState<AddWhat | null>('add', () => null)
  const banking = useState('banking', () => false) // set by the layout from /api/accounts
  const files = useState<File[]>('add-files', () => [])
  const items = computed(() => [
    { label: t('Subir nóminas'), icon: 'i-lucide-receipt-text', description: t('Los PDF de tu empresa'), onSelect: () => { uploading.value = true } },
    ...(lite ? [] : [
      { label: t('Importar extracto'), icon: 'i-lucide-file-down', description: t('CSV, Norma 43 o PDF de tu banco'), onSelect: () => { add.value = 'import' } },
      ...(banking.value ? [{ label: t('Conectar un banco'), icon: 'i-lucide-landmark', description: t('Solo lectura: saldos y movimientos'), onSelect: () => { add.value = 'bank' } }] : []),
      { label: t('Añadir una cuenta'), icon: 'i-lucide-wallet', description: t('Efectivo, una tarjeta o una cuenta a mano'), onSelect: () => { add.value = 'account' } }
    ])
  ])
  return { add, items, uploading, banking, files }
}

/**
 * A dialog's own drop zone (`v-on="zone"` on its body): files dropped there go to `take`, not to the layout's handler
 * (which would read them as payslips); `over` while files are held over it.
 */
export function useFileDrop(take: (files: File[]) => void) {
  const over = ref(false)
  const zone = {
    dragover: (e: DragEvent) => { if (e.dataTransfer?.types.includes('Files')) { e.preventDefault(); over.value = true } },
    dragleave: (e: DragEvent) => { if (!(e.currentTarget as Node).contains(e.relatedTarget as Node | null)) over.value = false },
    drop: (e: DragEvent) => {
      over.value = false
      if (!e.dataTransfer?.files.length) return
      e.preventDefault()
      take([...e.dataTransfer.files])
    }
  }
  return { over, zone }
}
