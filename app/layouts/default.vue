<script setup lang="ts">
import type { DropdownMenuItem, NavigationMenuItem } from '@nuxt/ui'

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

// Drop files anywhere to upload them (UploadModal takes them from `dropped`).
const dropped = useState<File[]>('dropped', () => [])
const dragging = ref(false)
let depth = 0 // dragenter and dragleave fire for every element crossed
const withFiles = (e: DragEvent) => Boolean(e.dataTransfer?.types.includes('Files'))
const listeners = {
  dragenter: (e: DragEvent) => { if (withFiles(e)) { depth++; dragging.value = true } },
  dragleave: (e: DragEvent) => { if (withFiles(e) && --depth <= 0) { depth = 0; dragging.value = false } },
  dragover: (e: DragEvent) => { if (withFiles(e)) e.preventDefault() },
  drop: (e: DragEvent) => {
    depth = 0
    dragging.value = false
    if (!withFiles(e) || e.defaultPrevented) return // the upload dialog's own drop zone took it
    e.preventDefault()
    dropped.value = [...e.dataTransfer!.files]
    uploading.value = true
  }
}
onMounted(() => Object.entries(listeners).forEach(([type, f]) => window.addEventListener(type, f as EventListener)))
onBeforeUnmount(() => Object.entries(listeners).forEach(([type, f]) => window.removeEventListener(type, f as EventListener)))

// The sections, grouped by what they're for. Phones get the same ones in the tab bar (AppTabBar).
const nav: NavigationMenuItem[][] = [
  [
    { label: t('Tu dinero'), type: 'label' },
    { label: t('Resumen'), icon: 'i-lucide-house', to: '/' },
    // Lite has no accounts or movements (yet): its data is payslips in this browser.
    ...(lite ? [] : [{ label: t('Cuentas'), icon: 'i-lucide-wallet', to: '/cuentas' }, { label: t('Movimientos'), icon: 'i-lucide-arrow-left-right', to: '/movimientos' }, { label: t('Análisis'), icon: 'i-lucide-chart-column', to: '/analisis' }, { label: t('Inversiones'), icon: 'i-lucide-chart-candlestick', to: '/inversiones' }]),
    { label: t('Nóminas'), icon: 'i-lucide-receipt-text', to: '/nominas' },
    { label: t('Desglose'), icon: 'i-lucide-chart-pie', to: '/desglose' }
  ],
  [
    { label: t('Impuestos'), type: 'label' },
    { label: t('Renta'), icon: 'i-lucide-landmark', to: '/renta' }
  ],
  [
    { label: t('Con IA'), type: 'label' },
    { label: t('Asistente'), icon: 'i-lucide-sparkles', to: '/asistente' },
    { label: t('Tableros'), icon: 'i-lucide-layout-grid', to: '/tableros' }
  ],
  // Lite: the AI and the data in this browser; full: the account (and the server, for admins).
  [{ label: t('Ajustes'), icon: 'i-lucide-settings', to: lite ? '/ajustes' : '/account' }]
]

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
        <UButton
          icon="i-lucide-upload"
          :label="collapsed ? undefined : uploadStatus ? t('Leyendo nóminas… {status}', { status: uploadStatus }) : t('Subir nóminas')"
          :square="collapsed"
          :loading="!!uploadStatus"
          :aria-label="uploadStatus ? t('Leyendo nóminas, {status} listas', { status: uploadStatus }) : t('Subir nóminas')"
          size="lg"
          block
          class="mb-3 shadow-sm"
          @click="uploading = true"
        />
        <UNavigationMenu
          :collapsed="collapsed"
          :items="nav"
          orientation="vertical"
          tooltip
          :ui="{
            label: 'px-2.5 pt-1 pb-1 text-[0.6875rem] font-medium uppercase tracking-[0.08em] text-dimmed',
            link: 'py-2 rounded-lg before:rounded-lg text-[0.9375rem] data-active:before:bg-default data-active:before:ring data-active:before:ring-default data-active:before:shadow-(--app-card-shadow)',
            separator: 'h-3 bg-transparent'
          }"
        />
        <ChatList v-if="!collapsed" />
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
          {{ t('Suelta tus nóminas') }}
        </p>
        <p class="text-sm text-muted">
          {{ t('PDF, o una copia JSON') }}
        </p>
      </div>
    </div>
  </UDashboardGroup>
</template>
