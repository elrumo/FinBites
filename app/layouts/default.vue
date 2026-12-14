<script setup lang="ts">
const { public: { appName } } = useRuntimeConfig()
const { user, logout } = useAuth()
const { data: features } = useFetch<Record<string, any>>('/api/features', { key: 'features' })
</script>

<template>
  <div class="min-h-screen flex flex-col">
    <header class="border-b border-default">
      <UContainer class="flex items-center gap-4 h-14">
        <NuxtLink to="/" class="font-semibold">{{ appName }}</NuxtLink>
        <nav class="flex items-center gap-1 text-sm">
          <UButton to="/chat" variant="ghost" color="neutral" size="sm" v-if="features?.litellm">Chat</UButton>
        </nav>
        <div v-if="features?.parse" class="ml-auto flex items-center gap-2">
          <template v-if="user">
            <UButton to="/account" variant="ghost" color="neutral" size="sm">{{ user.name || user.email }}</UButton>
            <UButton variant="outline" color="neutral" size="sm" @click="logout()">Sign out</UButton>
          </template>
          <template v-else>
            <UButton to="/login" variant="ghost" color="neutral" size="sm">Sign in</UButton>
            <UButton to="/signup" size="sm" v-if="features?.signup">Create account</UButton>
          </template>
        </div>
      </UContainer>
    </header>
    <main class="flex-1 py-10">
      <UContainer><slot /></UContainer>
    </main>
  </div>
</template>
