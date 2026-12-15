<script setup lang="ts">
import type { DropdownMenuItem, NavigationMenuItem } from '@nuxt/ui'

const { user, logout } = useAuth()
const { lite } = useRuntimeConfig().public
const demo = lite ? useDemo() : undefined
const name = computed(() => lite ? (demo?.on.value ? 'Demo' : 'Este navegador') : user.value?.name || user.value?.email)
const colorMode = useColorMode()
const uploading = useState('upload', () => false)

// Lite, first run: set up the AI (skippable; Ajustes has the same form).
const route = useRoute()
const setup = ref(false)
onMounted(() => {
  setup.value = lite && !readAi().models.length && !localStorage.getItem('fb:setup-skipped') && route.path !== '/ajustes' && !demo?.on.value
})
function skipSetup() {
  localStorage.setItem('fb:setup-skipped', '1')
  setup.value = false
}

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
          :label="collapsed ? undefined : 'Subir nóminas'"
          :square="collapsed"
          aria-label="Subir nóminas"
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
