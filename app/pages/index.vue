<script setup lang="ts">
// Inicio. Lite has payslips only, so its home is the payslip dashboard; with accounts, how your money is today.
const { lite } = useRuntimeConfig().public
</script>

<template>
  <PayPanel v-if="lite" home />
  <HomePanel v-else />
</template>
