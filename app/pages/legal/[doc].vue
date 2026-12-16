<script setup lang="ts">
// /legal/privacidad and /legal/terminos: the policy and terms published in HelpBites (server/api/legal), shown here
// in the app's own type. Public, like the landing page; `?lang=en` for another language when there is one.
definePageMeta({ layout: false })
const route = useRoute()
const SLUGS: Record<string, string> = { privacidad: 'privacy', terminos: 'terms' }
const base = SLUGS[String(route.params.doc)]
if (!base) throw createError({ statusCode: 404, statusMessage: 'Página no encontrada', fatal: true })
const lang = computed(() => typeof route.query.lang === 'string' && /^[a-z]{2}$/.test(route.query.lang) ? route.query.lang : '')

type Doc = { title: string, tldr: string, effectiveDate: string, version: number, locale: string, markdown: string, translations: { locale: string, slug: string }[] }
const { data: doc, error } = await useFetch<Doc>(() => `/api/legal/${base}${lang.value && `-${lang.value}`}`)
const fallback = base === 'privacy' ? 'Política de privacidad' : 'Términos y condiciones'
useHead({ title: () => `${doc.value?.title || fallback} · financeBites` })

const LANGS: Record<string, string> = { es: 'Español', en: 'English', ca: 'Català', fr: 'Français', de: 'Deutsch', pt: 'Português', it: 'Italiano' }
const en = computed(() => doc.value?.locale === 'en')
const since = computed(() => doc.value?.effectiveDate ? new Date(doc.value.effectiveDate).toLocaleDateString(en.value ? 'en-GB' : 'es-ES', { day: 'numeric', month: 'long', year: 'numeric' }) : '')
const other = (slug: string) => ({ query: { lang: slug.split('-')[1] || undefined } })
</script>

<template>
  <div class="min-h-dvh bg-(--app-canvas) px-4 pt-[max(2rem,var(--safe-top))] pb-[max(3rem,var(--safe-bottom))]">
    <article class="mx-auto max-w-3xl space-y-6">
      <header class="flex items-center justify-between gap-4">
        <AppLogo />
        <nav class="flex gap-3 text-sm">
          <ULink v-for="t in doc?.translations || []" :key="t.slug" :to="other(t.slug)" :lang="t.locale" class="text-muted hover:text-highlighted">
            {{ LANGS[t.locale] || t.locale.toUpperCase() }}
          </ULink>
        </nav>
      </header>

      <UAlert
        v-if="error"
        :color="error.statusCode === 404 ? 'neutral' : 'error'"
        variant="subtle"
        icon="i-lucide-file-clock"
        :title="fallback"
        :description="error.statusCode === 404 ? 'Aún no está publicado. Vuelve en unos días.' : 'No se pudo cargar: inténtalo en un rato.'"
      />

      <div v-else-if="doc" class="surface space-y-6 p-6 sm:p-10">
        <div class="space-y-2">
          <h1 class="display text-3xl text-highlighted sm:text-4xl">
            {{ doc.title }}
          </h1>
          <p class="text-sm text-muted">
            {{ en ? 'Version' : 'Versión' }} {{ doc.version }}<template v-if="since">
              · {{ en ? 'in force since' : 'en vigor desde el' }} {{ since }}
            </template>
          </p>
        </div>
        <p v-if="doc.tldr" class="rounded-xl bg-elevated/60 p-4 text-sm text-toned">
          {{ doc.tldr }}
        </p>
        <Markdown :value="doc.markdown" class="legal" />
      </div>
    </article>
  </div>
</template>
