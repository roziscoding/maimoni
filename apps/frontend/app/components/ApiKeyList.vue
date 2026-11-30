<script setup lang="ts">
/** The backend's own prefix for keys, shown apart from the rest of a new key. */
const PREFIX = 'maimoni_'
/** The plugin's default maximum. */
const MAX_NAME = 32

interface ApiKeyEntry {
  id: string
  name: string | null
  start: string | null
  createdAt: Date
  lastRequest: Date | null
}

const toast = useToast()
const { data: keys, error, refresh } = await useAsyncData('api-keys', async () => {
  const { data, error } = await authClient.apiKey.list()
  if (error)
    throw new Error(error.message)
  return [...data.apiKeys as ApiKeyEntry[]].sort((a, b) => new Date(b.createdAt).getTime() - new Date(a.createdAt).getTime())
})

/** `naming` asks for the name; `created` shows the new key, the only time it is readable. */
const step = ref<'naming' | 'created' | null>(null)
const name = ref('')
const created = ref<string | null>(null)
const creating = ref(false)
const copied = ref(false)

const createOpen = computed({
  get: () => step.value !== null,
  // Closing the dialog while the request runs would leave it without feedback.
  set: (open) => {
    if (!open && !creating.value) {
      step.value = null
      created.value = null
    }
  },
})

function startCreate() {
  name.value = ''
  created.value = null
  copied.value = false
  step.value = 'naming'
}

async function create() {
  const trimmed = name.value.trim()
  if (!trimmed)
    return
  creating.value = true
  try {
    const { data, error } = await authClient.apiKey.create({ name: trimmed })
    if (error)
      return toast.add({ title: 'Não foi possível criar a chave', description: error.message, color: 'error', icon: 'i-lucide-circle-alert' })
    created.value = data.key
    step.value = 'created'
    await refresh()
  }
  finally {
    creating.value = false
  }
}

async function copy() {
  if (!created.value)
    return
  try {
    await navigator.clipboard.writeText(created.value)
    copied.value = true
  }
  catch {
    toast.add({ title: 'Não foi possível copiar', description: 'Selecione a chave e copie manualmente.', color: 'error', icon: 'i-lucide-circle-alert' })
  }
}

/** The key waiting for confirmation to be deleted. */
const deleting = ref<ApiKeyEntry | null>(null)
const removing = ref(false)

const deleteOpen = computed({
  get: () => deleting.value !== null,
  set: (open) => {
    if (!open && !removing.value)
      deleting.value = null
  },
})

async function remove() {
  if (!deleting.value)
    return
  removing.value = true
  try {
    const { error } = await authClient.apiKey.delete({ keyId: deleting.value.id })
    if (error)
      return toast.add({ title: 'Não foi possível apagar a chave', description: error.message, color: 'error', icon: 'i-lucide-circle-alert' })
    toast.add({ title: 'Chave apagada', color: 'success', icon: 'i-lucide-check' })
    deleting.value = null
    await refresh()
  }
  finally {
    removing.value = false
  }
}

function usage(key: ApiKeyEntry) {
  const createdAt = `Criada em ${formatDateTime(new Date(key.createdAt).toISOString())}`
  return key.lastRequest ? `${createdAt} · Último uso em ${formatDateTime(new Date(key.lastRequest).toISOString())}` : `${createdAt} · Nunca usada`
}
</script>

<template>
  <SettingsSection title="Chaves de API" description="Uma chave deixa um script ou outra ferramenta usar a API do maimoni como se fosse você, com acesso a todos os seus dados.">
    <ul v-if="keys?.length" class="divide-y divide-default">
      <li v-for="key in keys" :key="key.id" class="flex items-center gap-3 px-4 py-3">
        <div class="min-w-0 flex-1">
          <p class="flex min-w-0 items-baseline gap-2 text-sm">
            <span class="truncate font-medium text-highlighted">{{ key.name }}</span>
            <code v-if="key.start" class="shrink-0 font-mono text-xs text-muted">{{ key.start }}…</code>
          </p>
          <p class="truncate text-sm text-muted">
            {{ usage(key) }}
          </p>
        </div>
        <UButton label="Apagar" color="neutral" variant="subtle" size="sm" :aria-label="`Apagar a chave ${key.name}`" @click="deleting = key" />
      </li>
    </ul>
    <p v-else-if="error" class="px-4 py-3 text-sm text-error">
      Não foi possível carregar as chaves: {{ errorMessage(error) }}
    </p>
    <p v-else-if="keys" class="px-4 py-3 text-sm text-muted">
      Você ainda não criou nenhuma chave.
    </p>

    <template #footer>
      <UButton label="Criar chave" icon="i-lucide-key-round" color="neutral" variant="outline" @click="startCreate" />
    </template>

    <UModal
      v-model:open="createOpen"
      :title="step === 'created' ? 'Chave criada' : 'Nova chave de API'"
      :description="step === 'created' ? 'Copie a chave agora. Depois de fechar esta janela, ela não aparece de novo.' : 'Dê um nome que lembre onde a chave vai ser usada.'"
      :dismissible="step !== 'created'"
      :ui="{ footer: 'justify-end' }"
    >
      <template #body>
        <form v-if="step === 'naming'" id="create-api-key" @submit.prevent="create">
          <UFormField label="Nome" name="name" :hint="`Até ${MAX_NAME} caracteres`" required>
            <UInput v-model="name" :maxlength="MAX_NAME" placeholder="Ex.: Planilha de gastos" autocomplete="off" autofocus class="w-full" />
          </UFormField>
        </form>

        <div v-else-if="created" class="space-y-3">
          <div class="flex items-stretch overflow-hidden rounded-lg border border-default bg-muted">
            <code class="min-w-0 flex-1 select-all break-all px-3 py-2.5 font-mono text-sm leading-relaxed"><span class="text-muted">{{ PREFIX }}</span><span class="text-highlighted">{{ created.slice(PREFIX.length) }}</span></code>
            <UButton
              :icon="copied ? 'i-lucide-check' : 'i-lucide-copy'"
              :label="copied ? 'Copiada' : 'Copiar'"
              :color="copied ? 'success' : 'neutral'"
              variant="ghost"
              class="shrink-0 rounded-none border-s border-default px-3"
              @click="copy"
            />
          </div>
          <p class="text-sm text-muted">
            Envie a chave no cabeçalho <code class="font-mono text-highlighted">x-api-key</code> das requisições para <code class="font-mono text-highlighted">/api</code>.
          </p>
        </div>
      </template>

      <template #footer="{ close }">
        <template v-if="step === 'naming'">
          <UButton label="Cancelar" color="neutral" variant="outline" :disabled="creating" @click="close" />
          <UButton type="submit" form="create-api-key" label="Criar chave" icon="i-lucide-key-round" :disabled="!name.trim()" :loading="creating" />
        </template>
        <UButton v-else label="Pronto" color="neutral" @click="close" />
      </template>
    </UModal>

    <UModal
      v-model:open="deleteOpen"
      :title="`Apagar a chave &quot;${deleting?.name ?? ''}&quot;?`"
      description="Os scripts e ferramentas que usam essa chave vão parar de funcionar. Esta ação não pode ser desfeita."
      :ui="{ footer: 'justify-end' }"
    >
      <template #footer>
        <UButton label="Cancelar" color="neutral" variant="outline" :disabled="removing" @click="deleteOpen = false" />
        <UButton label="Apagar chave" color="error" icon="i-lucide-trash-2" :loading="removing" @click="remove" />
      </template>
    </UModal>
  </SettingsSection>
</template>
