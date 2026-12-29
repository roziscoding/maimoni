import Foundation
import Testing
@testable import MaimoniCore

@Test func currencySelectionAndResume() throws {
    var setup = Setup(ledger: Ledger(), local: true, region: "GBP")
    #expect(setup.step == .welcome)
    #expect(setup.selected == ["GBP"])
    #expect(setup.options(matching: "").prefix(4) == ["GBP", "BRL", "EUR", "USD"])
    #expect(setup.options(matching: "dolar").contains("USD"))
    #expect(setup.steps == [.currencies, .income, .expenses, .backup, .daily])
    setup.toggle("BRL")
    #expect(setup.steps.contains(.main))
    setup.main = "BRL"
    let ledger = Ledger(currencies: try setup.currencies(in: Ledger()))
    let resumed = Setup(ledger: ledger, local: false)
    #expect(resumed.main == "BRL")
    #expect(resumed.selected == ["BRL", "GBP"])
    #expect(resumed.step == .income)
    #expect(!resumed.steps.contains(.backup))
}

@Test func protectsUsedAndDisabledCurrencies() throws {
    let ledger = Ledger(currencies: [Currency(currency: "EUR", main: true), Currency(currency: "USD", enabled: false)],
                        template: [Item(currency: "EUR")])
    var setup = Setup(ledger: ledger, local: true)
    setup.toggle("BRL")
    #expect(try setup.currencies(in: ledger).last?.enabled == false)
    setup.toggle("EUR")
    #expect(throws: Failure.inUse) { try setup.currencies(in: ledger) }
    setup.toggle("BRL")
    #expect(throws: Failure.refused) { try setup.currencies(in: ledger) }
}

@Test func importExistingExport() throws {
    let root = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../packages/shared/src")
    let ledger = try Ledger.imported(Data(contentsOf: root.appending(path: "export.fixture.json")))
    var source = try Edit.fields(Data(contentsOf: root.appending(path: "export.fixture.json")))
    var exported = try Edit.fields(ledger.exported())
    source.removeValue(forKey: "exportedAt")
    exported.removeValue(forKey: "exportedAt")
    #expect(NSDictionary(dictionary: source).isEqual(to: exported))
    #expect(ledger.main == "EUR")
    #expect(ledger.template.count == 3)
    #expect(ledger.months.first?.spends.count == 2)
    #expect(throws: Failure.invalidExport) { try Ledger.imported(Data("{}".utf8)) }
}

private let user = UUID()
private final class SignInServer: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        do {
            let url = try #require(request.url)
            let result: Any
            var headers = [String: String]()
            var status = 200
            let profile: [String: Any] = ["id": user.uuidString, "name": "Joana Silva", "onboarded": false]
            if request.httpMethod == "DELETE" {
                #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer account-session")
                #expect(["/api/sessions/other", "/api/sessions", "/api/data", "/api/sessions/current"].contains(url.path))
                result = [:] as [String: String]
            } else if request.httpMethod == "POST" {
                let stream = request.httpBodyStream
                stream?.open()
                defer { stream?.close() }
                let body: [String: Any]
                if let stream {
                    body = try #require(try JSONSerialization.jsonObject(with: stream) as? [String: Any])
                } else {
                    body = try Edit.fields(request.httpBody ?? Data())
                }
                switch url.path {
                case "/api/auth/sign-up/email", "/api/auth/sign-in/email":
                    if url.path.contains("sign-up") { #expect(body["name"] as? String == "Joana") }
                    result = ["user": profile, "token": "account-session"]
                case "/api/data/import":
                    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer account-session")
                    #expect(body["format"] as? String == "maimoni-export")
                    if url.query == nil {
                        status = 409
                        result = ["error": "Essa conta já tem dados."]
                    } else {
                        #expect(url.query == "strategy=merge")
                        var snapshot = body
                        snapshot["userId"] = user.uuidString
                        result = snapshot
                    }
                case "/api/password-reset":
                    #expect(body["email"] as? String == "user@example.org")
                    result = [:] as [String: String]
                case "/api/auth/passkey/verify-authentication":
                    #expect(request.value(forHTTPHeaderField: "Cookie") == "challenge=signed%2Fcookie")
                    #expect(request.value(forHTTPHeaderField: "Origin") == "https://maimoni.roz.ninja")
                    #expect((body["response"] as? [String: String])?["id"] == "example")
                    result = ["user": profile, "session": ["token": "account-session"]]
                case "/api/auth/sign-in/social":
                    #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
                    let identity = try #require(body["idToken"] as? [String: String])
                    let provider = try #require(body["provider"] as? String)
                    #expect(identity["token"] == provider + "-id")
                    #expect(identity["nonce"] == (provider == "apple" ? "nonce" : nil))
                    headers["set-auth-token"] = "account-session"
                    result = ["user": profile]
                case "/api/auth/update-user":
                    #expect(body["onboarded"] as? Bool == true)
                    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer account-session")
                    result = ["status": true]
                default: throw URLError(.unsupportedURL)
                }
            } else {
                switch url.path {
                case "/api/auth/passkey/generate-authenticate-options":
                    headers["Set-Cookie"] = "challenge=signed%2Fcookie; Secure; HttpOnly; Path=/"
                    result = ["rpId": "maimoni.roz.ninja", "challenge": "-_8"]
                case "/api/data/export":
                    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer account-session")
                    result = try Edit.fields(Ledger(currencies: [Currency(currency: "USD", main: true)]).exported())
                case "/api/flags": result = ["purge": true]
                case "/api/sessions":
                    result = [["id": "current", "current": true, "createdAt": "2026-11-27T10:00:00Z"],
                              ["id": "other", "current": false, "createdAt": "2026-11-26T10:00:00Z"]]
                case "/api/sign-in-providers": result = ["google", "apple"]
                case "/api/auth/get-session": result = ["user": profile]
                case "/api/sync/snapshot":
                    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer account-session")
                    var snapshot = try Edit.fields(JSONEncoder().encode(Ledger(currencies: [Currency(currency: "EUR", main: true)])))
                    snapshot["userId"] = user.uuidString
                    result = snapshot
                default: throw URLError(.unsupportedURL)
                }
            }
            let data = try JSONSerialization.data(withJSONObject: result)
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }
}

@Test @MainActor func migrationWaitsForChoiceAndExportsTheReplacedSide() async throws {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    let suite = UUID().uuidString
    let preferences = try #require(UserDefaults(suiteName: suite))
    defer {
        preferences.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
    }
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [SignInServer.self]
    var saved: Credentials?
    let store = Store(session: nil, client: URLSession(configuration: config), directory: folder, preferences: preferences) { saved = $0 }
    try await store.importLocal(Ledger(currencies: [Currency(currency: "BRL", main: true)]), backup: false)
    try await store.login(email: "user@example.org", password: "password")
    #expect(store.local && store.choosingImport && saved == nil)
    let remote = try await store.exportBeforeReplacing(.local)
    let local = try await store.exportBeforeReplacing(.account)
    #expect(try Ledger.imported(remote).main == "USD")
    #expect(try Ledger.imported(local).main == "BRL")
    store.cancelImport()
    #expect(store.local && !store.choosingImport && saved == nil)
    try await store.login(email: "user@example.org", password: "password")
    try await store.transfer(.merge)
    #expect(!store.local && !store.needsSetup && saved?.onboarded == true)
    #expect(store.ledger.main == "BRL")
}

@Test @MainActor func recoveryKeepsLocalBudgetAndAccountConflictsSeparate() async throws {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    let suite = UUID().uuidString
    let preferences = try #require(UserDefaults(suiteName: suite))
    defer {
        preferences.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
    }
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [SignInServer.self]
    let store = Store(session: nil, client: URLSession(configuration: config), directory: folder, preferences: preferences)
    let edit = try Edit(record: "pending", path: "template/items", method: "POST", version: nil, before: [:], after: [:])
    try Cache(conflicts: [Conflict(edit: edit)]).write(to: folder.appending(path: user.uuidString + ".json"))
    try await store.importLocal(Ledger(currencies: [Currency(currency: "BRL", main: true)]), backup: false)
    try await store.login(email: "user@example.org", password: "password")
    #expect(store.local && store.needsRecovery && !store.choosingImport)
    try store.recoverAccount()
    #expect(!store.local && store.cache.conflicts.first?.id == "pending")
    #expect(try Cache.read(from: folder.appending(path: "local.json")).ledger.main == "BRL")
}

@Test @MainActor func signupStartsSetup() async throws {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [SignInServer.self]
    let store = Store(session: nil, client: URLSession(configuration: config), directory: folder)
    try await store.login(email: "user@example.org", password: "password", name: "Joana")
    #expect(store.signedIn && store.needsSetup)
}

@Test @MainActor func socialLoginAndFinishWithoutMonth() async throws {
    for provider in ["apple", "google"] {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SignInServer.self]
        var saved: Credentials?
        let store = Store(session: nil, client: URLSession(configuration: config), directory: folder) { saved = $0 }
        #expect(try await store.providers().contains(provider))
        try await store.login(provider: provider, token: provider + "-id", nonce: provider == "apple" ? "nonce" : nil)
        #expect(store.firstName == "Joana")
        #expect(store.needsSetup)
        #expect(saved?.onboarded == false)
        try await store.finishSetup(month: nil)
        #expect(saved?.onboarded == true)
        #expect(store.ledger.months.isEmpty)
        #expect(store.showingCompletion)
        store.showingCompletion = false
        #expect(!store.needsSetup)
    }
}

@Test @MainActor func localSetupResumesCreatesMonthOnceAndRemembersBackup() async throws {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    let suite = UUID().uuidString
    let preferences = try #require(UserDefaults(suiteName: suite))
    defer {
        preferences.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
    }
    let client = URLSession(configuration: .ephemeral)
    let first = Store(session: nil, client: client, directory: folder, preferences: preferences)
    try await first.useLocal()
    #expect(first.needsSetup)
    try await first.setCurrencies([Currency(currency: "BRL", main: true)])
    try first.save(Item(name: "Salário", currency: "BRL", kind: "income", amount: 6500), in: nil)
    try first.save(Item(name: "Aluguel", currency: "BRL", amount: 1500), in: nil)
    try first.setBackup(true)

    let resumed = Store(session: nil, client: client, directory: folder, preferences: preferences)
    try await resumed.load()
    #expect(resumed.needsSetup)
    #expect(Setup(ledger: resumed.ledger, local: true).step == .income)
    let month = Month(year: 2026, month: 12, mainCurrency: "BRL")
    try await resumed.finishSetup(month: month)
    #expect(resumed.showingCompletion)
    #expect(resumed.ledger.months.first?.items.count == 2)
    try await resumed.finishSetup(month: month)
    #expect(resumed.ledger.months.count == 1)
    let reopened = Store(session: nil, client: client, directory: folder, preferences: preferences)
    try await reopened.load()
    #expect(!reopened.needsSetup)
    #expect(reopened.cache.backup == true)
    #expect(reopened.cache.pending.isEmpty)
    #expect(reopened.ledger.months.count == 1)
}

@Test @MainActor func passkeyAndAccountControlsAgainstMock() async throws {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [SignInServer.self]
    let store = Store(session: nil, client: URLSession(configuration: config), directory: folder)
    try await store.resetPassword("user@example.org")
    let (domain, challenge, cookie) = try await store.passkeyOptions()
    #expect(domain == "maimoni.roz.ninja")
    #expect(challenge == Data([251, 255]))
    try await store.login(assertion: ["id": "example"], cookie: cookie)
    await store.refresh()
    #expect(store.signedIn)
    let devices = try await store.sessions()
    #expect(devices.count == 2)
    await #expect(throws: Failure.refused) { try await store.revoke(devices[0]) }
    try await store.revoke(devices[1])
    try await store.revoke(nil)
    #expect(await store.canPurge())
    try await store.purge()
    #expect(store.ledger.currencies.count == 1)
    try await store.logout()
    #expect(!store.signedIn)
}
