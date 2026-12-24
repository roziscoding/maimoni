<script setup lang="ts">
definePageMeta({ layout: false })
useHead({
  title: 'maimoni · No azul, um dia por vez',
  meta: [{ name: 'description', content: 'Descubra quanto pode gastar hoje depois das contas do mês. Grátis, sem precisar de conta no celular.' }],
})

const phrases = ['um dia', 'um cafezinho', 'uma pizza', 'um almoço', 'um gasto', 'uma decisão']
const current = ref(0)
const phrase = computed(() => phrases[current.value]!.split(' '))
let timer: number | undefined

onMounted(() => {
  if (!window.matchMedia('(prefers-reduced-motion: reduce)').matches) {
    timer = window.setInterval(() => {
      current.value = (current.value + 1) % phrases.length
    }, 2600)
  }
})
onUnmounted(() => window.clearInterval(timer))

const features = [
  { icon: 'i-lucide-calendar-days', title: 'Modelo mensal', description: 'Salve a renda e as contas que se repetem. No mês seguinte, revise só o que mudou.' },
  { icon: 'i-lucide-list-checks', title: 'Contas a pagar', description: 'Marque o que já pagou e confira o que ainda falta acertar.' },
  { icon: 'i-lucide-receipt-text', title: 'Gastos do dia', description: 'Lance o valor. Se quiser, descreva o gasto. Dá pra editar ou excluir um lançamento.' },
  { icon: 'i-lucide-gauge', title: 'Disponível hoje', description: 'Veja quanto ainda pode gastar e quanto do valor de hoje já foi usado.' },
  { icon: 'i-lucide-refresh-cw', title: 'Fechamento do dia', description: 'Antes de fechar, confira como a sobra ou o excesso muda o valor dos próximos dias.' },
  { icon: 'i-lucide-arrow-right-left', title: 'Várias moedas', description: 'Registre gastos em outras moedas e veja o equivalente na moeda principal do mês.' },
]

const meals = [{ name: 'Pizza', price: 30 }, { name: 'Lanche', price: 18 }]
const meal = ref(meals[0]!)
const difference = computed(() => 30 - 6 - meal.value.price)
const tomorrow = computed(() => 30 + difference.value / 6)
</script>

<template>
  <div class="landing">
    <header class="wrap flex items-center justify-between border-b border-default py-4">
      <div class="flex items-center gap-2 text-xl font-bold tracking-tight">
        <span class="size-8 bg-current [mask:url(/favicon.svg)_center/contain_no-repeat]" />
        maimoni
      </div>
      <div class="flex items-center gap-3">
        <UColorModeButton />
        <NuxtLink to="/app" class="text-sm font-semibold hover:underline">
          Entrar na web ↗
        </NuxtLink>
      </div>
    </header>

    <main>
      <section class="wrap grid items-center gap-6 py-10 sm:grid-cols-[1.19fr_1fr] lg:py-20">
        <div>
          <h1 class="font-bold" aria-label="No azul, um dia por vez.">
            No azul,<br>
            <Transition name="rotate">
              <span :key="current" class="inline-block whitespace-nowrap" aria-hidden="true">
                {{ phrase[0] }}
                <span class="underline decoration-maimoni decoration-[0.065em] underline-offset-[0.05em]">{{ phrase[1] }}</span>
              </span>
            </Transition>
            <br>por vez.
          </h1>
          <p class="mt-6 max-w-[32ch] text-toned">
            <strong class="text-highlighted">Quanto posso gastar hoje?</strong>
            Você informa quanto ganha e lista as contas do mês. O maimoni divide o que sobra pelos dias que faltam e atualiza o valor de hoje a cada gasto.
          </p>
          <p class="my-4 font-semibold">
            É grátis. No celular, nem precisa de conta.
          </p>
          <UButton to="/download" color="neutral" size="xl" trailing-icon="i-lucide-arrow-down">
            Baixar o app
          </UButton>
        </div>

        <div class="relative mx-auto w-full max-w-md pb-16">
          <div class="rounded-2xl border border-default bg-default p-[7%] shadow-sm">
            <div class="flex items-center justify-between font-semibold">
              Gastos diários <UIcon name="i-lucide-ellipsis" />
            </div>
            <div class="money mt-8 text-[clamp(2.25rem,5.5vw,4.5rem)] font-semibold tracking-tight">
              R$ 24,00
            </div>
            <div class="mt-1 text-sm text-muted">
              Sobrando de R$ 30,00 para hoje.
            </div>
            <div class="my-6 h-2.5 overflow-hidden rounded-full bg-accented">
              <div class="h-full w-1/5 bg-inverted" />
            </div>
            <div class="flex items-center justify-between border-b border-default py-3 font-semibold">
              Gastos do dia
              <span class="grid size-6 place-items-center rounded-md bg-inverted text-inverted">+</span>
            </div>
            <div class="flex justify-between pt-4 pr-[24%] pb-[13%] text-sm">
              Café <span class="money">R$ 6,00</span>
            </div>
          </div>
          <img src="/coffee.svg" alt="" class="absolute right-[-4%] bottom-0 w-[36%] rotate-6 drop-shadow-[1px_2px_0_white]">
        </div>
      </section>

      <section class="border-y border-default bg-muted py-12 lg:py-20">
        <div class="wrap">
          <h2>Será que dá pra pedir uma pizza hoje?</h2>
          <p class="mt-4 max-w-[63ch] text-toned">
            Imagine que, depois de separar o dinheiro das contas, você tem <strong>R$ 210 pra última semana do mês.</strong> O maimoni faz a conta pra você.
          </p>
          <div class="equation my-8 flex items-center justify-around border-y border-default py-6 text-center">
            <div>R$ 210<small>Disponíveis</small></div>
            ÷
            <div>7 dias<small>Incluindo hoje</small></div>
            =
            <div>R$ 30<small>Por dia</small></div>
          </div>
          <div class="grid items-center gap-8 sm:grid-cols-2 lg:gap-16">
            <div>
              <h3 class="text-2xl font-bold tracking-tight lg:text-4xl">
                Depois do café, restam R$ 24.
              </h3>
              <p class="mt-4 text-toned">
                Você lançou R$ 6 do café de manhã. Agora, no jantar, tá em dúvida entre uma pizza de R$ 30 e um lanche de R$ 18.
              </p>
              <p class="my-4 text-toned">
                Compare as duas opções e veja quanto vai poder gastar amanhã.
              </p>
              <div class="flex flex-wrap gap-2">
                <UButton
                  v-for="option in meals"
                  :key="option.name"
                  color="neutral"
                  :variant="meal.name === option.name ? 'solid' : 'outline'"
                  :aria-pressed="meal.name === option.name"
                  @click="meal = option"
                >
                  {{ option.name }} de R$ {{ option.price }}
                </UButton>
              </div>
            </div>
            <div class="space-y-3 rounded-2xl border border-default bg-default p-5 shadow-sm lg:p-9" aria-live="polite">
              <div class="flex justify-between">
                Valor de hoje <b class="money">R$ 30</b>
              </div>
              <div class="flex justify-between">
                Café <b class="money">− R$ 6</b>
              </div>
              <div class="flex justify-between">
                {{ meal.name }} <b class="money">− R$ {{ meal.price }}</b>
              </div>
              <div class="border-t border-dashed border-default pt-3 font-semibold">
                {{ difference < 0 ? 'R$ 6 acima do valor de hoje' : 'Sobraram R$ 6 hoje' }}
              </div>
              <div class="pt-3">
                <small>A partir de amanhã</small>
                <output class="money text-2xl font-bold lg:text-4xl">R$ {{ tomorrow }} por dia</output>
              </div>
              <div class="text-sm text-toned">
                Ao fechar o dia, o maimoni {{ difference < 0 ? 'desconta R$ 1 de' : 'acrescenta R$ 1 a' }} cada um dos 6 dias que faltam.
              </div>
            </div>
          </div>
        </div>
      </section>

      <section class="wrap py-12 lg:py-20">
        <h2>O maimoni no dia a dia</h2>
        <div class="mt-9 grid gap-8 sm:grid-cols-3">
          <div v-for="feature in features" :key="feature.title">
            <UIcon :name="feature.icon" class="mb-3 size-6" />
            <h3 class="text-xl font-semibold tracking-tight">
              {{ feature.title }}
            </h3>
            <div class="mt-2 text-toned">
              {{ feature.description }}
            </div>
          </div>
        </div>
      </section>

      <section class="border-t border-default bg-muted py-12 lg:py-20">
        <div class="wrap grid items-center gap-8 sm:grid-cols-[1.25fr_1fr]">
          <div>
            <h2>Leve o maimoni no bolso.</h2>
            <p class="mt-4 text-toned">
              Baixe grátis e escolha <strong>“Usar sem conta”</strong> pra começar. Seus dados ficam no celular.
            </p>
            <p class="mt-4 text-toned">
              Prefere usar na web? Aí você precisa de uma conta.
            </p>
          </div>
          <div class="grid justify-items-start gap-4 sm:justify-items-center">
            <UButton to="/download" color="neutral" size="xl" trailing-icon="i-lucide-arrow-down">
              Baixar o app
            </UButton>
            <span class="text-sm text-toned">Android via APK · iPhone via TestFlight</span>
            <NuxtLink to="/app" class="text-sm font-semibold underline underline-offset-4">
              Entrar na web ↗
            </NuxtLink>
          </div>
        </div>
      </section>
    </main>
  </div>
</template>

<style scoped>
.wrap {
  width: min(89%, 70rem);
  margin-inline: auto;
}

h1 {
  font-size: min(7.45vw, 5.875rem);
  line-height: 1.02;
  letter-spacing: -0.055em;
}

h2 {
  font-size: clamp(2rem, 4.5vw, 3.75rem);
  line-height: 1.05;
  letter-spacing: -0.055em;
  font-weight: 700;
  text-wrap: balance;
}

p {
  font-size: clamp(1rem, 1.65vw, 1.3125rem);
  text-wrap: pretty;
}

.equation {
  font-family: var(--font-mono);
  font-size: min(3.7vw, 2.8rem);
  font-weight: 600;
  letter-spacing: -0.055em;
}

small {
  display: block;
  font: 500 clamp(0.625rem, 1.35vw, 0.875rem) var(--font-mono);
  text-transform: uppercase;
  letter-spacing: normal;
}

.rotate-enter-active {
  transition: opacity 320ms, transform 320ms;
}

.rotate-enter-from {
  transform: translateY(0.16em);
  opacity: 0;
}

@media (width < 40rem) {
  h1 {
    font-size: min(12vw, 4.125rem);
  }

  .equation {
    font-size: 5.7vw;
  }
}
</style>
