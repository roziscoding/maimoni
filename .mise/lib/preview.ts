import budget from '../../packages/shared/src/export.fixture.json'

const now = new Date()
const month = budget.months[0]!
const shift = now.getDate() - month.activeDay
month.year = now.getFullYear()
month.month = now.getMonth() + 1
month.activeDay = now.getDate()
for (const spend of month.spends)
  spend.day = Math.max(1, spend.day + shift)

console.log(Buffer.from(JSON.stringify(budget)).toString('base64'))
