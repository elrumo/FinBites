<script setup lang="ts">
import { payeeInitials } from '../../shared/utils/profiles'
import type { ShownProfile } from '../composables/useProfiles'

// A payee's picture: a contact's photo, a business's logo (logo.dev), a person's initials, else `icon`.
const props = withDefaults(defineProps<{ profile?: ShownProfile, icon: string, large?: boolean }>(), { profile: undefined, large: false })
const broken = ref(false)
watch(() => props.profile?.logo, () => { broken.value = false })
const img = computed(() => props.profile?.photo || (!broken.value && props.profile?.logo) || '')
</script>

<template>
  <span
    class="grid shrink-0 place-items-center overflow-hidden text-toned"
    :class="[large ? 'size-14' : 'size-9', profile?.photo || profile?.kind === 'person' ? 'rounded-full' : large ? 'rounded-2xl' : 'rounded-xl', img && !profile?.photo ? 'bg-white ring ring-default' : 'bg-elevated']"
    aria-hidden="true"
  >
    <img v-if="img" :src="img" alt="" loading="lazy" class="size-full" :class="profile?.photo ? 'object-cover' : 'object-contain p-1'" @error="broken = true">
    <span v-else-if="profile?.kind === 'person'" class="font-semibold text-primary" :class="large ? 'text-lg' : 'text-xs'">{{ payeeInitials(profile.name) }}</span>
    <UIcon v-else :name="icon" :class="large ? 'size-6' : 'size-4'" />
  </span>
</template>
