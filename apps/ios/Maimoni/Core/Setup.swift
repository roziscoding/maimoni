import Foundation

extension Currency {
    static let codes = "AUD BRL CAD CHF CNY CZK DKK EUR GBP HKD HUF IDR ILS INR ISK JPY KRW MXN MYR NOK NZD PHP PLN RON SEK SGD THB TRY USD ZAR".components(separatedBy: " ")

    static func name(_ code: String) -> String {
        portuguese.localizedString(forCurrencyCode: code) ?? code
    }
}

struct Setup {
    enum Step { case welcome, currencies, main, income, expenses, backup, daily }
    let local: Bool
    let suggested: String?
    var step: Step
    var selected: [String]
    var main: String

    init(ledger: Ledger, local: Bool, region: String? = Locale.current.currency?.identifier) {
        self.local = local
        suggested = region.flatMap { Currency.codes.contains($0) ? $0 : nil }
        step = ledger.currencies.isEmpty ? .welcome : .income
        selected = ledger.enabled.isEmpty ? [suggested].compactMap { $0 } : [ledger.main] + ledger.enabled.filter { $0 != ledger.main }
        main = selected.first ?? ""
    }

    var steps: [Step] {
        var list: [Step] = [.currencies]
        if selected.count > 1 { list.append(.main) }
        list += [.income, .expenses]
        if local { list.append(.backup) }
        return list + [.daily]
    }

    mutating func toggle(_ code: String) {
        if selected.contains(code) { selected.removeAll { $0 == code } }
        else { selected.append(code) }
        if !selected.contains(main) { main = selected.first ?? "" }
    }

    func options(matching query: String) -> [String] {
        var first = ["BRL", "EUR", "USD"]
        if let suggested {
            first.removeAll { $0 == suggested }
            first.insert(suggested, at: 0)
        }
        let rest = Currency.codes.filter { !first.contains($0) }.sorted {
            Currency.name($0).localizedStandardCompare(Currency.name($1)) == .orderedAscending
        }
        let term = query.trimmingCharacters(in: .whitespaces)
        return (first + rest).filter {
            term.isEmpty || ($0 + " " + Currency.name($0)).localizedStandardContains(term)
        }
    }

    func currencies(in ledger: Ledger) throws -> [Currency] {
        guard selected.contains(main) else { throw Failure.refused }
        let removed = Set(ledger.enabled).subtracting(selected)
        let used = ledger.template.map(\.currency) + ledger.months.flatMap {
            [$0.mainCurrency] + $0.items.map(\.currency) + $0.spends.map(\.currency)
        }
        guard removed.isDisjoint(with: used) else { throw Failure.inUse }
        let disabled = ledger.currencies.filter { !$0.enabled && !selected.contains($0.currency) }
        return selected.map { Currency(currency: $0, main: $0 == main) } + disabled
    }
}

extension Ledger {
    static func imported(_ data: Data) throws -> Ledger {
        struct Header: Decodable { let format: String; let version: Int }
        let decoder = JSONDecoder()
        guard let header = try? decoder.decode(Header.self, from: data),
              header.format == "maimoni-export", header.version == 1,
              var ledger = try? decoder.decode(Ledger.self, from: data) else { throw Failure.invalidExport }
        let codes = Set(ledger.currencies.map(\.currency))
        guard !codes.isEmpty, codes.isSubset(of: Currency.codes), codes.count == ledger.currencies.count,
              ledger.currencies.filter(\.main).count == 1, ledger.enabled.contains(ledger.main),
              ledger.template.allSatisfy({ codes.contains($0.currency) }),
              Set(ledger.months.map(\.path)).count == ledger.months.count else { throw Failure.invalidExport }
        for month in ledger.months {
            guard (2000...2100).contains(month.year), (1...12).contains(month.month),
                  (1...32).contains(month.activeDay ?? 1), codes.contains(month.mainCurrency),
                  month.items.allSatisfy({ codes.contains($0.currency) }),
                  month.lockedRates.values.allSatisfy({ $0 > 0 }),
                  month.spends.allSatisfy({ (1...month.length).contains($0.day) && codes.contains($0.currency) })
            else { throw Failure.invalidExport }
        }
        ledger.months.sort { $0.start > $1.start }
        return ledger
    }
}

extension Ledger {
    func exported() throws -> Data {
        func rows(_ items: [Item], monthID: String? = nil) -> [[String: Any]] {
            items.enumerated().map { index, item in
                var row = item.fields(template: monthID == nil)
                row["id"] = item.id
                row["position"] = index
                if let monthID {
                    row["monthId"] = monthID
                    row["templateItemId"] = item.templateItemId as Any
                }
                return row
            }
        }
        let now = Date.now.ISO8601Format()
        let records: [[String: Any]] = months.map { month in
            var row = month.fields
            row["id"] = month.id
            row["year"] = month.year
            row["month"] = month.month
            row["mainCurrency"] = month.mainCurrency
            row["createdAt"] = month.createdAt ?? now
            row["items"] = rows(month.items, monthID: month.id)
            row["spends"] = month.spends.map { spend in
                var value = spend.fields
                value["id"] = spend.id
                value["monthId"] = month.id
                value["createdAt"] = spend.createdAt
                return value
            }
            return row
        }
        return try JSONSerialization.data(withJSONObject: [
            "format": "maimoni-export", "version": 1, "exportedAt": now,
            "currencies": try JSONSerialization.jsonObject(with: JSONEncoder().encode(currencies)),
            "template": rows(template), "months": records
        ], options: [.prettyPrinted, .sortedKeys])
    }
}
