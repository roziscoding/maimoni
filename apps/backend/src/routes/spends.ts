import type { DailySpend } from '@maimoni/shared'
import type { AuthEnv } from '../auth'
import type { Database } from '../db'
import { createDailySpendSchema, daysInMonth, expectedVersionSchema, monthKeySchema, updateDailySpendSchema } from '@maimoni/shared'
import { and, asc, eq } from 'drizzle-orm'
import { Hono } from 'hono'
import { z } from 'zod'
import { dailySpends } from '../db/schema'
import { validate } from '../lib/validate'
import { ID_IN_USE, versionConflict } from '../lib/versions'
import { CURRENCY_NOT_ADDED, userHasCurrency } from './currencies'
import { findMonth } from './months'

const spendParam = monthKeySchema.extend({ id: z.uuid() })

export function toDailySpend(row: typeof dailySpends.$inferSelect): DailySpend {
  const { updatedAt: _updatedAt, userId: _userId, ...spend } = row
  return { ...spend, createdAt: new Date(spend.createdAt).toISOString() }
}

export async function listSpends(db: Database, monthId: string) {
  const rows = await db.select().from(dailySpends).where(eq(dailySpends.monthId, monthId)).orderBy(asc(dailySpends.day), asc(dailySpends.createdAt))
  return rows.map(toDailySpend)
}

/**
 * Day-to-day spending. The client sends the day (the open day it shows), so day boundaries follow
 * the browser's timezone rather than the server's.
 */
export function spendRoutes(db: Database) {
  async function findSpend(monthId: string, id: string) {
    const [row] = await db.select().from(dailySpends).where(and(eq(dailySpends.id, id), eq(dailySpends.monthId, monthId))).limit(1)
    return row
  }

  return new Hono<AuthEnv>()
    .post('/months/:year/:month/spends', validate('param', monthKeySchema), validate('json', createDailySpendSchema), async (c) => {
      const key = c.req.valid('param')
      const row = await findMonth(db, c.var.user.id, key)
      if (!row)
        return c.json({ error: 'Month not found' }, 404)
      const input = c.req.valid('json')
      if (input.day > daysInMonth(key.year, key.month))
        return c.json({ error: 'Day is outside the month' }, 400)
      // A spend sent without a currency is in the one the month is worked out in.
      const currency = input.currency ?? row.mainCurrency
      if (!await userHasCurrency(db, row.userId, currency))
        return c.json(CURRENCY_NOT_ADDED, 400)
      const [spend] = await db.insert(dailySpends)
        .values({ ...input, currency, monthId: row.id, userId: row.userId })
        .onConflictDoNothing({ target: dailySpends.id })
        .returning()
      if (spend)
        return c.json(toDailySpend(spend), 201)
      // The client sent this id before and lost the answer, unless it belongs somewhere else.
      const existing = await findSpend(row.id, input.id!)
      return existing ? c.json(toDailySpend(existing)) : c.json(ID_IN_USE, 409)
    })
    .patch('/months/:year/:month/spends/:id', validate('param', spendParam), validate('json', updateDailySpendSchema), async (c) => {
      const { id, ...key } = c.req.valid('param')
      const row = await findMonth(db, c.var.user.id, key)
      if (!row)
        return c.json({ error: 'Month not found' }, 404)
      const { version, ...input } = c.req.valid('json')
      if (input.day !== undefined && input.day > daysInMonth(key.year, key.month))
        return c.json({ error: 'Day is outside the month' }, 400)
      if (input.currency && !await userHasCurrency(db, row.userId, input.currency))
        return c.json(CURRENCY_NOT_ADDED, 400)
      // A plain amount replaces whatever expression produced the previous one.
      const expression = input.amount !== undefined && input.expression === undefined ? null : input.expression
      const [spend] = await db.update(dailySpends)
        .set({ ...input, expression })
        .where(and(eq(dailySpends.id, id), eq(dailySpends.monthId, row.id), version === undefined ? undefined : eq(dailySpends.version, version)))
        .returning()
      if (spend)
        return c.json(toDailySpend(spend))
      const current = await findSpend(row.id, id)
      return current ? c.json(versionConflict(toDailySpend(current)), 409) : c.json({ error: 'Spend not found' }, 404)
    })
    .delete('/months/:year/:month/spends/:id', validate('param', spendParam), validate('query', expectedVersionSchema), async (c) => {
      const { id, ...key } = c.req.valid('param')
      const { version } = c.req.valid('query')
      const row = await findMonth(db, c.var.user.id, key)
      if (!row)
        return c.json({ error: 'Month not found' }, 404)
      const [spend] = await db.delete(dailySpends)
        .where(and(eq(dailySpends.id, id), eq(dailySpends.monthId, row.id), version === undefined ? undefined : eq(dailySpends.version, version)))
        .returning({ id: dailySpends.id })
      if (spend)
        return c.body(null, 204)
      const current = await findSpend(row.id, id)
      return current ? c.json(versionConflict(toDailySpend(current)), 409) : c.json({ error: 'Spend not found' }, 404)
    })
}
