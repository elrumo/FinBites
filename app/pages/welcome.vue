<script setup lang="ts">
// The public front page of the full app: what it does, that it's open source, the Apple apps, and how to run your own.
// Signed-out visitors to / land here (middleware/auth.global.ts).
definePageMeta({ layout: 'site' })
const { t } = useI18n()
useSeoMeta({
  title: t('financeBites: tus nóminas, analizadas en tu servidor'),
  description: t('Sube los PDF de tus nóminas y entiende a dónde va tu bruto, cómo cambia cada año y cuánto te devolverá la renta. De código abierto y en tu propio servidor.')
})

const features = [
  { icon: 'i-lucide-scan-text', title: t('Lee tus PDF y comprueba que cuadran'), description: t('Arrastra las nóminas que te da tu empresa, una o cien. La IA saca cada concepto e importe y comprueba que el bruto menos las deducciones da tu líquido.') },
  { icon: 'i-lucide-shield-check', title: t('Sin tu IBAN ni tu DNI'), description: t('Antes de que el texto llegue a la IA, el servidor quita tu IBAN y tu DNI o NIE. Y la IA la eliges tú, también una que corra en tu casa.') },
  { icon: 'i-lucide-chart-pie', title: t('A dónde va tu bruto'), description: t('IRPF, Seguridad Social, retribución en especie y lo que te queda, mes a mes y año a año, con lo que ha cambiado.') },
  { icon: 'i-lucide-landmark', title: t('Tu renta, estimada'), description: t('Calcula cuánto te devolverán o tendrás que pagar en la declaración, y te pregunta lo que tus nóminas no dicen.') },
  { icon: 'i-lucide-sparkles', title: t('Un asistente que conoce tus nóminas'), description: t('Pregúntale con tus palabras. Busca cotizaciones y tipos de cambio por su cuenta y recuerda lo que le cuentas, como el descuento de tu plan de acciones.') },
  { icon: 'i-lucide-layout-grid', title: t('Tableros a tu medida'), description: t('Pide el gráfico o la tabla que necesitas y la IA te monta un tablero con tus datos.') }
]

const modes = [
  { icon: 'i-lucide-cloud', title: t('Sola, con iCloud'), description: t('Tus nóminas se guardan en tu dispositivo y se sincronizan con tu iCloud privado entre iPhone, iPad y Mac. Sin cuentas ni servidores. Apple Intelligence las lee en el propio dispositivo o, si hace falta, con Private Cloud Compute.') },
  { icon: 'i-lucide-server', title: t('Con tu servidor de financeBites'), description: t('Entra con tu cuenta y verás las mismas nóminas que en la web. Abre al instante, funciona sin conexión y sube tus cambios cuando vuelve la red. Puede usar la IA de tu servidor.') }
]

const extras = [
  { icon: 'i-lucide-layout-panel-top', label: t('Widgets: líquido del mes, renta estimada y este año') },
  { icon: 'i-lucide-scan-line', label: t('Escanea nóminas en papel con la cámara') },
  { icon: 'i-lucide-share', label: t('Comparte un PDF desde cualquier app') },
  { icon: 'i-lucide-search', label: t('Atajos, Siri y Spotlight') },
  { icon: 'i-lucide-scan-face', label: t('Bloqueo con Face ID o Touch ID') },
  { icon: 'i-lucide-key-round', label: t('También con tu propia IA: OpenAI, Anthropic, Ollama…') }
]

const openSource = [
  { icon: 'i-lucide-github', title: t('Todo en un repositorio'), description: t('La web en Nuxt, el servidor y la app nativa en SwiftUI, en GitHub.') },
  { icon: 'i-lucide-container', title: t('Imágenes en Docker Hub'), description: t('Para amd64 y arm64: un servidor, un NAS o tu Mac.') },
  { icon: 'i-lucide-bot', title: t('La IA que tú elijas'), description: t('OpenAI, Anthropic, OpenRouter, LiteLLM, Ollama o LM Studio. Con un modelo local, tus nóminas no salen de casa.') }
]

// The hero's picture: the app's own stat cards with made-up figures, and a year of net pay.
const bars = [62, 64, 63, 66, 65, 100, 67, 68, 66, 69, 70, 100]
</script>

<template>
  <div>
    <UPageHero
      orientation="horizontal"
      :ui="{ container: 'py-16 sm:py-24 lg:py-28', title: 'display text-4xl sm:text-6xl', description: 'text-lg text-muted' }"
    >
      <template #headline>
        <UBadge :label="t('De código abierto · En tu servidor')" icon="i-lucide-lock-keyhole" color="primary" variant="subtle" size="lg" />
      </template>
      <template #title>
        {{ t('Tus nóminas, analizadas.') }} <span class="text-primary">{{ t('En tu servidor.') }}</span>
      </template>
      <template #description>
        {{ t('Sube los PDF de tus nóminas y financeBites te enseña a dónde va tu bruto, cómo cambia cada año y cuánto te devolverá la renta. En un servidor tuyo, sin anuncios y sin dar tus datos a nadie que no elijas.') }}
      </template>
      <template #links>
        <UButton to="/self-hosting" :label="t('Instálalo en tu servidor')" trailing-icon="i-lucide-arrow-right" size="xl" />
        <UButton to="#apple" :label="t('App para iPhone y Mac')" icon="i-lucide-apple" color="neutral" variant="outline" size="xl" />
      </template>

      <figure class="surface overflow-hidden" :aria-label="t('Vista de la app con datos de ejemplo')">
        <div class="flex items-center gap-1.5 border-b border-default px-4 py-3" aria-hidden="true">
          <span class="dot bg-accented" /><span class="dot bg-accented" /><span class="dot bg-accented" />
          <span class="ml-3 eyebrow">{{ t('Resumen') }} · 2026</span>
        </div>
        <div class="space-y-3 bg-(--app-canvas) p-4 sm:p-5">
          <div class="grid grid-cols-2 gap-3">
            <StatCard :label="t('Líquido del mes')" value="2.384,52 €" :hint="`+3,1 % ${t('vs año anterior')}`" icon="i-lucide-wallet" tone="success" />
            <StatCard :label="t('Renta estimada')" value="412,30 €" :hint="t('A devolver')" icon="i-lucide-landmark" />
          </div>
          <div class="surface p-4 sm:p-5">
            <p class="card-title">{{ t('Líquido por mes') }}</p>
            <p class="card-hint">{{ t('Junio y diciembre, con paga extra') }}</p>
            <div class="mt-4 flex h-28 items-end gap-1.5" aria-hidden="true">
              <span
                v-for="(h, i) in bars"
                :key="i"
                class="flex-1 rounded-t-sm"
                :class="h === 100 ? 'bg-(--chart-1)' : 'bg-(--chart-1)/45'"
                :style="{ height: `${h}%` }"
              />
            </div>
          </div>
        </div>
        <figcaption class="border-t border-default px-4 py-2.5 text-xs text-muted">
          {{ t('Datos de ejemplo') }}
        </figcaption>
      </figure>
    </UPageHero>

    <UPageSection
      id="funciones"
      :headline="t('Funciones')"
      :title="t('Todo lo que dice tu nómina, por fin claro')"
      :description="t('De un montón de PDF a respuestas: cuánto cobras, cuánto pagas y por qué.')"
      :features="features"
      :ui="{ root: 'scroll-mt-16', title: 'display', features: 'gap-6 lg:gap-8' }"
    />

    <div class="border-y border-default bg-default">
      <UPageSection
        id="apple"
        orientation="horizontal"
        :headline="t('iPhone, iPad y Mac')"
        :title="t('FinBites, la app nativa')"
        :description="t('Lo mismo que la web, hecho en SwiftUI para iPhone, iPad y Mac. Úsala sola, con tus datos en iCloud y la IA de Apple, o conectada a tu servidor. Puedes pasar tus datos de un sitio a otro cuando quieras.')"
        :ui="{ root: 'scroll-mt-16', title: 'display', container: 'lg:items-start' }"
      >
        <template #links>
          <div class="space-y-2">
            <UButton
              :to="TESTFLIGHT_URL"
              target="_blank"
              :label="t('Prueba la beta en TestFlight')"
              icon="i-lucide-apple"
              size="xl"
            />
            <p class="text-sm text-muted">
              {{ t('iPhone, iPad y Mac, con iOS 26.4 o macOS 26.4 o posterior.') }}
            </p>
          </div>
        </template>

        <template #body>
          <ul class="grid gap-x-6 gap-y-3 sm:grid-cols-2">
            <li v-for="e in extras" :key="e.label" class="flex items-start gap-2.5 text-sm text-toned">
              <UIcon :name="e.icon" class="mt-0.5 size-4 shrink-0 text-primary" aria-hidden="true" />{{ e.label }}
            </li>
          </ul>
        </template>

        <div class="grid gap-4">
          <UPageCard
            v-for="m in modes"
            :key="m.title"
            :icon="m.icon"
            :title="m.title"
            :description="m.description"
            variant="outline"
            :ui="{ root: 'bg-(--app-canvas)', title: 'text-base', description: 'text-sm' }"
          />
          <p class="flex items-start gap-2 px-1 text-sm text-muted">
            <UIcon name="i-lucide-info" class="mt-0.5 size-4 shrink-0" aria-hidden="true" />
            {{ t('Con iCloud no hay ningún servidor de financeBites de por medio: tus nóminas van de tu dispositivo a tu iCloud.') }}
          </p>
        </div>
      </UPageSection>
    </div>

    <UPageSection
      id="codigo-abierto"
      :headline="t('Código abierto')"
      :title="t('Todo el código, a la vista')"
      :description="t('La web, el servidor y la app de iPhone y Mac son de código abierto. Léelo, cámbialo y ejecútalo donde quieras: tus nóminas son demasiado personales para dejarlas en una caja negra.')"
      :features="openSource"
      :links="[
        { label: t('Ver el código en GitHub'), to: GITHUB_URL, target: '_blank', icon: 'i-lucide-github', color: 'neutral' },
        { label: t('Guía de autoalojamiento'), to: '/self-hosting', color: 'neutral', variant: 'outline', trailingIcon: 'i-lucide-arrow-right' }
      ]"
      :ui="{ root: 'scroll-mt-16', title: 'display', features: 'gap-6 lg:gap-8' }"
    />

    <UContainer class="pb-16 sm:pb-24">
      <div class="surface grid gap-8 p-6 sm:p-10 lg:grid-cols-2 lg:items-center">
        <div>
          <h2 class="display text-3xl text-highlighted sm:text-4xl">
            {{ t('En marcha con un comando') }}
          </h2>
          <p class="mt-4 text-muted">
            {{ t('La versión completa trae cuentas, base de datos y la conexión con la app. Lite es un solo contenedor que guarda todo en tu navegador.') }}
          </p>
          <UButton to="/self-hosting" :label="t('Lee la guía')" trailing-icon="i-lucide-arrow-right" size="lg" class="mt-6" />
        </div>
        <div class="space-y-4 min-w-0">
          <div>
            <p class="eyebrow mb-2">{{ t('Completa') }}</p>
            <CodeBlock code="docker compose -f oci://docker.io/elrumo/financebites-compose up -d" />
          </div>
          <div>
            <p class="eyebrow mb-2">{{ t('Lite') }}</p>
            <CodeBlock code="docker run -d --name financebites -p 3000:3000 --restart unless-stopped -v financebites-data:/app/.data elrumo/financebites-lite" />
          </div>
        </div>
      </div>
    </UContainer>
  </div>
</template>
