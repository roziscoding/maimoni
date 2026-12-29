import type { SyncSnapshot } from '@maimoni/shared'
import { expect, test } from 'bun:test'
import fixture from '../../../packages/shared/src/export.fixture.json'
import { setup, signIn } from './setup'

test('an empty account imports the whole budget, links its items and skips setup', async () => {
  const { request, as } = await setup(6, {}, { currencies: false })
  expect((await as(null)('POST', '/data/import', fixture)).status).toBe(401)
  const { status, body } = await request<SyncSnapshot>('POST', '/data/import', fixture)
  expect(status).toBe(200)
  expect(body.months[0]!.items[0]!.templateItemId).toBe(body.template[0]!.id)
  expect(body.months[0]!.spends[1]!.monthId).toBe(body.months[0]!.id)
  expect(body.months[0]!.lockedRates).toEqual(fixture.months[0]!.lockedRates)
  expect((await request('GET', '/auth/get-session')).body.user.onboarded).toBe(true)
  expect((await request('POST', '/data/import', fixture)).status).toBe(409)
  expect((await request('POST', '/data/import?strategy=merge', fixture)).body).toEqual(body)
})

test('a conflict leaves both sides alone until the owner chooses a replacement', async () => {
  const { app, auth, as, request } = await setup()
  const other = as(await signIn(app, auth, 'other@example.com'))
  const copy = (await other('POST', '/data/import', fixture)).body
  await request('POST', '/template/items', { name: 'Antigo', currency: 'EUR' })
  await request('POST', '/months', { year: 2026, month: 10 })
  const before = (await request('GET', '/sync/snapshot')).body
  expect((await request('POST', '/data/import', fixture)).status).toBe(409)
  expect((await request('GET', '/auth/get-session')).body.user.onboarded).toBe(false)
  expect((await request('POST', '/data/import?strategy=account', fixture)).body).toEqual(before)
  expect((await request('POST', '/data/import?strategy=local', { ...fixture, currencies: [] })).status).toBe(400)
  expect((await request('GET', '/sync/snapshot')).body).toEqual(before)
  const { body } = await request<SyncSnapshot>('POST', '/data/import?strategy=local', fixture)
  expect(body.months.map(row => row.month)).toEqual([11])
  expect(body.template.map(row => row.name)).toEqual(fixture.template.map(row => row.name))
  expect((await other('GET', '/sync/snapshot')).body).toEqual(copy)
})

test('merging uses one month per period and preserves distinct spends and the account main currency', async () => {
  const { request } = await setup()
  await request('PATCH', '/settings/currencies/BRL', { main: true })
  await request('POST', '/template/items', { name: 'Luz', currency: 'EUR' })
  await request('POST', '/months', { year: 2026, month: 11 })
  await request('POST', '/months/2026/11/spends', { day: 26, amount: 12.5, currency: 'EUR' })
  const { body } = await request<SyncSnapshot>('POST', '/data/import?strategy=merge', fixture)
  expect(body.currencies.find(row => row.main)?.currency).toBe('BRL')
  expect(body.months).toHaveLength(1)
  expect(body.months[0]!.spends).toHaveLength(3)
  expect(body.months[0]!.items).toHaveLength(4)
  expect(body.months[0]!.items[1]!.templateItemId).toBe(body.template[1]!.id)
  expect(body.months[0]!.lockedRates).toEqual({})
  const exported = (await request('GET', '/data/export')).body
  expect((await request('POST', '/data/import?strategy=merge', exported)).body).toEqual(body)
})
