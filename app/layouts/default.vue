<script setup lang="ts">
import type { DropdownMenuItem, NavigationMenuItem } from '@nuxt/ui'

const { user, logout } = useAuth()
const { lite } = useRuntimeConfig().public
const demo = lite ? useDemo() : undefined
const name = computed(() => lite ? (demo?.on.value ? 'Demo' : 'Este navegador') : user.value?.name || user.value?.email)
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
type Update = { version: string, command: string }
const update = ref<Update | null>(null)
onMounted(async () => {
  const port = location.port || (location.protocol === 'https:' ? '443' : '80')
  update.value = await $fetch<Update | null>('/api/version', { query: { port } }).catch(() => null)
})
const toast = useToast()
const copyUpdate = () => navigator.clipboard.writeText(update.value!.command).then(
  () => toast.add({ title: 'Comando copiado', color: 'success', icon: 'i-lucide-check' }),
  () => toast.add({ title: 'No se pudo copiar: selecciónalo y cópialo', color: 'error', icon: 'i-lucide-circle-alert' })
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

const nav: NavigationMenuItem[] = [
  { label: 'Resumen', icon: 'i-lucide-layout-dashboard', to: '/' },
  { label: 'Nóminas', icon: 'i-lucide-file-text', to: '/nominas' },
  { label: 'Desglose', icon: 'i-lucide-chart-pie', to: '/desglose' },
  { label: 'Renta', icon: 'i-lucide-landmark', to: '/renta' },
  { label: 'Tableros', icon: 'i-lucide-layout-grid', to: '/tableros' },
  { label: 'Asistente', icon: 'i-lucide-sparkles', to: '/asistente' }
]

const menu = computed<DropdownMenuItem[][]>(() => {
  const theme: DropdownMenuItem = {
    label: colorMode.value === 'dark' ? 'Tema claro' : 'Tema oscuro',
    icon: colorMode.value === 'dark' ? 'i-lucide-sun' : 'i-lucide-moon',
    onSelect: () => { colorMode.preference = colorMode.value === 'dark' ? 'light' : 'dark' }
  }
  // Lite: no account; the data is in this browser.
  if (lite) return [[{ label: 'Ajustes', icon: 'i-lucide-settings', to: '/ajustes' }, theme]]
  return [
    [{ label: user.value?.email, type: 'label' }],
    [{ label: 'Cuenta', icon: 'i-lucide-user-round', to: '/account' }, theme],
    [{ label: 'Cerrar sesión', icon: 'i-lucide-log-out', onSelect: logout }]
  ]
})
</script>

<template>
  <UDashboardGroup unit="rem">
    <UDashboardSidebar collapsible resizable :ui="{ footer: 'border-t border-default' }">
      <template #header="{ collapsed }">
        <AppLogo :collapsed="collapsed" />
      </template>

      <template #default="{ collapsed }">
        <UButton
          icon="i-lucide-upload"
          :label="collapsed ? undefined : uploadStatus ? `Leyendo nóminas… ${uploadStatus}` : 'Subir nóminas'"
          :square="collapsed"
          :loading="!!uploadStatus"
          :aria-label="uploadStatus ? `Leyendo nóminas, ${uploadStatus} listas` : 'Subir nóminas'"
          block
          @click="uploading = true"
        />
        <UNavigationMenu :collapsed="collapsed" :items="nav" orientation="vertical" tooltip />
        <ChatList v-if="!collapsed" />
        <UTooltip v-if="demo?.on.value" text="Estás viendo nóminas de ejemplo; las tuyas siguen guardadas" :disabled="collapsed">
          <UButton
            icon="i-lucide-flask-conical-off"
            :label="collapsed ? undefined : 'Salir de la demo'"
            :square="collapsed"
            aria-label="Salir de la demo"
            color="warning"
            variant="soft"
            block
            class="mt-auto"
            @click="demo.stop"
          />
        </UTooltip>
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

    <UploadModal v-model:open="uploading" />

    <UAlert
      v-if="update"
      :title="`Hay una versión nueva de financeBites (${update.version})`"
      icon="i-lucide-circle-arrow-up"
      color="info"
      variant="subtle"
      close
      :actions="lite ? [{ label: 'Exportar copia (JSON)', icon: 'i-lucide-download', color: 'neutral', variant: 'outline', onClick: backup }] : undefined"
      class="fixed bottom-4 right-4 z-50 w-[min(36rem,calc(100vw-2rem))] shadow-lg"
      @update:open="update = null"
    >
      <template #description>
        <p>Para actualizar, ejecuta esto en una terminal del ordenador donde corre Docker:</p>
        <div class="flex items-start gap-1 my-2">
          <pre class="flex-1 rounded bg-elevated p-2 text-xs whitespace-pre-wrap wrap-anywhere select-all"><code>{{ update.command }}</code></pre>
          <UButton icon="i-lucide-copy" size="sm" color="neutral" variant="ghost" aria-label="Copiar el comando" @click="copyUpdate" />
        </div>
        <p v-if="lite">
          No se pierde nada: tus nóminas, ajustes y chats siguen en este navegador, en esta misma dirección, y tu sesión de ChatGPT, si la hay, pasa al nuevo contenedor.
        </p>
        <p v-else>
          No se pierde nada: los datos están en los volúmenes de Docker del proyecto financebites, y el comando los conserva.
        </p>
      </template>
    </UAlert>

    <UModal
      v-if="lite"
      v-model:open="setup"
      title="Bienvenido a financeBites"
      description="Tus nóminas se quedan en este navegador. Para leer los PDF y usar el Asistente, conecta tu IA."
      :dismissible="false"
    >
      <template #body>
        <AiForm @saved="setup = false" />
      </template>
      <template #footer>
        <UButton label="Más tarde" color="neutral" variant="ghost" @click="skipSetup" />
      </template>
    </UModal>

    <!-- Hidden over the assistant's prompt (data-dragging): a file dropped there is attached to the question, not uploaded. -->
    <div v-if="dragging" class="fixed inset-0 z-[100] pointer-events-none grid place-items-center bg-default/80 backdrop-blur-sm [body:has([data-dragging=true])_&]:hidden">
      <div class="rounded-xl border-2 border-dashed border-primary px-10 py-8 text-center">
        <UIcon name="i-lucide-file-up" class="size-10 text-primary" />
        <p class="mt-2 font-medium">
          Suelta tus nóminas
        </p>
        <p class="text-sm text-muted">
          PDF, o una copia JSON
        </p>
      </div>
    </div>
  </UDashboardGroup>
</template>
