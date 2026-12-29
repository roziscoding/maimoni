import type { DataExport, SyncSnapshot } from '@maimoni/shared'
import type { AuthEnv } from '../auth'
import type { Database } from '../db'
import { hash } from 'node:crypto'
import { dataExportSchema, daysInMonth, monthKeySchema, replaceUserCurrenciesSchema } from '@maimoni/shared'
import { asc, desc, eq } from 'drizzle-orm'
import { Hono } from 'hono'
import { z } from 'zod'
import { dailySpends, monthItems, months, templateItems, user, userCurrencies } from '../db/schema'
import { validate } from '../lib/validate'
import { listItems, toMonth, toMonthItem } from './months'
import { listSpends, toDailySpend } from './spends'
import { listTemplateItems } from './template'

function withoutVersion<T extends { version: number }>({ version: _version, ...record }: T) {
  return record
}

const localData = dataExportSchema.refine(({ currencies, template, months }) => {
  const main = currencies.filter(row => row.main)
  if (main.length !== 1 || !replaceUserCurrenciesSchema.safeParse({ currencies, main: main[0]?.currency }).success)
    return false
  const codes = new Set(currencies.map(row => row.currency))
  const ids = new Set(template.map(item => item.id))
  if (ids.size !== template.length || template.some(item => !codes.has(item.currency)))
    return false
  const periods = new Set(months.map(row => `${row.year}/${row.month}`))
  return periods.size === months.length && months.every((month) => {
    if (!monthKeySchema.safeParse(month).success || !Number.isFinite(Date.parse(month.createdAt)))
      return false
    const days = daysInMonth(month.year, month.month)
    return codes.has(month.mainCurrency) && (month.activeDay === null || (month.activeDay >= 1 && month.activeDay <= days + 1))
      && month.items.every(item => item.monthId === month.id && codes.has(item.currency) && (!item.templateItemId || ids.has(item.templateItemId)))
      && month.spends.every(spend => spend.monthId === month.id && codes.has(spend.currency)
        && spend.day >= 1 && spend.day <= days && Number.isFinite(Date.parse(spend.createdAt)))
  })
})

async function snapshot(tx: Database, userId: string): Promise<SyncSnapshot> {
  const currencies = await tx.select().from(userCurrencies).where(eq(userCurrencies.userId, userId))
  const template = await listTemplateItems(tx, userId)
  const monthRows = await tx.select().from(months).where(eq(months.userId, userId)).orderBy(desc(months.year), desc(months.month))
  const items = await tx.select().from(monthItems).where(eq(monthItems.userId, userId)).orderBy(asc(monthItems.position), asc(monthItems.createdAt))
  const spends = await tx.select().from(dailySpends).where(eq(dailySpends.userId, userId)).orderBy(asc(dailySpends.day), asc(dailySpends.createdAt))
  const itemsByMonth = Map.groupBy(items.map(toMonthItem), item => item.monthId)
  const spendsByMonth = Map.groupBy(spends.map(toDailySpend), spend => spend.monthId)
  return {
    userId,
    currencies: currencies.map(row => ({ currency: row.currency, enabled: row.enabled, main: row.isMainCurrency })),
    template,
    months: monthRows.map(row => ({ ...toMonth(row), items: itemsByMonth.get(row.id) ?? [], spends: spendsByMonth.get(row.id) ?? [] })),
  }
}

// Local copies may have come from another account. Scope new IDs to the destination,
// keeping them stable across retries and preserving IDs already owned by this user.
function importedId(userId: string, id: string, existing: Set<string>) {
  if (existing.has(id))
    return id
  const hex = hash('sha256', `${userId}:${id}`)
  return `${hex.slice(0, 8)}-${hex.slice(8, 12)}-8${hex.slice(13, 16)}-a${hex.slice(17, 20)}-${hex.slice(20, 32)}`
}

async function merge(tx: Database, account: SyncSnapshot, input: DataExport) {
  const { userId } = account
  const currencies = input.currencies.filter(row => !account.currencies.some(other => other.currency === row.currency))
  if (currencies.length) {
    await tx.insert(userCurrencies).values(currencies.map(({ currency, main, enabled }) => ({
      userId, currency, enabled, isMainCurrency: main && !account.currencies.some(row => row.main),
    })))
  }

  const existing = new Set(account.template.map(item => item.id))
  const links = new Map(input.template.map(item => [item.id, importedId(userId, item.id, existing)]))
  let position = (account.template.at(-1)?.position ?? -1) + 1
  const template = input.template.filter(item => !existing.has(links.get(item.id)!))
  if (template.length) {
    await tx.insert(templateItems).values(template.map(item => ({
      ...item, id: links.get(item.id)!, userId, position: position++,
    })))
  }

  for (const { items, spends, ...month } of input.months) {
    const current = account.months.find(row => row.year === month.year && row.month === month.month)
    const monthId = current?.id ?? crypto.randomUUID()
    if (!current) {
      await tx.insert(months).values({ ...month, id: monthId, userId })
    }
    else {
      // Rates are relative to the month's base. Never mix rates quoted against different bases.
      const lockedRates = current.mainCurrency === month.mainCurrency
        ? { ...month.lockedRates, ...current.lockedRates }
        : current.lockedRates
      const note = month.note && current.note && current.note !== month.note && !current.note.endsWith(`\n${month.note}`)
        ? `${current.note}\n${month.note}`
        : current.note ?? month.note
      const activeDay = current.activeDay ?? month.activeDay
      if (note !== current.note || activeDay !== current.activeDay || Object.keys(lockedRates).length !== Object.keys(current.lockedRates).length)
        await tx.update(months).set({ note, activeDay, lockedRates }).where(eq(months.id, monthId))
    }

    const itemIds = new Set(current?.items.map(item => item.id))
    let next = (current?.items.at(-1)?.position ?? -1) + 1
    const additions = items.map(item => ({
      ...item, userId, monthId, id: importedId(userId, item.id, itemIds),
      templateItemId: item.templateItemId ? links.get(item.templateItemId)! : null, position: next++,
    })).filter(item => !itemIds.has(item.id))
    if (additions.length)
      await tx.insert(monthItems).values(additions)

    const spendIds = new Set(current?.spends.map(spend => spend.id))
    const entries = spends.map(spend => ({
      ...spend, userId, monthId, id: importedId(userId, spend.id, spendIds),
    })).filter(spend => !spendIds.has(spend.id))
    if (entries.length)
      await tx.insert(dailySpends).values(entries)
  }
}

const importOptions = z.object({ strategy: z.enum(['merge', 'local', 'account']).optional() })

/** Everything the user keeps: as a file the mobile app's local mode imports, and as the copy it works on when signed in. */
export function exportRoutes(db: Database) {
  return new Hono<AuthEnv>()
    .post('/data/import', validate('query', importOptions), validate('json', localData), async (c) => {
      const userId = c.var.user.id
      const input = c.req.valid('json')
      const { strategy } = c.req.valid('query')
      const body = await db.transaction(async (tx) => {
        let account = await snapshot(tx, userId)
        if (!strategy && (account.currencies.length || account.template.length || account.months.length))
          return null
        if (strategy === 'local') {
          await tx.delete(months).where(eq(months.userId, userId))
          await tx.delete(templateItems).where(eq(templateItems.userId, userId))
          await tx.delete(userCurrencies).where(eq(userCurrencies.userId, userId))
          account = { userId, currencies: [], template: [], months: [] }
        }
        await tx.update(user).set({ onboarded: true }).where(eq(user.id, userId))
        if (strategy === 'account')
          return account
        await merge(tx, account, input)
        return snapshot(tx, userId)
      })
      return body ? c.json(body) : c.json({ error: 'Essa conta já tem dados.' }, 409)
    })
    .get('/sync/snapshot', async (c) => {
      // One instant for every table: an item can't point at a template item the answer doesn't have.
      const body = await db.transaction(tx => snapshot(tx, c.var.user.id), { isolationLevel: 'repeatable read', accessMode: 'read only' })
      return c.json(body)
    })
    .get('/data/export', async (c) => {
      const userId = c.var.user.id
      const [currencies, template, monthRows] = await Promise.all([
        db.select().from(userCurrencies).where(eq(userCurrencies.userId, userId)).orderBy(desc(userCurrencies.isMainCurrency), asc(userCurrencies.currency)),
        listTemplateItems(db, userId),
        db.select().from(months).where(eq(months.userId, userId)).orderBy(desc(months.year), desc(months.month)),
      ])
      const body: DataExport = {
        format: 'maimoni-export',
        version: 1,
        exportedAt: new Date().toISOString(),
        currencies: currencies.map(row => ({ currency: row.currency, enabled: row.enabled, main: row.isMainCurrency })),
        template: template.map(withoutVersion),
        months: await Promise.all(monthRows.map(async row => ({
          ...withoutVersion(toMonth(row)),
          items: (await listItems(db, row.id)).map(withoutVersion),
          spends: (await listSpends(db, row.id)).map(withoutVersion),
        }))),
      }
      return c.json(body)
    })
}

/**
 * Wipes the user's data: months (with their items and spends) and template.
 * Cached exchange rates are shared and stay.
 */
export function dataRoutes(db: Database) {
  return new Hono<AuthEnv>()
    .delete('/data', async (c) => {
      const userId = c.var.user.id
      await db.transaction(async (tx) => {
        await tx.delete(months).where(eq(months.userId, userId))
        await tx.delete(templateItems).where(eq(templateItems.userId, userId))
      })
      return c.body(null, 204)
    })
}
