<script setup lang="ts">
// Every page before the first payslip: what the app does, in three steps, and the two ways in.
const uploading = useState('upload')
// Lite: a demo with example payslips, to look around before adding an AI and PDFs.
const { lite } = useRuntimeConfig().public
const demo = lite ? useDemo() : undefined
const { t, month } = useI18n()
const STEPS = [
  { icon: 'i-lucide-file-up', title: t('Sube tus nóminas'), text: t('Los PDF que te da tu empresa, todos a la vez. O una copia JSON.') },
  { icon: 'i-lucide-scan-text', title: t('La IA las lee'), text: t('Saca cada concepto e importe, sin tu IBAN ni tu DNI, y comprueba que cuadra.') },
  { icon: 'i-lucide-chart-no-axes-combined', title: t('Entiende tu dinero'), text: t('A dónde va tu bruto, cómo cambia cada año y cuánto te devolverá la renta.') }
]
// The bar in the picture: how a typical gross splits (net, IRPF, Seguridad Social, shares).
const SAMPLE = [['var(--chart-1)', 64], ['var(--chart-2)', 20], ['var(--chart-3)', 6.5], ['var(--chart-4)', 6], ['var(--chart-6)', 3.5]] as const
</script>

<template>
  <section class="surface relative mx-auto w-full max-w-4xl overflow-hidden px-6 py-10 sm:px-12 sm:py-14">
    <div aria-hidden="true" class="pointer-events-none absolute -top-24 -right-24 size-72 rounded-full bg-primary/10 blur-3xl" />
    <div class="relative grid items-center gap-10 lg:grid-cols-[1.15fr_1fr]">
      <div>
        <p class="eyebrow text-primary">
          {{ t('Tus nóminas, analizadas') }}
        </p>
        <h2 class="display mt-2 text-[2.1rem] leading-[1.08] text-highlighted sm:text-[2.6rem]">
          {{ t('Entiende a dónde va cada euro de tu sueldo') }}
        </h2>
        <p class="mt-3 max-w-md text-muted">
          {{ t('Sube tus nóminas en PDF y FinBites te enseña tu sueldo, tus impuestos y tu renta, mes a mes y año a año.') }}
        </p>
        <div class="mt-6 flex flex-wrap gap-2">
          <UButton :label="t('Subir nóminas')" icon="i-lucide-upload" size="xl" class="rounded-xl" @click="uploading = true" />
          <UButton v-if="demo" :label="t('Ver una demo')" icon="i-lucide-flask-conical" size="xl" color="neutral" variant="outline" class="rounded-xl" @click="demo.start" />
        </div>
        <p v-if="lite" class="mt-4 flex items-center gap-1.5 text-xs text-muted">
          <UIcon name="i-lucide-shield-check" class="size-4 shrink-0 text-primary" />
          {{ t('Tus nóminas se quedan en este navegador.') }}
        </p>
      </div>

      <!-- A payslip, drawn: the gross and where it goes. -->
      <div aria-hidden="true" class="relative mx-auto w-full max-w-sm rotate-[-2deg] rounded-2xl bg-(--app-canvas) p-5 ring ring-default">
        <div class="flex items-center justify-between">
          <span class="eyebrow">{{ t('Nómina') }} · {{ month(3) }}</span>
          <span class="rounded-full bg-success/12 px-2 py-0.5 text-[0.6875rem] font-medium text-success">{{ t('Cuadra') }}</span>
        </div>
        <p class="display mt-3 text-3xl text-highlighted">
          2.374,71 €
        </p>
        <p class="text-xs text-muted">
          {{ t('líquido de {gross} brutos', { gross: '3.459,83 €' }) }}
        </p>
        <div class="mt-4 flex h-2.5 overflow-hidden rounded-full">
          <span v-for="[c, w] in SAMPLE" :key="c" :style="{ width: `${w}%`, background: c }" />
        </div>
        <div class="mt-4 space-y-2">
          <div v-for="w in [82, 64, 71]" :key="w" class="flex items-center justify-between gap-6">
            <span class="h-2 rounded-full bg-accented" :style="{ width: `${w - 30}%` }" />
            <span class="h-2 w-12 rounded-full bg-accented" />
          </div>
        </div>
      </div>
    </div>

    <ol class="relative mt-12 grid gap-4 border-t border-default pt-8 sm:grid-cols-3">
      <li v-for="(s, i) in STEPS" :key="s.title" class="flex gap-3">
        <span class="grid size-10 shrink-0 place-items-center rounded-xl bg-primary/10 text-primary">
          <UIcon :name="s.icon" class="size-5" />
        </span>
        <div>
          <p class="text-sm font-semibold text-highlighted">
            <span class="text-dimmed tabular-nums">{{ i + 1 }}.</span> {{ s.title }}
          </p>
          <p class="mt-0.5 text-sm text-muted">
            {{ s.text }}
          </p>
        </div>
      </li>
    </ol>
  </section>
</template>
