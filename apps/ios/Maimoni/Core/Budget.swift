import Foundation

let portuguese = Locale(identifier: "pt_BR")
let calendar = Calendar(identifier: .gregorian)

func money(_ value: Double?, _ currency: String) -> String {
    guard let value else { return "—" }
    return value.formatted(.currency(code: currency).locale(portuguese))
}

func cents(_ value: Double) -> Double {
    floor(value * 100 + 0.5) / 100
}

struct Currency: Codable, Identifiable {
    var currency: String
    var enabled = true
    var main = false
    var id: String { currency }
}

struct Item: Codable, Identifiable {
    var id = UUID().uuidString.lowercased()
    var name = ""
    var currency: String
    var kind = "expense"
    var amount: Double?
    var expression: String?
    var variable: Bool?
    var paid: Bool?
    var needsReview: Bool?
    var templateItemId: String?
    var version: Int?
}

struct Spend: Codable, Identifiable {
    var id = UUID().uuidString.lowercased()
    var day: Int
    var amount: Double
    var currency: String
    var note: String?
    var expression: String?
    var createdAt = Date.now.ISO8601Format()
    var version: Int?

    var title: String { note ?? (amount < 0 ? "Entrada" : "Gasto") }
}

struct Month: Codable, Identifiable {
    var id = UUID().uuidString.lowercased()
    var year: Int
    var month: Int
    var mainCurrency: String
    var lockedRates: [String: Double] = [:]
    var activeDay: Int?
    var note: String?
    var createdAt: String?

    var fields: [String: Any] {
        ["activeDay": activeDay as Any, "note": note as Any, "lockedRates": lockedRates]
    }

    var items: [Item] = []
    var spends: [Spend] = []
    var version: Int?

    var path: String { "months/\(year)/\(month)" }
    var start: Date { calendar.date(from: DateComponents(year: year, month: month, day: 1))! }
    var name: String { start.formatted(.dateTime.locale(portuguese).month(.wide)).capitalized }
    var length: Int { calendar.range(of: .day, in: .month, for: start)!.count }

    func openDay(on date: Date) -> Int? {
        let phase = calendar.compare(start, to: date, toGranularity: .month)
        guard phase != .orderedAscending else { return nil }
        let day = activeDay ?? (phase == .orderedSame ? calendar.component(.day, from: date) : 1)
        return day <= length ? day : nil
    }

    func closing(day: Int, on date: Date) -> Month {
        var next = self
        next.activeDay = min(length + 1, max(day + 1, calendar.component(.day, from: date)))
        return next
    }
}

struct Ledger: Codable {
    var currencies: [Currency] = []
    var template: [Item] = []
    var months: [Month] = []

    var main: String { currencies.first(where: \.main)?.currency ?? "EUR" }
    var enabled: [String] { currencies.filter(\.enabled).map(\.currency) }

    func month(at date: Date) -> Month? {
        months.first { calendar.isDate($0.start, equalTo: date, toGranularity: .month) }
    }

    func create(_ month: Month, copying previous: Bool) -> Month {
        var result = month
        result.createdAt = Date.now.ISO8601Format()
        let source = months.filter { $0.start < month.start }.max { $0.start < $1.start }
        result.items = (previous ? source?.items ?? [] : template).map { item in
            let link = previous ? item.templateItemId : item.id
            let review = template.first { $0.id == link }?.variable == true
            return Item(name: item.name, currency: item.currency, kind: item.kind,
                        amount: item.amount, expression: item.expression, paid: false,
                        needsReview: review, templateItemId: link)
        }
        return result
    }
}

struct Budget {
    let main: String
    let rates: [String: Double]
    let day: Int?
    let days: Int
    let net: Double?
    let amount: Double?
    let spentBefore: Double
    let expenses: Double
    let income: Double
    let entries: [Spend]
    let missing: [String]
    let monthlyIncome: Double

    var remaining: Double? { amount.map { cents($0 - expenses + income) } }

    init(_ month: Month, rates live: [String: Double], on date: Date) {
        let main = month.mainCurrency
        let rates = live.merging(month.lockedRates) { _, locked in locked }
        let day = month.openDay(on: date)
        let days = day.map { month.length - $0 + 1 } ?? 0
        var missing = Set<String>()
        func convert(_ value: Double, from currency: String) -> Double {
            if currency == main || value == 0 { return value }
            guard let rate = rates[currency], rate > 0 else {
                missing.insert(currency)
                return 0
            }
            return cents(value / rate)
        }

        var total = 0.0
        var monthlyIncome = 0.0
        for (code, items) in Dictionary(grouping: month.items, by: \.currency) {
            let income = items.filter { $0.kind == "income" }.compactMap(\.amount).reduce(0, +)
            let bills = items.filter { $0.kind == "expense" }.compactMap(\.amount).reduce(0, +)
            total += convert(cents(income - bills), from: code)
            monthlyIncome += convert(cents(income), from: code)
        }
        self.net = missing.isEmpty ? cents(total) : nil
        self.monthlyIncome = cents(monthlyIncome)
        var before = 0.0, income = 0.0, expenses = 0.0
        for spend in month.spends {
            if spend.currency != main && rates[spend.currency] == nil { continue }
            let cost = convert(spend.amount, from: spend.currency)
            if spend.day != day { before += cost }
            else if cost < 0 { income -= cost }
            else { expenses += cost }
        }
        self.entries = month.spends.filter { $0.day == day }.sorted { $0.createdAt > $1.createdAt }
        self.main = main
        self.rates = rates
        self.day = day
        self.days = days
        self.expenses = cents(expenses)
        self.income = cents(income)
        self.spentBefore = cents(before)
        self.missing = missing.sorted()
        self.amount = days > 0 && missing.isEmpty ? cents((cents(total) - cents(before)) / Double(days)) : nil
    }
}

func timestamp(_ value: String) -> Date? {
    (try? Date(value, strategy: .iso8601)) ?? (try? Date(value, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
}

struct DayResult: Identifiable {
    let id: Int
    let budget: Double?
    let spent: Double
    var balance: Double? { budget.map { cents($0 - spent) } }
}

extension Budget {
    var spentTotal: Double { cents(spentBefore + expenses - income) }

    func history(_ month: Month) -> [DayResult] {
        var totals = [Int: Double]()
        for spend in month.spends {
            guard let rate = spend.currency == main ? 1 : rates[spend.currency], rate > 0 else { continue }
            totals[spend.day, default: 0] += cents(spend.amount / rate)
        }
        let open = day ?? month.length + 1
        var prior = 0.0
        return (1...month.length).map { index in
            let value: Double?
            if index == open { value = amount }
            else if index > open { value = net.map { cents(($0 - spentTotal) / Double(month.length - open)) } }
            else { value = net.map { cents(($0 - prior) / Double(month.length - index + 1)) } }
            let spent = cents(totals[index] ?? 0)
            prior = cents(prior + spent)
            return DayResult(id: index, budget: value, spent: spent)
        }
    }
}
