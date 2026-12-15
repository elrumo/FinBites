<script setup lang="ts">
import type { DropdownMenuItem, NavigationMenuItem } from '@nuxt/ui'

const { user, logout } = useAuth()
const { lite } = useRuntimeConfig().public
const demo = lite ? useDemo() : undefined
const name = computed(() => lite ? (demo?.on.value ? 'Demo' : 'Este navegador') : user.value?.name || user.value?.email)
const colorMode = useColorMode()
const uploading = useState('upload', () => false)

const nav: NavigationMenuItem[] = [
  { label: 'Resumen', icon: 'i-lucide-layout-dashboard', to: '/' },
  { label: 'Nóminas', icon: 'i-lucide-file-text', to: '/nominas' },
  { label: 'Desglose', icon: 'i-lucide-chart-pie', to: '/desglose' },
  { label: 'Renta', icon: 'i-lucide-landmark', to: '/renta' },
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
  </UDashboardGroup>
</template>
