import { expect, test } from 'bun:test'
import { dataExportSchema } from './export'
import fixture from './export.fixture.json'

// The native apps also use this format for local budget backups.
test('the export fixture matches the schema', () => {
  expect(dataExportSchema.parse(fixture)).toEqual(fixture as never)
})
