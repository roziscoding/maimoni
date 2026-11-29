<script setup lang="ts">
import type { FormSubmitEvent } from '@nuxt/ui'
import * as z from 'zod'

const emit = defineEmits<{ created: [] }>()
const open = defineModel<boolean>('open', { required: true })

/** Better Auth's default minimum. */
const MIN_PASSWORD = 8

const ACCESS = [
  { value: 'link', label: 'Link por e-mail', description: 'A pessoa escolhe a senha. O link vale por 1 hora.' },
  { value: 'password', label: 'Senha definida por você', description: 'Para contas de teste, como a do revisor da App Store.' },
] as const

const schema = z.object({
  name: z.string().trim().min(1, 'Informe o nome.'),
  email: z.string().trim().pipe(z.email('Informe um e-mail válido.')),
  access: z.enum(['link', 'password']),
  password: z.string(),
  verified: z.boolean(),
}).refine(state => state.access === 'link' || state.password.length >= MIN_PASSWORD, {
  path: ['password'],
  message: `A senha precisa de pelo menos ${MIN_PASSWORD} caracteres.`,
})

type Schema = z.output<typeof schema>

const initial = (): Schema => ({ name: '', email: '', access: 'link', password: '', verified: true })
const state = reactive<Schema>(initial())
const revealed = ref(false)
const saving = ref(false)
const form = useTemplateRef('form')
const toast = useToast()

watch(open, (value) => {
  if (value) {
    Object.assign(state, initial())
    revealed.value = false
  }
})

/** Closing while the request runs would leave it without feedback. */
const openModel = computed({
  get: () => open.value,
  set: (value) => {
    if (value || !saving.value)
      open.value = value
  },
})

/** What submitting does, said where the person decides. */
const outcome = computed(() => {
  const email = state.email.trim()
  if (state.access === 'link')
    return email ? `O link vai para ${email}.` : 'O link vai para o e-mail informado.'
  return 'Passe a senha para a pessoa por um canal seguro.'
})

async function submit(event: FormSubmitEvent<Schema>) {
  const { name, email, access, password, verified } = event.data
  saving.value = true
  try {
    // A verified email lets Google and Apple sign in link to the user.
    const { error } = await authClient.admin.createUser({ name, email, password: access === 'password' ? password : undefined, data: { emailVerified: verified } })
    if (error) {
      if (error.code === 'USER_ALREADY_EXISTS' || error.code === 'USER_ALREADY_EXISTS_USE_ANOTHER_EMAIL')
        return form.value?.setErrors([{ name: 'email', message: 'Já existe um usuário com esse e-mail.' }])
      return toast.add({ title: 'Não foi possível criar o usuário', description: error.message, color: 'error', icon: 'i-lucide-circle-alert' })
    }
    emit('created')
    open.value = false
    if (access === 'password')
      return toast.add({ title: 'Usuário criado', description: `${email} já pode entrar com a senha definida.`, color: 'success', icon: 'i-lucide-check' })
    const failure = await requestPasswordReset(email)
    if (failure)
      return toast.add({ title: 'Usuário criado, mas o link não foi enviado', description: `${failure} Use "Redefinir senha" para enviar de novo.`, color: 'warning', icon: 'i-lucide-mail-warning' })
    toast.add({ title: 'Usuário criado', description: `Link enviado para ${email}.`, color: 'success', icon: 'i-lucide-check' })
  }
  finally {
    saving.value = false
  }
}
</script>

<template>
  <UModal
    v-model:open="openModel"
    title="Novo usuário"
    description="Crie uma conta para alguém entrar no maimoni."
    :ui="{ content: 'sm:max-w-2xl', footer: 'flex-wrap justify-end gap-x-3 gap-y-3' }"
  >
    <template #body>
      <UForm id="create-user" ref="form" :schema="schema" :state="state" class="space-y-5" @submit="submit">
        <div class="grid gap-4 sm:grid-cols-2">
          <UFormField label="Nome" name="name" required>
            <UInput v-model="state.name" autocomplete="off" autofocus class="w-full" />
          </UFormField>
          <UFormField label="E-mail" name="email" required>
            <UInput v-model="state.email" type="email" autocomplete="off" class="w-full" />
          </UFormField>
        </div>

        <UFormField label="Primeiro acesso" name="access">
          <URadioGroup
            v-model="state.access"
            :items="[...ACCESS]"
            variant="card"
            orientation="horizontal"
            :ui="{ fieldset: 'grid gap-2 sm:grid-cols-2', item: 'items-start p-3 has-data-[state=checked]:border-inverted has-data-[state=checked]:bg-elevated/60', label: 'font-medium', description: 'mt-0.5' }"
          />
        </UFormField>

        <UFormField v-if="state.access === 'password'" label="Senha" name="password" :hint="`Mínimo de ${MIN_PASSWORD} caracteres`" required>
          <UInput v-model="state.password" :type="revealed ? 'text' : 'password'" autocomplete="new-password" class="w-full" :ui="{ trailing: 'pe-1' }">
            <template #trailing>
              <UButton
                :icon="revealed ? 'i-lucide-eye-off' : 'i-lucide-eye'"
                :aria-label="revealed ? 'Esconder senha' : 'Mostrar senha'"
                :aria-pressed="revealed"
                color="neutral"
                variant="link"
                size="sm"
                @click="revealed = !revealed"
              />
            </template>
          </UInput>
        </UFormField>

        <USwitch
          v-model="state.verified"
          name="verified"
          label="E-mail verificado"
          description="Deixa a pessoa entrar com Google ou Apple usando esse e-mail."
          :ui="{ root: 'border-t border-default pt-5' }"
        />
      </UForm>
    </template>

    <template #footer="{ close }">
      <p class="min-w-0 flex-1 basis-48 text-sm text-muted" aria-live="polite">
        {{ outcome }}
      </p>
      <div class="flex gap-2">
        <UButton label="Cancelar" color="neutral" variant="outline" :disabled="saving" @click="close" />
        <UButton
          type="submit"
          form="create-user"
          :label="state.access === 'link' ? 'Criar e enviar link' : 'Criar usuário'"
          :icon="state.access === 'link' ? 'i-lucide-send' : 'i-lucide-user-plus'"
          :loading="saving"
        />
      </div>
    </template>
  </UModal>
</template>
