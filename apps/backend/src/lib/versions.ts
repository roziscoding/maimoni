import type { ApiError, DailySpend, Month, MonthItem, TemplateItem, VersionConflict } from '@maimoni/shared'

/** The 409 for a write made against a version of the record that is no longer the current one. */
export function versionConflict<T extends Month | MonthItem | DailySpend | TemplateItem>(current: T): VersionConflict<T> {
  return { error: 'The record changed since it was read', current }
}

/** The 409 for a record sent with an id that something else already has. */
export const ID_IN_USE: ApiError = { error: 'This id is already in use' }
