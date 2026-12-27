import Foundation
import Testing
@testable import MaimoniCore

private let owner = UUID()
private let entry = Spend(day: 27, amount: -25, currency: "EUR")
private let december = Month(year: 2026, month: 12, mainCurrency: "EUR", version: 1)

private class Server: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, request.value(forHTTPHeaderField: "Authorization") == "Bearer test" else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let body: Data
        do {
            switch (request.httpMethod, url.path) {
            case ("GET", "/api/auth/get-session"):
                body = try JSONSerialization.data(withJSONObject: ["user": ["id": owner.uuidString]])
            case ("POST", "/api/months/2026/12/spends"):
                let stream = request.httpBodyStream
                stream?.open()
                defer { stream?.close() }
                let payload: Any
                if let stream { payload = try JSONSerialization.jsonObject(with: stream) }
                else { payload = try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) }
                let row = try #require(payload as? [String: Any])
                #expect(row["id"] as? String == entry.id)
                #expect(row["amount"] as? Double == -25)
                body = try JSONSerialization.data(withJSONObject: ["id": entry.id, "version": 1] as [String: Any])
            case ("GET", "/api/sync/snapshot"):
                var month = december
                var saved = entry
                saved.version = 1
                month.spends = [saved]
                let ledger = Ledger(currencies: [Currency(currency: "EUR", main: true)], months: [month])
                var result = try Edit.fields(JSONEncoder().encode(ledger))
                result["userId"] = owner.uuidString
                body = try JSONSerialization.data(withJSONObject: result)
            default:
                throw URLError(.unsupportedURL)
            }
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
            return
        }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
}

private final class Disconnected: Server, @unchecked Sendable {
    override func startLoading() {
        client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
    }
}

@Test @MainActor func offlineAccountSurvivesRestartAndReconnects() async throws {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appending(path: owner.uuidString + ".json")
    try Cache(ledger: Ledger(months: [december])).write(to: file)

    func open(_ server: Server.Type, user: UUID = owner) async throws -> Store {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [server]
        let store = Store(session: Credentials(owner: user, token: "test"),
                          client: URLSession(configuration: config), directory: folder)
        try await store.load()
        await store.refresh()
        return store
    }

    let first = try await open(Disconnected.self)
    #expect(first.loaded && first.offline)
    try first.save(entry, in: december)
    await first.refresh()
    let second = try await open(Disconnected.self)
    #expect(second.ledger.months.first?.spends.first?.amount == -25)
    #expect(second.cache.pending.count == 1)
    do {
        _ = try await open(Disconnected.self, user: UUID())
        Issue.record("Another account must not open the saved ledger.")
    } catch let error as URLError {
        #expect(error.code == .notConnectedToInternet)
    }
    let connected = try await open(Server.self)
    #expect(!connected.offline)
    #expect(connected.cache.pending.isEmpty)
    #expect(connected.ledger.months.first?.spends.count == 1)
    #expect(connected.ledger.months.first?.spends.first?.version == 1)
    #expect(try Cache.read(from: file).pending.isEmpty)
}

@Test @MainActor func offlineMonthEditsPreserveChangesAcrossRestart() async throws {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appending(path: owner.uuidString + ".json")
    try Cache(ledger: Ledger(months: [december])).write(to: file)
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [Disconnected.self]
    let store = Store(session: Credentials(owner: owner, token: "test"),
                      client: URLSession(configuration: config), directory: folder)
    try await store.load()
    try store.update(december) { $0.note = "Viagem" }
    try store.update(december) { $0.lockedRates["BRL"] = 6 }
    try store.moveDay(december, to: 28)
    await store.refresh()
    let state = try Cache.read(from: file)
    #expect(state.pending.count == 3)
    #expect(state.ledger.months.first?.note == "Viagem")
    #expect(state.ledger.months.first?.lockedRates["BRL"] == 6)
    #expect(state.ledger.months.first?.activeDay == 28)
    for edit in state.pending {
        let body = try #require(edit.request().body)
        #expect(body["id"] as? String == december.id)
        #expect(body.count == 3)
    }
}

@Test @MainActor func localPlanningAndExport() async throws {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    let suite = UUID().uuidString
    let preferences = try #require(UserDefaults(suiteName: suite))
    defer {
        preferences.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
    }
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [Disconnected.self]
    let store = Store(session: nil, client: URLSession(configuration: config), directory: folder, preferences: preferences)
    try await store.importLocal(Ledger(currencies: [Currency(currency: "EUR", main: true)], months: [december]), backup: false)
    let first = Item(name: "Casa", currency: "EUR", amount: 200)
    let second = Item(name: "Luz", currency: "EUR", amount: 20)
    try store.save(first, in: december)
    try store.save(second, in: december)
    try await store.order([second, first], in: december)
    try await store.promote(second, in: december)
    var linked = try #require(store.ledger.months.first?.items.first)
    #expect(linked.templateItemId == store.ledger.template.first?.id)
    linked.amount = 42
    try store.save(linked, in: december)
    try await store.promote(linked, in: december)
    let copy = try Ledger.imported(await store.exportData())
    #expect(copy.template.count == 1)
    #expect(copy.template.first?.amount == 42)
    try store.save(copy.template[0], in: nil, deleting: true)
    #expect(store.ledger.months.first?.items.first?.templateItemId == nil)
    try await store.delete(december)
    #expect(store.ledger.months.isEmpty)
    #expect(store.cache.pending.isEmpty)
}
