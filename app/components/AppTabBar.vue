<script setup lang="ts">
// Phones and small tablets: the app's sections in a tab bar under the thumb, as native apps have them, and «Más»
// for the rest (Desglose, Tableros, settings, privacy, appearance). Larger screens have the sidebar instead.
const route = useRoute()
const { t } = useI18n()
const { user, logout } = useAuth()
const { lite } = useRuntimeConfig().public
const demo = lite ? useDemo() : undefined
const uploading = useState('upload', () => false)
const uploadStatus = useState('upload-status', () => '')
const more = ref(false)

const TABS = [
  { label: t('Resumen'), icon: 'i-lucide-house', to: '/' },
  { label: t('Nóminas'), icon: 'i-lucide-receipt-text', to: '/nominas' },
  { label: t('Renta'), icon: 'i-lucide-landmark', to: '/renta' },
  { label: t('Asistente'), icon: 'i-lucide-sparkles', to: '/asistente' }
]
const active = (to: string) => to === '/' ? route.path === '/' : route.path.startsWith(to)
const MORE = computed(() => [
  ...(lite ? [] : [
    { label: t('Cuentas'), hint: t('Tus bancos, tarjetas e inversiones'), icon: 'i-lucide-wallet', to: '/cuentas' },
    { label: t('Movimientos'), hint: t('Todo lo que entra y sale'), icon: 'i-lucide-arrow-left-right', to: '/movimientos' },
    { label: t('Análisis'), hint: t('A dónde va tu dinero, mes a mes'), icon: 'i-lucide-chart-column', to: '/analisis' },
    { label: t('Inversiones'), hint: t('Tus carteras, lo que valen y lo que han dado'), icon: 'i-lucide-chart-candlestick', to: '/inversiones' }
  ]),
  { label: t('Desglose'), hint: t('Cada concepto del año y tus acciones'), icon: 'i-lucide-chart-pie', to: '/desglose' },
  { label: t('Tableros'), hint: t('Paneles a medida que monta la IA'), icon: 'i-lucide-layout-grid', to: '/tableros' },
  lite
    ? { label: t('Ajustes'), hint: t('Tu IA y tus datos en este navegador'), icon: 'i-lucide-settings', to: '/ajustes' }
    : { label: t('Ajustes'), hint: user.value?.email || t('Tu cuenta y contraseña'), icon: 'i-lucide-settings', to: '/account' }
])
const moreActive = computed(() => MORE.value.some(m => active(m.to)))
const go = (to: string) => { more.value = false; navigateTo(to) }
const upload = () => { more.value = false; uploading.value = true }
watch(() => route.path, () => { more.value = false })
</script>

<template>
  <nav
    :aria-label="t('Secciones')"
    class="app-tabbar fixed inset-x-0 bottom-0 z-30 border-t border-default bg-default/80 pb-(--safe-bottom) backdrop-blur-xl backdrop-saturate-150 select-none lg:hidden"
  >
    <ul class="mx-auto grid h-(--tabbar-h) max-w-xl grid-cols-5 px-1">
      <li v-for="tab in TABS" :key="tab.to">
        <NuxtLink
          :to="tab.to"
          :aria-current="active(tab.to) ? 'page' : undefined"
          class="group flex h-full flex-col items-center justify-center gap-0.5 rounded-xl text-[0.6875rem] font-medium text-muted outline-primary focus-visible:outline-2 aria-[current=page]:text-highlighted"
        >
          <span class="grid h-7 w-12 place-items-center rounded-full transition-colors duration-200 group-aria-[current=page]:bg-primary/12 group-aria-[current=page]:text-primary">
            <UIcon :name="tab.icon" class="size-[1.3rem]" aria-hidden="true" />
          </span>
          {{ tab.label }}
        </NuxtLink>
      </li>
      <li>
        <button
          type="button"
          :aria-current="moreActive ? 'page' : undefined"
          aria-haspopup="dialog"
          class="group flex size-full flex-col items-center justify-center gap-0.5 rounded-xl text-[0.6875rem] font-medium text-muted outline-primary focus-visible:outline-2 aria-[current=page]:text-highlighted"
          @click="more = true"
        >
          <span class="relative grid h-7 w-12 place-items-center rounded-full transition-colors duration-200 group-aria-[current=page]:bg-primary/12 group-aria-[current=page]:text-primary">
            <UIcon name="i-lucide-layout-grid" class="size-[1.3rem]" aria-hidden="true" />
            <span v-if="demo?.on.value" class="absolute top-0.5 right-2.5 size-2 rounded-full bg-warning ring-2 ring-default" />
          </span>
          {{ t('Más') }}
        </button>
      </li>
    </ul>
  </nav>

  <AppSheet v-model:open="more" :title="t('Más')">
    <template #body>
      <div class="space-y-5">
        <UButton
          icon="i-lucide-upload"
          :label="uploadStatus ? t('Leyendo nóminas… {status}', { status: uploadStatus }) : t('Subir nóminas')"
          :loading="!!uploadStatus"
          size="xl"
          block
          class="rounded-xl"
          @click="upload"
        />

        <UAlert
          v-if="demo?.on.value"
          color="warning"
          variant="subtle"
          icon="i-lucide-flask-conical"
          :title="t('Modo demo')"
          :description="t('Estás viendo nóminas de ejemplo. Las tuyas siguen guardadas.')"
          :actions="[{ label: t('Salir de la demo'), color: 'warning', variant: 'solid', size: 'sm', onClick: () => { more = false; demo?.stop() } }]"
          class="rounded-xl"
        />

        <ul class="overflow-hidden rounded-xl bg-elevated/60 ring ring-default">
          <li v-for="m in MORE" :key="m.to" class="border-b border-default last:border-0">
            <button type="button" class="pressable flex w-full items-center gap-3 px-3.5 py-3 text-start active:bg-elevated" @click="go(m.to)">
              <span class="grid size-9 shrink-0 place-items-center rounded-lg bg-default text-primary ring ring-default">
                <UIcon :name="m.icon" class="size-[1.15rem]" />
              </span>
              <span class="min-w-0 flex-1">
                <span class="block font-medium text-highlighted">{{ m.label }}</span>
                <span class="block truncate text-xs text-muted">{{ m.hint }}</span>
              </span>
              <UIcon name="i-lucide-chevron-right" class="size-4 shrink-0 text-dimmed" />
            </button>
          </li>
        </ul>

        <section class="space-y-2">
          <h3 class="eyebrow px-1">
            {{ t('Preferencias') }}
          </h3>
          <AppPreferences class="overflow-hidden rounded-xl bg-elevated/60 ring ring-default" />
        </section>

        <UButton
          v-if="!lite"
          icon="i-lucide-log-out"
          :label="t('Cerrar sesión')"
          color="neutral"
          variant="soft"
          size="lg"
          block
          class="rounded-xl"
          @click="logout"
        />
      </div>
    </template>
  </AppSheet>
</template>
