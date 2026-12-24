<script setup lang="ts">
definePageMeta({ layout: false })
useHead({ title: 'Baixar o maimoni' })

const testFlight = 'https://testflight.apple.com/join/zPJH9skE'
const loading = ref(false)
const failed = ref(false)

async function downloadAndroid() {
  loading.value = true
  failed.value = false
  try {
    // This channel includes stable releases as well as public betas.
    const { url } = await $fetch<{ url: string }>('/api/app/android/latest?channel=beta')
    window.location.replace(url)
  }
  catch {
    failed.value = true
  }
  finally {
    loading.value = false
  }
}

onMounted(() => {
  if (/Android/i.test(navigator.userAgent))
    downloadAndroid()
  else if (/iPhone|iPad|iPod/i.test(navigator.userAgent) || (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1))
    window.location.replace(testFlight)
})
</script>

<template>
  <main class="mx-auto flex min-h-dvh max-w-sm flex-col items-center justify-center gap-5 p-6 text-center">
    <h1 class="text-3xl font-bold tracking-tight">
      Baixar o maimoni
    </h1>
    <p class="text-muted">
      Escaneie com o celular ou escolha seu aparelho. É grátis e dá pra usar sem conta.
    </p>
    <img src="/download.svg" width="185" height="185" alt="QR code para maimoni.roz.ninja/download">
    <UButton block size="xl" color="neutral" icon="i-lucide-download" :loading="loading" @click="downloadAndroid">
      Android · Baixar APK
    </UButton>
    <p v-if="failed" role="alert" class="text-error">
      Não foi possível baixar o APK. Tente novamente.
    </p>
    <UButton block size="xl" color="neutral" variant="outline" :to="testFlight" external>
      iPhone · Abrir TestFlight
    </UButton>
    <NuxtLink to="/" class="text-sm underline">
      Voltar ao início
    </NuxtLink>
  </main>
</template>
