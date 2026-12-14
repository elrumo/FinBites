<script setup lang="ts">
const { public: { appName } } = useRuntimeConfig()
const { user } = useAuth()
const { data: features } = useFetch<Record<string, any>>('/api/features', { key: 'features' })

const labels: Record<string, string> = {
  parse: 'Parse accounts',
  redis: 'Redis',
  cache: 'Cache layer',
  meilisearch: 'Meilisearch',
  litellm: 'LiteLLM',
  helpbites: 'HelpBites',
  plausible: 'Plausible',
  sentry: 'Error tracking',
}
</script>

<template>
  <div class="max-w-2xl mx-auto space-y-8">
    <div class="space-y-3">
      <h1 class="text-3xl font-bold">{{ appName }}</h1>
      <p class="text-muted">
        Your new project, started from StartBites: Nuxt, Parse, Redis and MongoDB in one compose file, ready for Dokploy.
        Run <code>bun startbites status</code> to see what is on and <code>bun startbites add</code> to turn more on.
      </p>
      <div class="flex gap-2">
        <UButton v-if="features?.parse && !user" to="/signup">Create an account</UButton>
        <UButton v-else-if="user" to="/account">Your account</UButton>
      </div>
    </div>

    <UCard>
      <template #header><span class="font-medium">Enabled in this deployment</span></template>
      <div class="flex flex-wrap gap-2">
        <UBadge v-for="(label, key) in labels" :key="key" :color="features?.[key] ? 'success' : 'neutral'" :variant="features?.[key] ? 'solid' : 'subtle'">
          {{ label }}
        </UBadge>
      </div>
    </UCard>
  </div>
</template>
