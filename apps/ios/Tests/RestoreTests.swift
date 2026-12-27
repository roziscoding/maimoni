import Foundation
import Testing
@testable import MaimoniCore

@Test @MainActor func backupWithoutPreferencesOpensLocalBudget() async throws {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    let suite = UUID().uuidString
    let preferences = try #require(UserDefaults(suiteName: suite))
    defer {
        preferences.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
    }
    let ledger = Ledger(currencies: [Currency(currency: "EUR", main: true)],
                        template: [Item(name: "Aluguel", currency: "EUR", amount: 700)])
    try Cache(onboarded: true, backup: true, ledger: ledger).write(to: folder.appending(path: "local.json"))
    let store = Store(session: nil, client: .shared, directory: folder, preferences: preferences)
    #expect(store.local)
    try await store.load()
    #expect(store.ledger.template.first?.amount == 700)
    #expect(store.cache.backup == true)
    #expect(!store.needsSetup)
    try await store.logout()
    let next = Store(session: nil, client: .shared, directory: folder, preferences: preferences)
    #expect(!next.signedIn)
}

@Test func flutterLocalBudgetKeepsLinksAndRates() throws {
    let restored = try FlutterImport.restore(owner: nil, backup: true) { sql in
        if sql.contains("FROM meta") { return [["key": "onboarded", "value": "true"]] }
        if sql.contains("FROM currencies") { return [["currency": "EUR", "main": Int64(1), "enabled": Int64(1)]] }
        if sql.contains("FROM template_items") {
            return [["id": "a", "name": "Luz", "currency": "EUR", "kind": "expense", "variable": Int64(1)]]
        }
        if sql.contains("FROM month_items") {
            return [["id": "b", "name": "Luz", "currency": "EUR", "kind": "expense", "month_id": "m",
                     "template_item_id": "a", "paid": Int64(0), "needs_review": Int64(1), "amount": 45.5]]
        }
        if sql.contains("FROM daily_spends") {
            return [["id": "c", "month_id": "m", "day": 1, "currency": "EUR", "amount": -30,
                     "created_at": "2026-12-01T00:00:00Z"]]
        }
        if sql.contains("FROM months") {
            return [["id": "m", "year": 2026, "month": 12, "main_currency": "EUR", "active_day": 2,
                     "locked_rates": #"{"BRL":6}"#, "note": "Viagem"]]
        }
        if sql.contains("FROM stored_rates") {
            return [["base": "EUR", "rates": #"{"BRL":5.92}"#, "source": "frankfurter"]]
        }
        throw Failure.restore
    }
    let cache = try #require(restored)
    #expect(cache.backup == true)
    #expect(cache.onboarded == true)
    #expect(cache.ledger.enabled == ["EUR"])
    #expect(cache.ledger.template.first?.variable == true)
    let month = try #require(cache.ledger.months.first)
    #expect(month.note == "Viagem")
    #expect(month.items.first?.templateItemId == "a")
    #expect(month.items.first?.needsReview == true)
    #expect(month.spends.first?.amount == -30)
    #expect(month.lockedRates["BRL"] == 6)
    #expect(cache.rates["EUR"]?["BRL"] == 5.92)
}

@Test func flutterAccountRequiresSameOwnerAndPreservesOutbox() throws {
    let owner = UUID()
    func rows(_ sql: String) -> [FlutterImport.Row] {
        if sql.contains("FROM meta") { return [["key": "user_id", "value": owner.uuidString]] }
        if sql.contains("FROM template_items") {
            return [["id": "a", "name": "Luz", "currency": "EUR", "kind": "expense", "amount": 55, "variable": 0]]
        }
        if sql.contains("FROM record_versions") { return [["record_id": "a", "version": Int64(4)]] }
        if sql.contains("FROM outbox") {
            return [["record_id": "a", "type": "templateItem", "op": "update",
                     "base": #"{"name":"Luz","amount":40,"kind":"expense","currency":"EUR","variable":false}"#,
                     "sent": #"{"name":"Luz","amount":45,"kind":"expense","currency":"EUR","variable":false}"#]]
        }
        return []
    }
    #expect(try FlutterImport.restore(owner: UUID(), backup: false, query: rows) == nil)
    let restored = try FlutterImport.restore(owner: owner, backup: false, query: rows)
    let cache = try #require(restored)
    #expect(cache.pending.count == 2)
    #expect(cache.ledger.template.first?.version == 4)
    #expect(try cache.pending[0].request().body?["amount"] as? Int == 45)
    #expect(try cache.pending[1].request().body?["amount"] as? Int == 55)
}
