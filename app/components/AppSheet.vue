<script setup lang="ts">
// A dialog that feels at home on each device: a bottom sheet on phones (swipe it down, the page behind scales back),
// a centred modal (or a side panel, `side`) on larger screens. Same slots either way: #body, #footer.
const props = withDefaults(defineProps<{
  title?: string
  description?: string
  /** False: only the dialog's own buttons close it (no swipe, no tap outside, no Escape). */
  dismissible?: boolean
  /** The modal's width on larger screens, e.g. 'sm:max-w-2xl'. */
  width?: string
  /** Larger screens: a panel from the right instead of a centred modal (details next to a list). */
  side?: boolean
  /** Extra classes for the footer, e.g. 'justify-between'. */
  footer?: string
  /** Opened from inside another sheet: on phones, a drawer on top of that one's (the page behind isn't scaled twice). */
  nested?: boolean
}>(), { dismissible: true, width: 'sm:max-w-lg', footer: '', side: false, nested: false })
const open = defineModel<boolean>('open', { default: false })
const mobile = useIsMobile()
</script>

<template>
  <UDrawer
    v-if="mobile"
    v-model:open="open"
    :title="title"
    :description="description"
    :dismissible="dismissible"
    :nested="nested"
    :should-scale-background="!nested"
    :set-background-color-on-scale="!nested"
    :ui="{ content: 'rounded-t-[1.75rem] ring-0 shadow-(--app-raised-shadow) max-h-[92dvh]' }"
  >
    <template #content>
      <div class="flex min-h-0 flex-1 flex-col">
        <header v-if="title || description" class="px-5 pt-3 pb-3">
          <h2 v-if="title" class="display text-xl leading-tight text-highlighted">
            {{ title }}
          </h2>
          <p v-if="description" class="mt-1 text-sm text-muted">
            {{ description }}
          </p>
        </header>
        <div class="min-h-0 flex-1 overflow-y-auto overscroll-contain px-5 pb-5" :class="{ 'pt-3': !title && !description }">
          <slot name="body" />
        </div>
        <footer
          v-if="$slots.footer"
          class="flex shrink-0 flex-wrap items-center gap-2 border-t border-default px-5 pt-3 pb-[max(0.75rem,var(--safe-bottom))] *:max-sm:flex-1"
          :class="props.footer"
        >
          <slot name="footer" />
        </footer>
      </div>
    </template>
  </UDrawer>

  <USlideover
    v-else-if="side"
    v-model:open="open"
    :title="title"
    :description="description"
    :dismissible="dismissible"
    :ui="{ content: width, footer: props.footer, title: 'display text-xl leading-tight' }"
  >
    <template v-if="$slots.body" #body>
      <slot name="body" />
    </template>
    <template v-if="$slots.footer" #footer>
      <slot name="footer" />
    </template>
  </USlideover>

  <UModal
    v-else
    v-model:open="open"
    :title="title"
    :description="description"
    :dismissible="dismissible"
    :ui="{ content: width, footer: props.footer, title: 'display text-xl leading-tight' }"
  >
    <template v-if="$slots.body" #body>
      <slot name="body" />
    </template>
    <template v-if="$slots.footer" #footer>
      <slot name="footer" />
    </template>
  </UModal>
</template>
