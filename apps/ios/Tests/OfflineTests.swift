import Foundation
import Testing
@testable import MaimoniCore

private let collection = "months/2026/12/spends"
private let spend = Spend(day: 27, amount: -25, currency: "EUR", note: "Freela")

private func edit() throws -> Edit {
    var corrected = spend
    corrected.amount = -35
    return try Edit(record: spend.id, path: collection + "/" + spend.id, method: "PATCH",
                    version: 1, before: spend.fields, after: corrected.fields)
}

@Test func restartBetweenOfflineWriteAndReply() throws {
    let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appending(path: "account.json")
    let post = try Edit(record: spend.id, path: collection, method: "POST",
                        version: nil, before: [:], after: spend.fields)
    var patch = try edit()
    patch.version = nil
    let deletion = try Edit(record: spend.id, path: patch.path, method: "DELETE",
                            version: nil, before: spend.fields, after: [:])
    let month = Month(year: 2026, month: 12, mainCurrency: "EUR", spends: [spend])
    let cache = Cache(ledger: Ledger(months: [month]), rates: ["EUR": ["BRL": 6.1]], pending: [post])
    try cache.write(to: file)
    var restored = try Cache.read(from: file)
    #expect(restored.rates["EUR"]?["BRL"] == 6.1)
    #expect(restored.ledger.months.first?.spends.first?.amount == -25)
    #expect(try restored.pending[0].request().body?["id"] as? String == spend.id)
    restored.pending += [patch, deletion]
    restored.accept(post, version: 1)
    #expect(try restored.pending[0].request().body?["version"] as? Int == 1)
    restored.accept(patch, version: 2)
    #expect(try restored.pending[0].request().path == patch.path + "?version=2")
}

@Test func lostReplyDoesNotDuplicateAnEdit() throws {
    let patch = try edit()
    var cache = Cache(pending: [patch])
    var current = try Edit.fields(patch.after)
    current["version"] = 2
    try cache.reject(patch, current: JSONSerialization.data(withJSONObject: current))
    #expect(cache.pending.isEmpty)
    #expect(cache.conflicts.isEmpty)
}

@Test func independentEditMergesButDifferentAmountsNeedReview() throws {
    let patch = try edit()
    var cache = Cache(pending: [patch])
    var current = spend.fields
    current["note"] = "Outra descrição"
    current["version"] = 2
    try cache.reject(patch, current: JSONSerialization.data(withJSONObject: current))
    let request = try cache.pending[0].request()
    #expect(request.body?["version"] as? Int == 2)
    #expect(request.body?["note"] == nil)
    #expect(request.body?["amount"] as? Double == -35)
    current["amount"] = -42
    current["version"] = 3
    try cache.reject(cache.pending[0], current: JSONSerialization.data(withJSONObject: current))
    #expect(cache.pending.isEmpty)
    #expect(cache.conflicts.first?.version == 3)
}

@Test func undoFirstCloseSendsNullAndMonthID() throws {
    let move = try Edit(record: "month", path: "months/2026/12", method: "PATCH",
                        version: 7, before: ["activeDay": 28], after: ["activeDay": NSNull()])
    let body = try move.request().body
    #expect(body?["activeDay"] is NSNull)
    #expect(body?["id"] as? String == "month")
}

@Test func mixedConflictSendsOnlyIndependentChanges() throws {
    var local = spend
    local.note = "Projeto"
    local.amount = -45
    local.expression = "-(40+5)"
    let patch = try Edit(record: spend.id, path: collection + "/" + spend.id, method: "PATCH",
                         version: 1, before: spend.fields, after: local.fields)
    var remote = spend.fields
    remote["version"] = 2
    remote["amount"] = -32
    remote["currency"] = "BRL"
    let month = Month(year: 2026, month: 12, mainCurrency: "EUR", spends: [local])
    var cache = Cache(ledger: Ledger(months: [month]), pending: [patch])
    try cache.reject(patch, current: JSONSerialization.data(withJSONObject: remote))
    let retry = try #require(cache.pending.first?.request().body)
    #expect(retry["note"] as? String == "Projeto")
    #expect(retry["amount"] == nil)
    #expect(retry["version"] as? Int == 2)
    let conflict = try #require(cache.conflicts.first)
    let lost = try conflict.edit.changes()
    #expect(lost.count == 2)
    #expect(lost["expression"] as? String == "-(40+5)")
    #expect(lost["amount"] as? Int == -45)
    let merged = try #require(cache.ledger.months.first?.spends.first)
    #expect(merged.amount == -32)
    #expect(merged.currency == "BRL")
    #expect(merged.note == "Projeto")
}

@Test func lostReplyWithLaterEditUsesAcknowledgedValueAsBase() throws {
    let first = try edit()
    var sent = try Edit.fields(first.after)
    sent["version"] = 2
    var latest = sent
    latest["amount"] = -50
    let later = try Edit(record: first.record, path: first.path, method: "PATCH",
                         version: 1, before: sent, after: latest)
    var cache = Cache(pending: [first, later])
    try cache.reject(first, current: JSONSerialization.data(withJSONObject: sent))
    #expect(cache.conflicts.isEmpty)
    #expect(cache.pending.count == 1)
    #expect(try cache.pending.first?.request().body?["amount"] as? Int == -50)
    #expect(cache.pending.first?.version == 2)
}
