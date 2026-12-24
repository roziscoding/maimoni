<script setup lang="ts">
import type { DropdownMenuItem, TableColumn } from '@nuxt/ui'

useHead({ title: 'Usuários · maimoni' })

const PAGE_SIZE = 20

const toast = useToast()
const { user: me } = useAuth()

const page = ref(1)
const search = ref('')
watch(search, () => {
  page.value = 1
})

const { data, error, refresh, status } = await useAsyncData('admin-users', async () => {
  const term = search.value.trim()
  const { data, error } = await authClient.admin.listUsers({
    query: {
      limit: PAGE_SIZE,
      offset: (page.value - 1) * PAGE_SIZE,
      sortBy: 'createdAt',
      sortDirection: 'desc',
      ...(term ? { searchValue: term, searchField: 'email', searchOperator: 'contains' } : {}),
    },
  })
  if (error)
    throw new Error(error.message ?? 'Não foi possível carregar os usuários.')
  return data
}, { watch: [page, search] })

// Deleting the last user of the last page leaves that page empty: go back to the one before.
// A failed load also empties `data`; that one keeps the page, so its error stays on screen.
watch(data, (value) => {
  if (!value)
    return
  const last = Math.max(1, Math.ceil(value.total / PAGE_SIZE))
  if (page.value > last)
    page.value = last
})

type AdminUser = NonNullable<typeof data.value>['users'][number]

const columns: TableColumn<AdminUser>[] = [
  { accessorKey: 'name', header: 'Usuário' },
  { id: 'role', header: 'Role' },
  { accessorKey: 'createdAt', header: 'Criado em' },
  { id: 'status', header: 'Situação' },
  { id: 'actions' },
]

const creating = ref(false)

/** The confirmation open, and the user it acts on. */
const dialog = ref<{ kind: 'reset' | 'role' | 'ban' | 'delete', user: AdminUser } | null>(null)
const busy = ref(false)
const reason = ref('')

function open(kind: 'reset' | 'role' | 'ban' | 'delete', user: AdminUser) {
  reason.value = ''
  dialog.value = { kind, user }
}

const dialogOpen = computed({
  get: () => dialog.value !== null,
  // Closing while the request runs would leave it without feedback.
  set: (value) => {
    if (!value && !busy.value)
      dialog.value = null
  },
})

const who = computed(() => dialog.value?.user.name || dialog.value?.user.email || '')

const copy = computed(() => {
  switch (dialog.value?.kind) {
    case 'reset':
      return { title: `Redefinir a senha de ${who.value}?`, description: `Um link para escolher uma nova senha é enviado para ${dialog.value.user.email}. Ele vale por 1 hora, e a senha atual continua funcionando até ser trocada.`, action: 'Enviar link', icon: 'i-lucide-key-round', danger: false }
    case 'role':
      return isAdmin(dialog.value.user)
        ? { title: `Remover ${who.value} dos admins?`, description: 'A pessoa deixa de gerenciar usuários. A conta e os dados dela continuam como estão.', action: 'Remover admin', icon: 'i-lucide-shield-off', danger: false }
        : { title: `Tornar ${who.value} admin?`, description: 'A pessoa passa a poder criar, bloquear e excluir usuários, e a mudar o role deles.', action: 'Tornar admin', icon: 'i-lucide-shield-check', danger: false }
    case 'ban':
      return { title: `Bloquear ${who.value}?`, description: 'Todas as sessões da pessoa são encerradas e ela não consegue mais entrar até ser desbloqueada.', action: 'Bloquear', icon: 'i-lucide-ban', danger: true }
    case 'delete':
      return { title: `Excluir ${who.value}?`, description: 'A conta e todos os dados dela são apagados. Esta ação não pode ser desfeita.', action: 'Excluir usuário', icon: 'i-lucide-trash-2', danger: true }
    default:
      return { title: '', description: '', action: '', icon: '', danger: false }
  }
})

/** Runs an admin call, toasts the outcome and reloads the list. Returns whether it worked. */
async function run(call: () => Promise<{ error: { message?: string } | null }>, success: string, failure: string) {
  busy.value = true
  try {
    const { error } = await call()
    if (error) {
      toast.add({ title: failure, description: error.message, color: 'error', icon: 'i-lucide-circle-alert' })
      return false
    }
    toast.add({ title: success, color: 'success', icon: 'i-lucide-check' })
    await refresh()
    return true
  }
  finally {
    busy.value = false
  }
}

async function submit() {
  const current = dialog.value
  if (!current || busy.value)
    return
  const userId = current.user.id
  const done = await ({
    reset: () => run(async () => {
      const failure = await requestPasswordReset(current.user.email)
      return { error: failure ? { message: failure } : null }
    }, 'Link de redefinição enviado', 'Não foi possível enviar o link'),
    role: () => isAdmin(current.user)
      ? run(() => authClient.admin.setRole({ userId, role: 'user' }), 'Usuário removido dos admins', 'Não foi possível mudar o role do usuário')
      : run(() => authClient.admin.setRole({ userId, role: 'admin' }), 'Usuário agora é admin', 'Não foi possível mudar o role do usuário'),
    ban: () => run(() => authClient.admin.banUser({ userId, banReason: reason.value.trim() || undefined }), 'Usuário bloqueado', 'Não foi possível bloquear o usuário'),
    delete: () => run(() => authClient.admin.removeUser({ userId }), 'Usuário excluído', 'Não foi possível excluir o usuário'),
  })[current.kind]()
  if (done)
    dialog.value = null
}

function unban(user: AdminUser) {
  return run(() => authClient.admin.unbanUser({ userId: user.id }), 'Usuário desbloqueado', 'Não foi possível desbloquear o usuário')
}

/** Actions on a user other than the one signed in, who can't ban, delete or change the role of themselves. */
function actions(user: AdminUser): DropdownMenuItem[][] {
  return [
    [
      { label: 'Redefinir senha', icon: 'i-lucide-key-round', onSelect: () => open('reset', user) },
      isAdmin(user)
        ? { label: 'Remover admin', icon: 'i-lucide-shield-off', onSelect: () => open('role', user) }
        : { label: 'Tornar admin', icon: 'i-lucide-shield-check', onSelect: () => open('role', user) },
      user.banned
        ? { label: 'Desbloquear', icon: 'i-lucide-user-check', onSelect: () => unban(user) }
        : { label: 'Bloquear', icon: 'i-lucide-ban', onSelect: () => open('ban', user) },
    ],
    [{ label: 'Excluir', icon: 'i-lucide-trash-2', color: 'error', onSelect: () => open('delete', user) }],
  ]
}
</script>

<template>
  <UDashboardPanel id="admin-users">
    <template #header>
      <UDashboardNavbar title="Usuários">
        <template #right>
          <UButton label="Novo usuário" icon="i-lucide-user-plus" @click="creating = true" />
        </template>
      </UDashboardNavbar>
    </template>

    <template #body>
      <div class="mx-auto w-full max-w-4xl space-y-4 py-4">
        <UInput v-model="search" icon="i-lucide-search" placeholder="Buscar por e-mail" class="w-full sm:max-w-xs" />

        <div v-if="error" class="flex flex-wrap items-center gap-3">
          <p class="text-sm text-error">
            Não foi possível carregar os usuários: {{ errorMessage(error) }}
          </p>
          <UButton label="Tentar de novo" icon="i-lucide-refresh-cw" color="neutral" variant="outline" size="sm" :loading="status === 'pending'" @click="refresh()" />
        </div>

        <UTable v-else :data="data?.users ?? []" :columns="columns" :loading="status === 'pending'" class="rounded-xl border border-default">
          <template #name-cell="{ row }">
            <p class="font-medium text-highlighted">
              {{ row.original.name }}
            </p>
            <p class="text-muted">
              {{ row.original.email }}
            </p>
          </template>
          <template #role-cell="{ row }">
            <UBadge v-if="isAdmin(row.original)" label="Admin" color="primary" variant="subtle" />
            <UBadge v-else label="Usuário" color="neutral" variant="subtle" />
          </template>
          <template #createdAt-cell="{ row }">
            {{ formatDateTime(new Date(row.original.createdAt).toISOString()) }}
          </template>
          <template #status-cell="{ row }">
            <UBadge v-if="row.original.banned" label="Bloqueado" color="error" variant="subtle" />
            <UBadge v-else label="Ativo" color="success" variant="subtle" />
          </template>
          <template #actions-cell="{ row }">
            <div class="flex justify-end">
              <UDropdownMenu v-if="row.original.id !== me?.id" :items="actions(row.original)" :content="{ align: 'end' }">
                <UButton icon="i-lucide-ellipsis-vertical" color="neutral" variant="ghost" :aria-label="`Ações de ${row.original.email}`" :disabled="busy" />
              </UDropdownMenu>
            </div>
          </template>
          <template #empty>
            <p class="py-6 text-center text-sm text-muted">
              Nenhum usuário encontrado.
            </p>
          </template>
        </UTable>

        <div v-if="data && data.total > PAGE_SIZE" class="flex justify-end">
          <UPagination v-model:page="page" :total="data.total" :items-per-page="PAGE_SIZE" />
        </div>
      </div>

      <CreateUserModal v-model:open="creating" @created="refresh" />

      <UModal v-model:open="dialogOpen" :title="copy.title" :description="copy.description" :ui="{ footer: 'justify-end' }">
        <template v-if="dialog?.kind === 'ban'" #body>
          <form @submit.prevent="submit">
            <UFormField label="Motivo" name="reason" hint="Opcional">
              <UInput v-model="reason" autocomplete="off" class="w-full" />
            </UFormField>
          </form>
        </template>
        <template #footer="{ close }">
          <UButton label="Cancelar" color="neutral" variant="outline" :disabled="busy" @click="close" />
          <UButton
            :label="copy.action"
            :icon="copy.icon"
            :color="copy.danger ? 'error' : 'primary'"
            :loading="busy"
            @click="submit"
          />
        </template>
      </UModal>
    </template>
  </UDashboardPanel>
</template>
