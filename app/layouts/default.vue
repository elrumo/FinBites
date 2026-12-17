<script setup lang="ts">
import type { DropdownMenuItem } from '@nuxt/ui'

const { t } = useI18n()
const { user, logout } = useAuth()
const { lite } = useRuntimeConfig().public
const demo = lite ? useDemo() : undefined
const name = computed(() => lite ? (demo?.on.value ? t('Demo') : t('Este navegador')) : user.value?.name || user.value?.email)
const colorMode = useColorMode()
const uploading = useState('upload', () => false)
const uploadStatus = useState('upload-status', () => '') // UploadModal's queue: "2/5" while it reads

// Lite, first run: set up the AI (skippable; Ajustes has the same form).
const route = useRoute()
const setup = useState('ai-setup', () => false)
onMounted(() => {
  setup.value = lite && !readAi().models.length && !localStorage.getItem('fb:setup-skipped') && route.path !== '/ajustes' && !demo?.on.value
})
function skipSetup() {
  localStorage.setItem('fb:setup-skipped', '1')
  setup.value = false
}

// A newer image on Docker Hub (server/api/version.get.ts): said on every page load, with the command that
// updates to it. The command publishes the same port, so this browser's data is still here afterwards.
type Update = { version: string, command: string, self?: boolean }
const update = ref<Update | null>(null)
onMounted(async () => {
  const port = location.port || (location.protocol === 'https:' ? '443' : '80')
  update.value = await $fetch<Update | null>('/api/version', { query: { port } }).catch(() => null)
})
const toast = useToast()
// The button: the server downloads the new code and restarts on it (server/api/update.post.ts); the page
// waits until it answers with that version, then loads it.
const updating = ref(false)
async function installUpdate() {
  updating.value = true
  try {
    const { version } = await $fetch<{ version: string }>('/api/update', { method: 'POST', headers: { 'X-Requested-With': 'financebites' } })
    for (let i = 0; i < 120; i++) {
      await new Promise(r => setTimeout(r, 1000))
      const info = await $fetch<{ version: string | null }>('/api/native/info').catch(() => null)
      if (info?.version === version) return location.reload()
    }
    throw new Error(t('El servidor no ha vuelto con la versión nueva: recarga la página en un momento'))
  } catch (e: any) {
    updating.value = false
    toast.add({ title: t('No se pudo actualizar'), description: e?.data?.statusMessage || e?.message, color: 'error', icon: 'i-lucide-circle-alert' })
  }
}
const copyUpdate = () => navigator.clipboard.writeText(update.value!.command).then(
  () => toast.add({ title: t('Comando copiado'), color: 'success', icon: 'i-lucide-check' }),
  () => toast.add({ title: t('No se pudo copiar: selecciónalo y cópialo'), color: 'error', icon: 'i-lucide-circle-alert' })
)
// Lite: the user's own payslips (not the demo's), as Ajustes › Exportar copia saves them.
const backup = () => download('nominas.json', localStorage.getItem('fb:payslips') || '[]')

// Drop files anywhere: with the payslips dialog open (or in lite, payslips only) they're payslips (UploadModal takes
// them from `dropped`); otherwise DropSort asks the AI what they are, or the user says. With another dialog open,
// that one takes them (StatementImport, BrokerImport, DropSort) or nothing does: never the payslips' behind it.
const dropped = useState<File[]>('dropped', () => [])
const sorting = useState<File[]>('sorting', () => [])
const dragging = ref(false)
let depth = 0 // dragenter and dragleave fire for every element crossed
const withFiles = (e: DragEvent) => Boolean(e.dataTransfer?.types.includes('Files'))
const inDialog = () => !uploading.value && Boolean(document.querySelector('[role=dialog]'))
const listeners = {
  dragenter: (e: DragEvent) => { if (withFiles(e)) { depth++; dragging.value = !inDialog() } },
  dragleave: (e: DragEvent) => { if (withFiles(e) && --depth <= 0) { depth = 0; dragging.value = false } },
  dragover: (e: DragEvent) => { if (withFiles(e)) e.preventDefault() },
  drop: (e: DragEvent) => {
    depth = 0
    dragging.value = false
    if (!withFiles(e) || e.defaultPrevented) return // a dialog's own drop zone took it
    e.preventDefault() // else the browser opens the file
    if (inDialog()) return
    const files = [...e.dataTransfer!.files]
    if (lite || uploading.value) {
      dropped.value = files
      uploading.value = true
    } else sorting.value = files
  }
}
onMounted(() => Object.entries(listeners).forEach(([type, f]) => window.addEventListener(type, f as EventListener)))
onBeforeUnmount(() => Object.entries(listeners).forEach(([type, f]) => window.removeEventListener(type, f as EventListener)))

// The sections (useNav): the sidebar here, the tab bar on phones (AppTabBar), ⌘K everywhere.
const { s: sections, sidebar } = useNav()
const { add, items: addItems, banking } = useAdd()

// «Añadir» from anywhere: the account sheets live here, so the menu works on every page (Cuentas has its own too).
const accountsData = lite ? undefined : useAccounts()
watch(() => accountsData?.data.value.banking, (b) => { banking.value = Boolean(b) }, { immediate: true })
const addOpen = (what: AddWhat) => computed({ get: () => add.value === what, set: (v) => { add.value = v ? what : null } })
const importOpen = addOpen('import')
const brokerOpen = addOpen('broker')
const bankOpen = addOpen('bank')
const accountOpen = addOpen('account')
const refreshAccounts = () => accountsData?.refresh()
const portfolios = computed(() => (accountsData?.accounts.value ?? []).filter(a => a.type === 'brokerage' && !a.archived).map(a => ({ id: a.id, name: a.customName || a.name, provider: a.provider })))

// ⌘K: every section and action, and (with accounts) a search through the movements.
const searchTerm = ref('')
const groups = computed(() => [
  ...(!lite && searchTerm.value.trim()
    ? [{ id: 'search', ignoreFilter: true, items: [{ label: t('Buscar «{q}» en movimientos', { q: searchTerm.value.trim() }), icon: 'i-lucide-search', to: { path: '/movimientos', query: { q: searchTerm.value.trim() } } }] }]
    : []),
  { id: 'go', label: t('Ir a'), items: (lite ? ['inicio', 'nominas', 'desglose', 'renta', 'asistente', 'tableros', 'ajustes'] as const : Object.keys(sections) as (keyof typeof sections)[]).map(k => ({ label: sections[k].label, description: sections[k].hint, icon: sections[k].icon, to: sections[k].to })) },
  { id: 'actions', label: t('Acciones|comandos'), items: [...addItems.value, { label: t('Nueva conversación'), icon: 'i-lucide-message-circle-plus', to: '/asistente' }] }
])

const menu = computed<DropdownMenuItem[][]>(() => {
  const theme: DropdownMenuItem = {
    label: colorMode.value === 'dark' ? t('Tema claro') : t('Tema oscuro'),
    icon: colorMode.value === 'dark' ? 'i-lucide-sun' : 'i-lucide-moon',
    onSelect: () => { colorMode.preference = colorMode.value === 'dark' ? 'light' : 'dark' }
  }
  // Lite: no account; the data is in this browser.
  if (lite) return [[{ label: t('Ajustes'), icon: 'i-lucide-settings', to: '/ajustes' }, theme]]
  return [
    [{ label: user.value?.email, type: 'label' }],
    [{ label: t('Ajustes'), icon: 'i-lucide-settings', to: '/account' }, theme],
    [{ label: t('Cerrar sesión'), icon: 'i-lucide-log-out', onSelect: logout }]
  ]
})
</script>

<template>
  <!-- data-vaul-drawer-wrapper: the app scales back behind a bottom sheet (AppSheet), as native sheets do. -->
  <UDashboardGroup unit="rem" data-vaul-drawer-wrapper>
    <UDashboardSidebar
      collapsible
      resizable
      :min-size="14"
      :default-size="16"
      class="app-sidebar"
    >
      <template #header="{ collapsed }">
        <AppLogo :collapsed="collapsed" />
      </template>

      <template #default="{ collapsed }">
        <div class="mb-3 flex gap-1.5" :class="{ 'flex-col': collapsed }">
          <UDropdownMenu v-if="!lite" :items="addItems" :content="{ align: 'start' }" :ui="{ content: 'w-80' }">
            <UButton
              icon="i-lucide-plus"
              :label="collapsed ? undefined : uploadStatus ? t('Leyendo nóminas… {status}', { status: uploadStatus }) : t('Añadir')"
              :square="collapsed"
              :loading="!!uploadStatus"
              :aria-label="t('Añadir')"
              size="lg"
              block
              class="shadow-sm"
            />
          </UDropdownMenu>
          <UButton
            v-else
            icon="i-lucide-upload"
            :label="collapsed ? undefined : uploadStatus ? t('Leyendo nóminas… {status}', { status: uploadStatus }) : t('Subir nóminas')"
            :square="collapsed"
            :loading="!!uploadStatus"
            :aria-label="uploadStatus ? t('Leyendo nóminas, {status} listas', { status: uploadStatus }) : t('Subir nóminas')"
            size="lg"
            block
            class="shadow-sm"
            @click="uploading = true"
          />
          <UDashboardSearchButton :collapsed="true" :label="t('Buscar')" :aria-label="t('Buscar')" color="neutral" variant="outline" size="lg" class="shrink-0 justify-center" :class="collapsed ? 'w-full' : ''" />
        </div>
        <UNavigationMenu
          :collapsed="collapsed"
          :items="sidebar"
          orientation="vertical"
          tooltip
          :ui="{
            label: 'px-2.5 pt-1 pb-1 text-[0.6875rem] font-medium uppercase tracking-[0.08em] text-dimmed',
            link: 'py-2 rounded-lg before:rounded-lg text-[0.9375rem] data-active:before:bg-default data-active:before:ring data-active:before:ring-default data-active:before:shadow-(--app-card-shadow)',
            separator: 'h-3 bg-transparent'
          }"
        />
        <!-- The demo, said where it can't be missed, with the way out. -->
        <div v-if="demo?.on.value" class="mt-auto">
          <UTooltip v-if="collapsed" :text="t('Salir de la demo')">
            <UButton icon="i-lucide-flask-conical-off" color="warning" variant="soft" square block :aria-label="t('Salir de la demo')" @click="demo.stop" />
          </UTooltip>
          <div v-else class="rounded-xl bg-warning/10 p-3 ring ring-warning/20">
            <p class="flex items-center gap-1.5 text-sm font-medium text-highlighted">
              <UIcon name="i-lucide-flask-conical" class="size-4 text-warning" />{{ t('Modo demo') }}
            </p>
            <p class="mt-0.5 text-xs text-muted">
              {{ t('Nóminas de ejemplo. Las tuyas siguen guardadas.') }}
            </p>
            <UButton :label="t('Salir de la demo')" color="warning" variant="soft" size="sm" block class="mt-2.5" @click="demo.stop" />
          </div>
        </div>
      </template>

      <template #footer="{ collapsed }">
        <UDropdownMenu :items="menu" :content="{ align: 'start', side: 'top' }" class="w-full">
          <UButton
            :avatar="lite ? { icon: 'i-lucide-hard-drive' } : { alt: name }"
            :label="collapsed ? undefined : name"
            :trailing-icon="collapsed ? undefined : 'i-lucide-chevrons-up-down'"
            color="neutral"
            variant="ghost"
            :square="collapsed"
            block
            class="data-[state=open]:bg-elevated"
          />
        </UDropdownMenu>
      </template>
    </UDashboardSidebar>

    <slot />

    <AppTabBar />

    <UploadModal v-model:open="uploading" />
    <UDashboardSearch v-model:search-term="searchTerm" :groups="groups" :placeholder="t('Busca una sección, una acción o un movimiento…')" />
    <template v-if="!lite">
      <StatementImport v-model:open="importOpen" :accounts="accountsData!.accounts.value" @done="refreshAccounts" />
      <BrokerImport v-model:open="brokerOpen" :portfolios="portfolios" @done="refreshNuxtData()" />
      <DropSort />
      <BankConnect v-if="banking" v-model:open="bankOpen" />
      <AccountForm v-model:open="accountOpen" @saved="refreshAccounts" />
    </template>

    <UAlert
      v-if="update"
      :title="t('Hay una versión nueva de FinBites ({version})', { version: update.version })"
      icon="i-lucide-circle-arrow-up"
      color="info"
      variant="subtle"
      close
      :actions="lite ? [{ label: t('Exportar copia (JSON)'), icon: 'i-lucide-download', color: 'neutral', variant: 'outline', onClick: backup }] : undefined"
      class="fixed right-4 bottom-[calc(var(--tabbar)+1rem)] z-50 w-[min(36rem,calc(100vw-2rem))] rounded-xl bg-default shadow-(--app-raised-shadow) lg:bottom-4"
      @update:open="update = null"
    >
      <template #description>
        <template v-if="update.self">
          <p>{{ t('Instálala desde aquí: la app se reinicia sola en unos segundos.') }}</p>
          <UButton :label="t('Actualizar ahora')" icon="i-lucide-refresh-cw" size="sm" :loading="updating" class="my-2" @click="installUpdate" />
          <p>{{ t('O, para renovar también la imagen de Docker, ejecuta esto en una terminal del ordenador donde corre:') }}</p>
        </template>
        <p v-else>{{ t('Para actualizar, ejecuta esto en una terminal del ordenador donde corre Docker:') }}</p>
        <div class="flex items-start gap-1 my-2">
          <pre class="flex-1 rounded-md bg-elevated p-2 text-xs whitespace-pre-wrap wrap-anywhere select-all"><code>{{ update.command }}</code></pre>
          <UButton icon="i-lucide-copy" size="sm" color="neutral" variant="ghost" :aria-label="t('Copiar el comando')" @click="copyUpdate" />
        </div>
        <p v-if="lite">
          {{ t('No se pierde nada: tus nóminas, ajustes y chats siguen en este navegador, en esta misma dirección, y tu sesión de ChatGPT, si la hay, pasa al nuevo contenedor.') }}
        </p>
        <p v-else>
          {{ t('No se pierde nada: los datos están en los volúmenes de Docker del proyecto financebites, y el comando los conserva.') }}
        </p>
      </template>
    </UAlert>

    <AppSheet
      v-if="lite"
      v-model:open="setup"
      :title="t('Bienvenido a FinBites')"
      :description="t('Tus nóminas se quedan en este navegador. Para leer los PDF y usar el Asistente, conecta tu IA.')"
      :dismissible="false"
      width="sm:max-w-xl"
    >
      <template #body>
        <AiForm @saved="setup = false" />
      </template>
      <template #footer>
        <UButton :label="t('Más tarde')" color="neutral" variant="ghost" @click="skipSetup" />
      </template>
    </AppSheet>

    <!-- Hidden over the assistant's prompt (data-dragging): a file dropped there is attached to the question, not uploaded. -->
    <div v-if="dragging" class="fixed inset-0 z-[100] pointer-events-none grid place-items-center bg-(--app-canvas)/80 backdrop-blur-sm [body:has([data-dragging=true])_&]:hidden">
      <div class="rounded-3xl border-2 border-dashed border-primary bg-default px-12 py-10 text-center shadow-(--app-raised-shadow)">
        <span class="mx-auto grid size-14 place-items-center rounded-2xl bg-primary/10">
          <UIcon name="i-lucide-file-up" class="size-7 text-primary" />
        </span>
        <p class="display mt-3 text-xl text-highlighted">
          {{ lite || uploading ? t('Suelta tus nóminas') : t('Suéltalo aquí') }}
        </p>
        <p class="text-sm text-muted">
          {{ lite || uploading ? t('PDF, o una copia JSON') : t('Nóminas, extractos del banco o del bróker') }}
        </p>
      </div>
    </div>
  </UDashboardGroup>
</template>
