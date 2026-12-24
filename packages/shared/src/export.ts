import { z } from 'zod'
import { dailySpendSchema, monthItemSchema, monthSchema, templateItemSchema, userCurrencySchema } from './schemas'

/**
 * Everything a person keeps, as one file: what `GET /api/data/export` answers and what the mobile
 * app's local mode exports and imports. Ids and links between items are kept, so the file can be
 * loaded into either storage as it is.
 *
 * Changing the shape takes a new `version`, and every reader has to keep accepting the old ones.
 */
export const dataExportSchema = z.object({
  format: z.literal('maimoni-export'),
  version: z.literal(1),
  exportedAt: z.iso.datetime(),
  currencies: z.array(userCurrencySchema.omit({ inUse: true })),
  // Record versions only mean something to the server that counts them, so they stay out of the file.
  template: z.array(templateItemSchema.omit({ version: true })),
  months: z.array(monthSchema.omit({ version: true }).extend({
    items: z.array(monthItemSchema.omit({ version: true })),
    spends: z.array(dailySpendSchema.omit({ version: true })),
  })),
})
export type DataExport = z.infer<typeof dataExportSchema>
