import Foundation
import Testing
@testable import MaimoniCore

private let date = calendar.date(from: DateComponents(year: 2026, month: 12, day: 27))!

@Test func dailyIncomeAndClose() throws {
    var month = Month(year: 2026, month: 12, mainCurrency: "EUR")
    month.items = [Item(currency: "EUR", kind: "income", amount: 1800)]
    month.spends = [
        Spend(day: 26, amount: 1500, currency: "EUR"),
        Spend(day: 27, amount: 18, currency: "EUR"),
        Spend(day: 27, amount: -25, currency: "EUR")
    ]
    let budget = Budget(month, rates: [:], on: date)
    #expect(budget.amount == 60)
    #expect(budget.income == 25)
    #expect(budget.expenses == 18)
    #expect(budget.remaining == 67)
    let next = month.closing(day: 27, on: date)
    #expect(Budget(next, rates: [:], on: date).amount == 76.75)
    #expect(month.closing(day: 25, on: date).activeDay == 27)
    #expect(month.closing(day: 31, on: date).openDay(on: date) == nil)
}

@Test func ratesAndMonthBoundaries() {
    var month = Month(year: 2026, month: 12, mainCurrency: "EUR")
    month.items = [Item(currency: "BRL", kind: "income", amount: 3000)]
    month.spends = [Spend(day: 27, amount: -60, currency: "BRL")]
    #expect(Budget(month, rates: [:], on: date).remaining == nil)
    month.lockedRates = ["BRL": 6]
    #expect(Budget(month, rates: ["BRL": 5], on: date).remaining == 110)
    let january = calendar.date(byAdding: .day, value: 5, to: date)!
    #expect(month.openDay(on: january) == nil)
    #expect(Month(year: 2027, month: 1, mainCurrency: "EUR").openDay(on: date) == 1)
}

@Test func copyPreviousDoesNotCarryPaymentsOrDailySpends() {
    let template = Item(name: "Luz", currency: "EUR", amount: 20, variable: true)
    var ledger = Ledger(template: [template])
    var first = ledger.create(Month(year: 2026, month: 11, mainCurrency: "EUR"), copying: false)
    first.items[0].paid = true
    first.items[0].amount = 31
    first.spends = [Spend(day: 1, amount: 7, currency: "EUR")]
    ledger.months = [first]
    let next = ledger.create(Month(year: 2026, month: 12, mainCurrency: "EUR"), copying: true)
    #expect(next.items.first?.amount == 31)
    #expect(next.items.first?.needsReview == true)
    #expect(next.items.first?.paid == false)
    #expect(next.spends.isEmpty)
}

@Test func arithmetic() {
    #expect(Amount("=R$ 1.250,99 + (2,50 * 2)")?.value == 1255.99)
    #expect(Amount("11.99+2.99")?.value == 14.98)
    #expect(Amount("2.500")?.value == 2500)
    #expect(Amount("10/0") == nil)
    #expect(Amount("1,2,3") == nil)
}

@Test func replayClosedDaysAndProjectUpcoming() throws {
    var month = Month(year: 2026, month: 12, mainCurrency: "EUR", activeDay: 3)
    month.items = [Item(currency: "EUR", kind: "income", amount: 310)]
    month.spends = [Spend(day: 1, amount: 40, currency: "EUR"),
                    Spend(day: 2, amount: 30, currency: "BRL"),
                    Spend(day: 3, amount: -25, currency: "EUR")]
    let budget = Budget(month, rates: ["BRL": 6], on: date)
    let days = budget.history(month)
    #expect(days.count == 31)
    #expect(days[0].balance == -30)
    #expect(days[1].budget == 9)
    #expect(days[1].balance == 4)
    #expect(days[2].balance == budget.remaining)
    #expect(days[3].budget == 10.36)
    month.spends.append(Spend(day: 1, amount: 30, currency: "EUR"))
    let after = Budget(month, rates: ["BRL": 6], on: date)
    #expect(after.history(month)[1].budget == 8)
    #expect(after.amount == 8.1)
    #expect(timestamp("2026-11-26T18:30:00.000Z") == timestamp("2026-11-26T18:30:00Z"))
}

@Test func unavailableSpendRateWaitsForConversion() {
    var month = Month(year: 2026, month: 12, mainCurrency: "EUR")
    month.items = [Item(currency: "EUR", kind: "income", amount: 100)]
    month.spends = [Spend(day: 27, amount: 30, currency: "BRL")]
    #expect(Budget(month, rates: [:], on: date).remaining == 20)
    #expect(Budget(month, rates: ["BRL": 6], on: date).remaining == 15)
}
