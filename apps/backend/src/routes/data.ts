import type { DataExport, SyncSnapshot } from '@maimoni/shared'
import type { AuthEnv } from '../auth'
import type { Database } from '../db'
import { asc, desc, eq } from 'drizzle-orm'
import { Hono } from 'hono'
import { dailySpends, monthItems, months, templateItems, userCurrencies } from '../db/schema'
import { listItems, toMonth, toMonthItem } from './months'
import { listSpends, toDailySpend } from './spends'
import { listTemplateItems } from './template'

function withoutVersion<T extends { version: number }>({ version: _version, ...record }: T) {
  return record
}

/** Everything the user keeps: as a file the mobile app's local mode imports, and as the copy it works on when signed in. */
export function exportRoutes(db: Database) {
  return new Hono<AuthEnv>()
    .get('/sync/snapshot', async (c) => {
      const userId = c.var.user.id
      // One instant for every table: an item can't point at a template item the answer doesn't have.
      const body = await db.transaction(async (tx): Promise<SyncSnapshot> => {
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
      }, { isolationLevel: 'repeatable read', accessMode: 'read only' })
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
