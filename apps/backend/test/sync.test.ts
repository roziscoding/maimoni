import type { DailySpend, Month, MonthDetail, MonthItem, SyncSnapshot, TemplateItem, VersionConflict } from '@maimoni/shared'
import { beforeEach, describe, expect, test } from 'bun:test'
import { setup, signIn } from './setup'

let context: Awaited<ReturnType<typeof setup>>
let request: Awaited<ReturnType<typeof setup>>['request']

const month = '/months/2026/10'

beforeEach(async () => {
  context = await setup()
  request = context.request
  await request('POST', '/template/items', { name: 'Aluguel', currency: 'EUR', amount: 1000 })
  await request('POST', '/months', { year: 2026, month: 10 })
})

/** One record of each kind, with where it is created and changed, and two edits that differ. */
const kinds = [
  { name: 'template item', collection: '/template/items', body: { name: 'Luz', currency: 'EUR' }, first: { name: 'Água' }, second: { name: 'Gás' } },
  { name: 'month item', collection: `${month}/items`, body: { name: 'Luz', currency: 'EUR' }, first: { paid: true }, second: { name: 'Gás' } },
  { name: 'daily spend', collection: `${month}/spends`, body: { day: 3, amount: 12.5 }, first: { note: 'Mercado' }, second: { amount: 20 } },
] as const

describe.each(kinds)('$name', ({ collection, body, first, second }) => {
  type Row = TemplateItem | MonthItem | DailySpend
  const id = '11111111-1111-4111-8111-111111111111'

  test('starts at version 1 and goes up on every update, with or without an expected version', async () => {
    const { body: created } = await request<Row>('POST', collection, body)
    expect(created.version).toBe(1)
    expect((await request<Row>('PATCH', `${collection}/${created.id}`, first)).body.version).toBe(2)
    expect((await request<Row>('PATCH', `${collection}/${created.id}`, { ...second, version: 2 })).body).toMatchObject({ ...second, version: 3 })
  })

  test('refuses an edit or a deletion made on an older version, answering the current record', async () => {
    const { body: created } = await request<Row>('POST', collection, body)
    const { body: current } = await request<Row>('PATCH', `${collection}/${created.id}`, first)

    const edit = await request<VersionConflict<Row>>('PATCH', `${collection}/${created.id}`, { ...second, version: 1 })
    expect(edit.status).toBe(409)
    expect(edit.body.current).toEqual(current)
    const deletion = await request<VersionConflict<Row>>('DELETE', `${collection}/${created.id}?version=1`)
    expect(deletion.status).toBe(409)
    expect(deletion.body.current).toEqual(current)

    expect((await request('DELETE', `${collection}/${created.id}?version=2`)).status).toBe(204)
    expect((await request('PATCH', `${collection}/${created.id}`, { ...second, version: 2 })).status).toBe(404)
  })

  test('creating with the same id again answers the first record instead of adding another', async () => {
    const created = await request<Row>('POST', collection, { ...body, id })
    expect(created.status).toBe(201)
    expect(created.body.id).toBe(id)

    const repeated = await request<Row>('POST', collection, { ...body, id })

    expect(repeated.status).toBe(200)
    expect(repeated.body).toEqual(created.body)
  })

  test('an id that belongs to someone else is refused without showing their record', async () => {
    await request('POST', collection, { ...body, id })
    const other = context.as(await signIn(context.app, context.auth, 'other@example.com'))
    await other('POST', '/settings/currencies', { currency: 'EUR' })
    await other('POST', '/months', { year: 2026, month: 10 })

    const { status, body: answer } = await other('POST', collection, { ...body, id })

    expect(status).toBe(409)
    expect(answer.current).toBeUndefined()
  })
})

test('an amount the database can\'t hold is refused instead of failing', async () => {
  expect((await request('POST', `${month}/spends`, { day: 3, amount: 999_999_999_999.99 })).status).toBe(201)
  expect((await request('POST', `${month}/spends`, { day: 3, amount: 1_000_000_000_000 })).status).toBe(400)
})

test('a month refuses an edit made on an older version, answering the month', async () => {
  const { body: closed } = await request<MonthDetail>('PATCH', month, { activeDay: 4, version: 1 })
  expect(closed.month.version).toBe(2)

  const { status, body } = await request<VersionConflict<Month>>('PATCH', month, { note: 'Férias', version: 1 })

  expect(status).toBe(409)
  expect(body.current).toEqual(closed.month)
})

test('an edit made on a month since deleted does not land on the one created again in its place', async () => {
  const { body: { month: { id } } } = await request<MonthDetail>('GET', month)
  await request('DELETE', month)
  await request('POST', '/months', { year: 2026, month: 10, mainCurrency: 'BRL' })

  expect((await request('PATCH', month, { lockedRates: { USD: 1.1 }, id, version: 1 })).status).toBe(404)

  const { body } = await request<MonthDetail>('GET', month)
  expect(body.month.lockedRates).toEqual({})
  expect((await request('PATCH', month, { activeDay: 4, id: body.month.id, version: 1 })).status).toBe(200)
})

test('the snapshot has everything the user keeps, with versions, and nothing of anyone else', async () => {
  await request('POST', `${month}/spends`, { day: 3, amount: 12.5 })
  await request('PATCH', month, { activeDay: 4 })
  const other = context.as(await signIn(context.app, context.auth, 'other@example.com'))

  const { status, body } = await request<SyncSnapshot>('GET', '/sync/snapshot')

  expect(status).toBe(200)
  expect(body.currencies).toContainEqual({ currency: 'EUR', enabled: true, main: true })
  expect(body.template).toMatchObject([{ name: 'Aluguel', version: 1 }])
  expect(body.months).toMatchObject([{ year: 2026, month: 10, activeDay: 4, version: 2, items: [{ name: 'Aluguel', version: 1 }], spends: [{ amount: 12.5, version: 1 }] }])
  const theirs = await other<SyncSnapshot>('GET', '/sync/snapshot')
  expect(theirs.body).toMatchObject({ template: [], months: [], currencies: [] })
  expect(theirs.body.userId).not.toBe(body.userId)
})
