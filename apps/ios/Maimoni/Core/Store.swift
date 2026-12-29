import Foundation
import Observation
import Security

@MainActor private enum Session {
    static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "ninja.roz.maimoni",
        kSecAttrAccount as String: "session"
    ]

    static func read() -> Credentials? {
        guard let data = data(for: query) else { return nil }
        return try? JSONDecoder().decode(Credentials.self, from: data)
    }

    private static func data(for query: [String: Any]) -> Data? {
        var options = query
        options[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(options as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return data
    }

    private static var revocations: [String: Any] {
        var key = query
        key[kSecAttrAccount as String] = "pending-signouts"
        return key
    }

    static var pending: [String] {
        guard let data = data(for: revocations) else { return [] }
        return (try? JSONDecoder().decode([String].self, from: data)) ?? []
    }

    static func setPending(_ tokens: [String]) throws {
        try write(tokens.isEmpty ? nil : JSONEncoder().encode(tokens), to: revocations)
    }

    static func save(_ token: Credentials?) throws {
        try write(token.map { try JSONEncoder().encode($0) }, to: query)
    }

    private static func write(_ data: Data?, to query: [String: Any]) throws {
        guard let data else {
            let status = SecItemDelete(query as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure.session }
            return
        }
        let values: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        let status = SecItemUpdate(query as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            guard SecItemAdd(query.merging(values) { _, new in new } as CFDictionary, nil) == errSecSuccess
            else { throw Failure.session }
        } else if status != errSecSuccess { throw Failure.session }
    }
}

enum Failure: String, LocalizedError {
    case restore = "Não foi possível recuperar os dados da versão anterior. O arquivo original foi preservado."
    case session = "Não foi possível acessar a sessão no Chaves."
    case social = "Não foi possível entrar com essa conta. Tente novamente."
    case noAccount = "Não existe uma conta do maimoni com esse e-mail."
    case throttled = "Muitas tentativas. Aguarde um pouco e tente de novo."
    case invalidExport = "Escolha um arquivo JSON exportado pelo maimoni."
    case inUse = "Uma das moedas ainda tem valores. Remova esses itens antes de desmarcá-la."
    case registered = "Já existe uma conta com esse e-mail. Entre com sua senha."
    case signupDisabled = "O cadastro está desativado neste servidor."
    case signup = "Confira seu nome, e-mail e senha."
    case transfer = "Seus dados continuam neste iPhone. Entre na conta para tentar a transferência novamente."
    case login = "Confira seu e-mail e senha."
    case expired = "Sua sessão expirou. Entre novamente."
    case conflict = "Os dados mudaram. Atualize antes de editar de novo."
    case refused = "O servidor não aceitou a operação. Confira os dados."
    var errorDescription: String? { rawValue }
}


struct Credentials: Codable, Equatable {
    let owner: UUID
    var token: String
    var onboarded: Bool?
    var name: String?
    var email: String?
}

private struct Identity: Decodable {
    struct User: Decodable {
        let id: UUID
        let name: String?
        let email: String?
        let onboarded: Bool?
    }
    struct LoginSession: Decodable { let token: String? }
    let session: LoginSession?
    let user: User
    let token: String?
}

private struct Rejection: Error {
    let status: Int
    let current: Data?
}

@MainActor @Observable
final class Store {
    enum ImportStrategy: String { case merge, local, account }
    private var pendingLogin: Credentials?
    private(set) var choosingImport = false
    private(set) var needsRecovery = false
    private var session: Credentials?
    private var usesKeychain = false
    private var revoking = false
    private let client: URLSession
    private let directory: URL
    private let preferences: UserDefaults
    private let saveSession: (Credentials?) throws -> Void
    private(set) var local: Bool

    static let preview = Bundle.main.bundleIdentifier == "ninja.roz.maimoni.preview"

    convenience init() {
        self.init(session: Self.preview ? nil : Session.read(), client: URLSession(configuration: .ephemeral),
                  directory: .applicationSupportDirectory, preferences: .standard, save: Session.save)
        usesKeychain = !Self.preview
    }

    init(session: Credentials?, client: URLSession, directory: URL, preferences: UserDefaults = .standard,
         save: @escaping (Credentials?) throws -> Void = { _ in }) {
        saveSession = save
        self.session = session
        self.client = client
        self.directory = directory
        self.preferences = preferences
        if preferences.string(forKey: "appearance") == nil, let theme = preferences.string(forKey: "flutter.theme") {
            preferences.set(theme, forKey: "appearance")
        }
        let native = FileManager.default.fileExists(atPath: directory.appending(path: "local.json").path)
        let previous = FlutterImport.file(in: directory, owner: nil)
        let chosen = preferences.object(forKey: "local") as? Bool
        let legacy = preferences.object(forKey: "flutter.local_mode") as? Bool
        let restored = native || (previous != nil && legacy != false && !preferences.bool(forKey: "imported.local"))
        local = session == nil && (chosen ?? restored)
    }

    private(set) var cache = Cache()
    private(set) var loaded = false
    private(set) var busy = false
    private(set) var offline = false
    private(set) var staleRates = false
    private var onlineWrite = false
    private var rateFailures: [String: Date] = [:]
    private var worker: Task<Void, Never>?
    var error: String?
    var date = Date.now
    var showingCompletion = false
    var firstSpend = false
    var removed: (monthID: String, spend: Spend)?
    var email: String? { session?.email }
    var name: String? { session?.name }
    var firstName: String? {
        guard let name = session?.name?.split(separator: " ").first, !name.contains("@") else { return nil }
        return String(name)
    }
    var needsSetup: Bool {
        if showingCompletion { return true }
        if local { return !(cache.onboarded ?? !ledger.currencies.isEmpty) }
        return session?.onboarded == false
    }
    var signedIn: Bool { local || session != nil }
    var ledger: Ledger { cache.ledger }
    var rates: [String: [String: Double]] { cache.rates }

    private var file: URL {
        get throws {
            let name: String
            if local { name = "local" }
            else if let session { name = session.owner.uuidString }
            else { throw Failure.expired }
            return directory.appending(path: name + ".json")
        }
    }

    private func commit(_ update: (inout Cache) throws -> Void) throws {
        var next = cache
        try update(&next)
        try next.write(to: file)
        cache = next
    }

    func budget(_ month: Month) -> Budget {
        Budget(month, rates: rates[month.mainCurrency] ?? [:], on: date)
    }

    @discardableResult
    func run(_ action: () async throws -> Void) async -> Bool {
        guard !busy else { return false }
        busy = true
        defer { busy = false }
        do {
            try await action()
            return true
        } catch {
            if !Task.isCancelled { self.error = error.localizedDescription }
            return false
        }
    }

    private func request(_ path: String, method: String = "GET", body: [String: Any]? = nil,
                         queued: Bool = false, cookie: String? = nil, bearer: String? = nil) async throws -> Data {
        let owner = session?.owner
        var request = URLRequest(url: URL(string: "https://maimoni.roz.ninja/api/" + path)!)
        request.httpMethod = method
        request.timeoutInterval = 20
        request.httpShouldHandleCookies = false
        request.cachePolicy = .reloadIgnoringLocalCacheData
        if let token = bearer ?? session?.token { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        if let cookie {
            request.setValue(cookie, forHTTPHeaderField: "Cookie")
            request.setValue("https://maimoni.roz.ninja", forHTTPHeaderField: "Origin")
        }
        if let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await client.data(for: request)
        try Task.checkCancellation()
        guard owner == session?.owner else { throw CancellationError() }
        guard let http = response as? HTTPURLResponse else { throw Failure.refused }
        if http.statusCode == 429 { throw Failure.throttled }
        if path == "auth/sign-up/email", !(200...299).contains(http.statusCode) {
            switch (try? Edit.fields(data))?["code"] as? String {
            case "USER_ALREADY_EXISTS_USE_ANOTHER_EMAIL": throw Failure.registered
            case "EMAIL_PASSWORD_SIGN_UP_DISABLED": throw Failure.signupDisabled
            default: throw Failure.signup
            }
        }
        if path == "auth/sign-in/social", !(200...299).contains(http.statusCode) {
            let failure = try? Edit.fields(data)
            if failure?["code"] as? String == "OAUTH_LINK_ERROR", failure?["message"] as? String == "signup disabled" {
                throw Failure.noAccount
            }
            throw Failure.social
        }
        if http.statusCode == 401 {
            guard session != nil else { throw Failure.login }
            try reset()
            throw Failure.expired
        }
        if queued && [400, 403, 404, 409, 422].contains(http.statusCode) {
            let current = (try? Edit.fields(data))?["current"] as? [String: Any]
            throw Rejection(status: http.statusCode, current: try current.map { try JSONSerialization.data(withJSONObject: $0) })
        }
        if http.statusCode == 409 { throw Failure.conflict }
        guard (200...299).contains(http.statusCode) else { throw Failure.refused }
        let renewed = http.value(forHTTPHeaderField: "set-auth-token")
        if path == "auth/sign-up/email" || path == "auth/sign-in/email" || path == "auth/sign-in/social" || path == "auth/passkey/verify-authentication" {
            let login = try JSONDecoder().decode(Identity.self, from: data)
            guard let token = renewed ?? login.token ?? login.session?.token, !token.isEmpty else { throw Failure.login }
            let credentials = Credentials(owner: login.user.id, token: token,
                                          onboarded: login.user.onboarded ?? true, name: login.user.name, email: login.user.email)
            if local {
                pendingLogin = credentials
                try await transfer()
            } else {
                try saveSession(credentials)
                session = credentials
                try await load()
            }
        } else if var current = session {
            if path == "auth/get-session" {
                guard let user = try JSONDecoder().decode(Identity?.self, from: data)?.user, user.id == owner else {
                    try reset()
                    throw Failure.expired
                }
                current.onboarded = user.onboarded ?? true
                current.name = user.name
                current.email = user.email
            }
            if let renewed, !renewed.isEmpty { current.token = renewed }
            if current != session {
                try saveSession(current)
                session = current
            }
        }
        return data
    }

    func resetPassword(_ email: String) async throws {
        _ = try await request("password-reset", method: "POST", body: ["email": email])
    }

    func passkeyOptions() async throws -> (String, Data, String) {
        let url = URL(string: "https://maimoni.roz.ninja/api/auth/passkey/generate-authenticate-options")!
        var options = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        options.httpShouldHandleCookies = false
        let (data, response) = try await client.data(for: options)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              let headers = http.allHeaderFields as? [String: String],
              let fields = try? Edit.fields(data), let challenge = fields["challenge"] as? String,
              let rp = fields["rpId"] as? String, rp == url.host else { throw Failure.social }
        let cookie = HTTPCookie.requestHeaderFields(with: HTTPCookie.cookies(withResponseHeaderFields: headers, for: url))
        let base64 = challenge.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        let padding = String(repeating: "=", count: (4 - base64.count % 4) % 4)
        guard let bytes = Data(base64Encoded: base64 + padding), !bytes.isEmpty,
              let value = cookie["Cookie"], !value.isEmpty else { throw Failure.social }
        return (rp, bytes, value)
    }

    func login(assertion: [String: Any], cookie: String) async throws {
        _ = try await request("auth/passkey/verify-authentication", method: "POST",
                              body: ["response": assertion], cookie: cookie)
    }

    func providers() async throws -> [String] {
        try JSONDecoder().decode([String].self, from: await request("sign-in-providers"))
    }

    func login(provider: String, token: String, nonce: String? = nil) async throws {
        var identity = ["token": token]
        identity["nonce"] = nonce
        _ = try await request("auth/sign-in/social", method: "POST", body: ["provider": provider, "idToken": identity])
    }

    func login(email: String, password: String, name: String? = nil) async throws {
        var body = ["email": email, "password": password]
        body["name"] = name
        _ = try await request(name == nil ? "auth/sign-in/email" : "auth/sign-up/email", method: "POST", body: body)
    }

    func exportBeforeReplacing(_ strategy: ImportStrategy) async throws -> Data {
        guard let pendingLogin else { throw Failure.expired }
        if strategy == .local {
            let data = try await request("data/export", bearer: pendingLogin.token)
            _ = try Ledger.imported(data)
            return data
        }
        return try ledger.exported()
    }

    func cancelImport() {
        guard let token = pendingLogin?.token else { return }
        pendingLogin = nil
        choosingImport = false
        needsRecovery = false
        Task { _ = try? await request("sessions/current", method: "DELETE", bearer: token) }
    }

    func recoverAccount() throws {
        guard needsRecovery, let credentials = pendingLogin else { throw Failure.expired }
        let account = try Cache.read(from: directory.appending(path: credentials.owner.uuidString + ".json"))
        try activate(credentials, account: account)
    }

    private func activate(_ credentials: Credentials, account: Cache) throws {
        try saveSession(credentials)
        worker?.cancel()
        worker = nil
        preferences.set(false, forKey: "local")
        pendingLogin = nil
        choosingImport = false
        needsRecovery = false
        session = credentials
        local = false
        cache = account
        removed = nil
        rateFailures = [:]
        sync()
    }

    func transfer(_ strategy: ImportStrategy? = nil) async throws {
        guard local, var credentials = pendingLogin else { throw Failure.expired }
        do {
            let target = directory.appending(path: credentials.owner.uuidString + ".json")
            var account = try savedCache(at: target, owner: credentials.owner) ?? Cache()
            guard account.pending.isEmpty, account.conflicts.isEmpty else {
                needsRecovery = true
                return
            }
            let path = "data/import" + (strategy.map { "?strategy=" + $0.rawValue } ?? "")
            let data: Data
            do {
                data = try await request(path, method: "POST", body: Edit.fields(ledger.exported()), bearer: credentials.token)
            } catch Failure.conflict where strategy == nil {
                choosingImport = true
                return
            }
            struct Owner: Decodable { let userId: UUID }
            guard try JSONDecoder().decode(Owner.self, from: data).userId == credentials.owner else { throw Failure.session }
            account.ledger = try JSONDecoder().decode(Ledger.self, from: data)
            try account.write(to: target)
            credentials.onboarded = true
            try activate(credentials, account: account)
            try? FileManager.default.removeItem(at: directory.appending(path: "local.json"))
        } catch {
            cancelImport()
            throw Failure.transfer
        }
    }

    func useLocal() async throws {
        local = true
        preferences.set(true, forKey: "local")
        try await load()
    }

    func setBackup(_ enabled: Bool) throws {
        guard local else { throw Failure.refused }
        try commit { $0.backup = enabled }
    }

    func importLocal(_ ledger: Ledger, backup: Bool) async throws {
        worker?.cancel()
        worker = nil
        let fresh = Cache(onboarded: true, backup: backup, ledger: ledger)
        try fresh.write(to: directory.appending(path: "local.json"))
        removed = nil
        rateFailures = [:]
        try await useLocal()
    }

    func finishSetup(month: Month?) async throws {
        if let month, ledger.month(at: month.start) == nil {
            try await create(month, previous: false)
        }
        if local {
            try commit { $0.onboarded = true }
        } else {
            onlineWrite = true
            defer { onlineWrite = false }
            await worker?.value
            guard session != nil else { throw Failure.expired }
            try await drain()
            _ = try await request("auth/update-user", method: "POST", body: ["onboarded": true])
            guard var current = session else { throw Failure.expired }
            current.onboarded = true
            try saveSession(current)
            session = current
        }
        showingCompletion = true
    }

    func abandonSetup() async throws {
        guard local, needsSetup, !showingCompletion else { return }
        try commit { $0 = Cache() }
        try await logout()
    }

    func logout(discard: Bool = false) async throws {
        worker?.cancel()
        if discard, !local { try FileManager.default.removeItem(at: file) }
        if let token = session?.token {
            if usesKeychain {
                try Session.setPending(Session.pending + [token])
            } else {
                _ = try? await request("sessions/current", method: "DELETE")
            }
        }
        try reset()
        await retrySignouts()
    }

    func retrySignouts() async {
        guard usesKeychain, !revoking else { return }
        revoking = true
        defer { revoking = false }
        for token in Session.pending where token != session?.token {
            var request = URLRequest(url: URL(string: "https://maimoni.roz.ninja/api/sessions/current")!)
            request.httpMethod = "DELETE"
            request.httpShouldHandleCookies = false
            request.timeoutInterval = 8
            request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
            if let response = try? await client.data(for: request).1 as? HTTPURLResponse,
               [204, 401, 404].contains(response.statusCode) {
                try? Session.setPending(Session.pending.filter { $0 != token })
            }
        }
    }

    private func reset() throws {
        worker?.cancel()
        worker = nil
        try saveSession(nil)
        session = nil
        local = false
        preferences.set(false, forKey: "local")
        loaded = false
        firstSpend = false
        removed = nil
        showingCompletion = false
        cache = Cache()
        offline = false
        staleRates = false
        rateFailures = [:]
    }

    private func savedCache(at target: URL, owner: UUID?) throws -> Cache? {
        let key = "imported." + (owner?.uuidString ?? "local")
        if FileManager.default.fileExists(atPath: target.path) {
            let existing = try Cache.read(from: target)
            preferences.set(true, forKey: key)
            return existing
        }
        guard !preferences.bool(forKey: key), let source = FlutterImport.file(in: directory, owner: owner),
              let restored = try FlutterImport.read(source, owner: owner) else { return nil }
        try restored.write(to: target)
        preferences.set(true, forKey: key)
        return restored
    }

    func load() async throws {
        date = .now
        guard signedIn else { return }
        if let saved = try savedCache(at: file, owner: session?.owner) {
            cache = saved
        } else if !local {
            try await pull()
            if let session { preferences.set(true, forKey: "imported." + session.owner.uuidString) }
        } else { cache = Cache() }
        if local { preferences.set(true, forKey: "local") }
        if local && cache.onboarded == nil { cache.onboarded = !ledger.currencies.isEmpty }
        loaded = true
        sync()
    }

    func refresh() async {
        sync()
        await worker?.value
    }

    func retryIfNeeded() {
        if offline || staleRates || !cache.pending.isEmpty { sync() }
    }

    func sync() {
        guard loaded, !onlineWrite, worker == nil else { return }
        worker = Task {
            defer { if !Task.isCancelled { worker = nil } }
            do {
                if !local {
                    _ = try await request("auth/get-session")
                    try await drain()
                    try await pull()
                }
                offline = false
                try await refreshRates()
                while !cache.pending.isEmpty {
                    try await drain()
                    try await pull()
                }
            } catch {
                if error as? Failure == .expired { self.error = error.localizedDescription }
                else if !Task.isCancelled { offline = true }
            }
        }
    }

    private func pull() async throws {
        struct Owner: Decodable { let userId: UUID }
        let data = try await request("sync/snapshot")
        guard try JSONDecoder().decode(Owner.self, from: data).userId == session?.owner else { throw Failure.session }
        // A write can arrive during the fetch. It already has a durable local copy.
        guard cache.pending.isEmpty else { return }
        let snapshot = try JSONDecoder().decode(Ledger.self, from: data)
        try commit { state in
            state.ledger = snapshot
            for i in state.conflicts.indices where state.conflicts[i].current != nil {
                let id = state.conflicts[i].id
                if let row = snapshot.record(id) {
                    var values = row.fields
                    values["version"] = row.version
                    state.conflicts[i].current = try JSONSerialization.data(withJSONObject: values)
                } else { state.conflicts[i].current = nil }
            }
        }
    }

    private func drain() async throws {
        while let edit = cache.pending.first {
            let payload = try edit.request()
            do {
                let data = try await request(payload.path, method: edit.method, body: payload.body, queued: true)
                let result = data.isEmpty ? [:] : try Edit.fields(data)
                let record = result["month"] as? [String: Any] ?? result
                try commit { $0.accept(edit, version: record["version"] as? Int) }
            } catch let rejection as Rejection {
                try commit { state in
                    if rejection.status == 404 && edit.method == "DELETE" { state.accept(edit, version: nil) }
                    else { try state.reject(edit, current: rejection.current) }
                }
            }
        }
    }

    func resolve(_ conflict: Conflict, keepMine: Bool) throws {
        try commit { state in
            if keepMine {
                guard conflict.current != nil, let row = state.ledger.record(conflict.id),
                      let version = row.version else { throw Failure.conflict }
                let original = conflict.edit
                let merged = try row.fields.merging(original.changes()) { _, new in new }
                let edit = try Edit(record: original.record, path: original.path, method: original.method,
                                    version: version, before: row.fields, after: merged)
                if try edit.method == "DELETE" || !edit.changes().isEmpty {
                    try state.ledger.apply(merged, to: edit)
                    state.pending.append(edit)
                }
            }
            state.conflicts.removeAll { $0.id == conflict.id }
        }
        sync()
    }

    private func refreshRates() async throws {
        struct Quote: Decodable {
            let rates: [String: Double]
            let stale: Bool?
            let source: String?
            let fetchedAt: String?
        }
        guard ledger.currencies.count > 1 else { staleRates = false; return }
        let bases = Set(ledger.months.map(\.mainCurrency) + [ledger.main])
        var stale = false
        for base in bases {
            let quotes = Currency.codes.filter { $0 != base }
            do {
                var source = "Frankfurter"
                let quote: Quote
                if local {
                    if let stamp = cache.fetchedAt?[base], stamp.prefix(10) == Date.now.ISO8601Format().prefix(10),
                       let saved = rates[base], quotes.allSatisfy({ (saved[$0] ?? 0) > 0 }) { continue }
                    if let failed = rateFailures[base], Date.now.timeIntervalSince(failed) < 300 {
                        stale = true
                        continue
                    }
                    func fetch(_ url: URL) async throws -> Quote {
                        let (data, response) = try await client.data(for: URLRequest(url: url, timeoutInterval: 5))
                        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Failure.refused }
                        let result = try JSONDecoder().decode(Quote.self, from: data)
                        guard quotes.allSatisfy({ (result.rates[$0] ?? 0) > 0 }) else { throw Failure.refused }
                        return result
                    }
                    do {
                        let url = URL(string: "https://api.frankfurter.dev/v1/latest?base=" + base + "&symbols=" + quotes.joined(separator: ","))!
                        quote = try await fetch(url)
                    } catch {
                        try Task.checkCancellation()
                        source = "ExchangeRate-API"
                        let url = URL(string: "https://open.er-api.com/v6/latest/" + base)!
                        quote = try await fetch(url)
                    }
                } else {
                    quote = try JSONDecoder().decode(Quote.self, from: await request("rates/live?base=" + base))
                }
                try Task.checkCancellation()
                try commit {
                    $0.rates[base] = quote.rates
                    $0.sources = ($0.sources ?? [:]).merging([base: quote.source ?? source]) { _, new in new }
                    $0.fetchedAt = ($0.fetchedAt ?? [:]).merging([base: quote.fetchedAt ?? Date.now.ISO8601Format()]) { _, new in new }
                }
                rateFailures[base] = nil
                if quote.stale == true { stale = true }
            } catch {
                try Task.checkCancellation()
                if local { rateFailures[base] = .now }
                stale = true
            }
        }
        staleRates = stale
    }

    // As in the mobile client, account currency changes and month seeding need the server.
    private func online(_ path: String, _ method: String, _ body: [String: Any]? = nil,
                        edit: (inout Ledger) -> Void) async throws {
        if local {
            try commit { edit(&$0.ledger) }
        } else {
            onlineWrite = true
            defer { onlineWrite = false }
            await worker?.value
            guard session != nil else { throw Failure.expired }
            try await drain()
            _ = try await request(path, method: method, body: body)
            do { try await pull() }
            catch { self.error = "Alteração salva. Atualize para carregar os dados." }
        }
        sync()
    }

    private func enqueue(_ edit: Edit, update: (inout Ledger) -> Void) throws {
        try commit { state in
            update(&state.ledger)
            if !local { state.pending.append(edit) }
        }
        if !local { sync() }
    }

    func setCurrencies(_ values: [Currency]) async throws {
        guard let main = values.first(where: \.main) else { throw Failure.refused }
        let rows = values.map { ["currency": $0.currency, "enabled": $0.enabled] as [String: Any] }
        try await online("settings/currencies", "PUT", ["main": main.currency, "currencies": rows]) {
            $0.currencies = values
        }
    }

    func create(_ month: Month, previous: Bool) async throws {
        guard ledger.month(at: month.start) == nil else { throw Failure.conflict }
        try await online("months", "POST", [
            "year": month.year, "month": month.month, "mainCurrency": month.mainCurrency,
            "source": previous ? "previous" : "template"
        ]) { ledger in
            let new = ledger.create(month, copying: previous)
            ledger.months.append(new)
            ledger.months.sort { $0.start > $1.start }
        }
    }

    func moveDay(_ month: Month, to day: Int?) throws {
        guard let current = ledger.months.first(where: { $0.id == month.id }) else { throw Failure.conflict }
        try update(current) { $0.activeDay = day }
    }

    func update(_ month: Month, change: (inout Month) -> Void) throws {
        guard let i = ledger.months.firstIndex(where: { $0.id == month.id }) else { throw Failure.conflict }
        var next = ledger.months[i]
        let before = next.fields
        change(&next)
        let edit = try Edit(record: month.id, path: month.path, method: "PATCH", version: next.version,
                            before: before, after: next.fields)
        guard try !edit.changes().isEmpty else { return }
        try enqueue(edit) { $0.months[i] = next }
    }

    func delete(_ month: Month) async throws {
        try await online(month.path, "DELETE") { $0.months.removeAll { $0.id == month.id } }
    }

    func order(_ items: [Item], in month: Month?) async throws {
        let path = (month?.path ?? "template") + "/items/order"
        try await online(path, "PUT", ["ids": items.map(\.id)]) { ledger in
            if let month {
                if let i = ledger.months.firstIndex(where: { $0.id == month.id }) { ledger.months[i].items = items }
            } else { ledger.template = items }
        }
    }

    func promote(_ item: Item, in month: Month) async throws {
        try await online(month.path + "/items/" + item.id + "/promote", "POST") { ledger in
            guard let i = ledger.months.firstIndex(where: { $0.id == month.id }),
                  let j = ledger.months[i].items.firstIndex(where: { $0.id == item.id }) else { return }
            if let index = ledger.template.firstIndex(where: { $0.id == item.templateItemId }) {
                ledger.template[index].name = item.name
                ledger.template[index].currency = item.currency
                ledger.template[index].kind = item.kind
                ledger.template[index].amount = item.amount
                ledger.template[index].expression = item.expression
            } else {
                let copy = Item(name: item.name, currency: item.currency, kind: item.kind,
                                amount: item.amount, expression: item.expression, variable: false)
                ledger.template.append(copy)
                ledger.months[i].items[j].templateItemId = copy.id
            }
        }
    }

    func remove(_ spend: Spend, from month: Month) throws {
        try save(spend, in: month, deleting: true)
        removed = (month.id, spend)
    }

    func save(_ spend: Spend, in month: Month, deleting: Bool = false) throws {
        guard let index = ledger.months.firstIndex(where: { $0.id == month.id }) else { throw Failure.conflict }
        let previous = month.spends.first { $0.id == spend.id }
        let current = ledger.months[index].spends.first { $0.id == spend.id }
        guard (previous == nil) == (current == nil) else { throw Failure.conflict }
        let edit = try Edit(record: spend.id, path: month.path + "/spends" + (previous == nil ? "" : "/" + spend.id),
                            method: deleting ? "DELETE" : previous == nil ? "POST" : "PATCH",
                            version: previous?.version ?? current?.version,
                            before: previous?.fields ?? [:], after: spend.fields)
        if edit.method == "PATCH", try edit.changes().isEmpty { return }
        try enqueue(edit) { ledger in
            if deleting { ledger.months[index].spends.removeAll { $0.id == spend.id } }
            else if let j = ledger.months[index].spends.firstIndex(where: { $0.id == spend.id }) {
                ledger.months[index].spends[j] = spend
            } else { ledger.months[index].spends.append(spend) }
        }
    }

    func save(_ item: Item, in month: Month?, deleting: Bool = false) throws {
        let index = ledger.months.firstIndex { $0.id == month?.id }
        guard month == nil || index != nil else { throw Failure.conflict }
        var items = index.map { ledger.months[$0].items } ?? ledger.template
        let previous = items.first { $0.id == item.id }
        let path = (month?.path ?? "template") + "/items" + (previous == nil ? "" : "/" + item.id)
        var fields = item.fields(template: month == nil)
        if previous == nil { fields.removeValue(forKey: "needsReview") }
        let edit = try Edit(record: item.id, path: path, method: deleting ? "DELETE" : previous == nil ? "POST" : "PATCH",
                            version: item.version ?? previous?.version,
                            before: previous?.fields(template: month == nil) ?? [:], after: fields)
        if edit.method == "PATCH", try edit.changes().isEmpty { return }
        try enqueue(edit) { ledger in
            if deleting { items.removeAll { $0.id == item.id } }
            else if let i = items.firstIndex(where: { $0.id == item.id }) { items[i] = item }
            else { items.append(item) }
            if let index { ledger.months[index].items = items }
            else {
                ledger.template = items
                if deleting {
                    for i in ledger.months.indices {
                        for j in ledger.months[i].items.indices where ledger.months[i].items[j].templateItemId == item.id {
                            ledger.months[i].items[j].templateItemId = nil
                        }
                    }
                }
            }
        }
    }
}

struct DeviceSession: Decodable, Identifiable {
    let id: String
    let current: Bool
    let userAgent: String?
    let ipAddress: String?
    let createdAt: String
}

extension Store {
    func sessions() async throws -> [DeviceSession] {
        try JSONDecoder().decode([DeviceSession].self, from: await request("sessions"))
    }

    func revoke(_ device: DeviceSession?) async throws {
        guard device?.current != true else { throw Failure.refused }
        _ = try await request(device.map { "sessions/" + $0.id } ?? "sessions", method: "DELETE")
    }

    func canPurge() async -> Bool {
        if local { return true }
        return (try? Edit.fields(await request("flags"))["purge"] as? Bool) == true
    }

    func purge() async throws {
        guard cache.conflicts.isEmpty, cache.pending.isEmpty else { throw Failure.conflict }
        try await online("data", "DELETE") {
            $0.template = []
            $0.months = []
        }
    }

    func exportData() async throws -> Data {
        if local { return try ledger.exported() }
        await refresh()
        guard session != nil, cache.pending.isEmpty, cache.conflicts.isEmpty else { throw Failure.conflict }
        return try await request("data/export")
    }

    func switchToLocal(backup: Bool) async throws {
        let copy = try Ledger.imported(await exportData())
        try Cache(onboarded: true, backup: backup, ledger: copy).write(to: directory.appending(path: "local.json"))
        try await logout()
        try await useLocal()
    }
}
