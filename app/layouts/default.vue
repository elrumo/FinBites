<script setup lang="ts">
import type { DropdownMenuItem, NavigationMenuItem } from '@nuxt/ui'

const { user, logout } = useAuth()
const colorMode = useColorMode()
const uploading = useState('upload', () => false)

const nav: NavigationMenuItem[] = [
  { label: 'Resumen', icon: 'i-lucide-layout-dashboard', to: '/' },
  { label: 'Nóminas', icon: 'i-lucide-file-text', to: '/nominas' },
  { label: 'Desglose', icon: 'i-lucide-chart-pie', to: '/desglose' },
  { label: 'Renta', icon: 'i-lucide-landmark', to: '/renta' },
  { label: 'Asistente', icon: 'i-lucide-sparkles', to: '/asistente' }
]

const menu = computed<DropdownMenuItem[][]>(() => [
  [{ label: user.value?.email, type: 'label' }],
  [
    { label: 'Cuenta', icon: 'i-lucide-user-round', to: '/account' },
    {
      label: colorMode.value === 'dark' ? 'Tema claro' : 'Tema oscuro',
      icon: colorMode.value === 'dark' ? 'i-lucide-sun' : 'i-lucide-moon',
      onSelect: () => { colorMode.preference = colorMode.value === 'dark' ? 'light' : 'dark' }
    }
  ],
  [{ label: 'Cerrar sesión', icon: 'i-lucide-log-out', onSelect: logout }]
])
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
      </template>

      <template #footer="{ collapsed }">
        <UDropdownMenu :items="menu" :content="{ align: 'start', side: 'top' }" class="w-full">
          <UButton
            :avatar="{ alt: user?.name || user?.email }"
            :label="collapsed ? undefined : user?.name || user?.email"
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
