<script setup lang="ts">
import type { AuthFormField, FormSubmitEvent } from '@nuxt/ui'
import { z } from 'zod'

definePageMeta({ layout: false })

const route = useRoute()
const toast = useToast()
const { resetPassword } = useAuth()

/** The emailed link lands here with `?token=`, or with `?error=` when the token is invalid or expired. */
const token = computed(() => typeof route.query.token === 'string' && !route.query.error ? route.query.token : null)

/**
 * `?welcome=1` comes from the welcome email of a user an admin created without a password: the
 * same reset, for their first password. It only changes the wording.
 */
const welcome = computed(() => route.query.welcome === '1')

const copy = computed(() => welcome.value
  ? {
      title: 'Boas-vindas ao maimoni',
      description: 'Escolha a senha que você vai usar para entrar.',
      label: 'Senha',
      submit: 'Criar senha',
      done: { title: 'Senha criada', description: 'Entre com o seu e-mail e a senha que você escolheu.' },
      expired: 'O link do e-mail de boas-vindas vale por 1 hora. Peça um novo com o seu e-mail para escolher a senha.',
    }
  : {
      title: 'Nova senha',
      description: 'Escolha a senha que você vai usar para entrar.',
      label: 'Nova senha',
      submit: 'Salvar senha',
      done: { title: 'Senha alterada', description: 'Entre com a nova senha.' },
      expired: 'Peça um novo link para redefinir a senha.',
    })

useHead({ title: () => `${copy.value.title} · maimoni` })

const fields = computed<AuthFormField[]>(() => [
  { name: 'password', type: 'password', label: copy.value.label, autocomplete: 'new-password', autofocus: true, required: true },
])

// Better Auth's default limits.
const schema = z.object({
  password: z.string().min(8, 'Use pelo menos 8 caracteres').max(128, 'Use no máximo 128 caracteres'),
})
type NewPassword = z.output<typeof schema>

const loading = ref(false)
const failure = ref<string | null>(null)

async function submit(event: FormSubmitEvent<NewPassword>) {
  if (!token.value)
    return
  loading.value = true
  failure.value = null
  try {
    failure.value = await resetPassword(token.value, event.data.password)
    if (!failure.value) {
      toast.add({ ...copy.value.done, color: 'success', icon: 'i-lucide-check' })
      await navigateTo('/login')
    }
  }
  catch (error) {
    failure.value = errorMessage(error)
  }
  finally {
    loading.value = false
  }
}
</script>

<template>
  <main class="flex min-h-dvh items-center justify-center p-4">
    <UPageCard class="w-full max-w-sm">
      <UAuthForm
        v-if="token"
        :schema="schema"
        :fields="fields"
        :title="copy.title"
        :description="copy.description"
        :submit="{ label: copy.submit }"
        :loading="loading"
        @submit="submit"
      >
        <template v-if="failure" #validation>
          <UAlert color="error" variant="subtle" icon="i-lucide-circle-alert" :title="failure" />
        </template>
      </UAuthForm>

      <div v-else class="space-y-4 text-center">
        <UIcon name="i-lucide-link-2-off" class="size-8 text-error" />
        <h1 class="text-xl font-semibold text-highlighted">
          Link inválido ou expirado
        </h1>
        <p class="text-sm text-muted">
          {{ copy.expired }}
        </p>
        <UButton to="/forgot-password" label="Pedir novo link" block />
      </div>
    </UPageCard>
  </main>
</template>
