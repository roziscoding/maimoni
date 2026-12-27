import Foundation
import SQLite3

enum FlutterImport {
    typealias Row = [String: Any]

    static func file(in directory: URL, owner: UUID?) -> URL? {
        let folders = owner == nil ? ["local", "local-nobackup"] : ["account"]
        return folders.map { directory.appending(path: $0 + "/maimoni.sqlite") }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    static func read(_ file: URL, owner: UUID?) throws -> Cache? {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(file.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { throw Failure.restore }
        return try restore(owner: owner, backup: file.deletingLastPathComponent().lastPathComponent == "local") { query in
            var statement: OpaquePointer?
            defer { sqlite3_finalize(statement) }
            guard sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK else { throw Failure.restore }
            var rows = [Row]()
            while true {
                switch sqlite3_step(statement) {
                case SQLITE_DONE: return rows
                case SQLITE_ROW:
                    var row = Row()
                    for i in 0..<sqlite3_column_count(statement) {
                        let key = String(cString: sqlite3_column_name(statement, i))
                        switch sqlite3_column_type(statement, i) {
                        case SQLITE_INTEGER: row[key] = sqlite3_column_int64(statement, i)
                        case SQLITE_FLOAT: row[key] = sqlite3_column_double(statement, i)
                        case SQLITE_TEXT: row[key] = String(cString: sqlite3_column_text(statement, i))
                        case SQLITE_NULL: row[key] = NSNull()
                        default: throw Failure.restore
                        }
                    }
                    rows.append(row)
                default: throw Failure.restore
                }
            }
        }
    }

    static func restore(owner: UUID?, backup: Bool, query: (String) throws -> [Row]) throws -> Cache? {
        let meta = try query("SELECT * FROM meta")
        func setting(_ key: String) -> String? {
            meta.first { $0["key"] as? String == key }?["value"] as? String
        }
        if let owner, setting("user_id").flatMap(UUID.init(uuidString:)) != owner { return nil }
        var versions = [String: Int]()
        if owner != nil {
            for row in try query("SELECT * FROM record_versions") {
                guard let id = row["record_id"] as? String, let version = row["version"] as? NSNumber else { throw Failure.restore }
                versions[id] = version.intValue
            }
        }
        func object(_ value: Any?) throws -> Row {
            guard let json = value as? String else { return [:] }
            return try Edit.fields(Data(json.utf8))
        }
        func decode<T: Decodable>(_ type: T.Type, _ row: Row) throws -> T {
            var fields = row
            for key in ["main", "enabled", "paid", "needs_review", "variable"] {
                if let flag = fields[key] as? NSNumber { fields[key] = flag.boolValue }
            }
            if let id = fields["id"] as? String { fields["version"] = versions[id] }
            if let rates = fields["locked_rates"] { fields["locked_rates"] = try object(rates) }
            let decoder = JSONDecoder()
            decoder.keyDecodingStrategy = .convertFromSnakeCase
            return try decoder.decode(type, from: JSONSerialization.data(withJSONObject: fields))
        }
        let currencies = try query("SELECT code AS currency, enabled, main FROM currencies ORDER BY main DESC, code")
        let template = try query("SELECT * FROM template_items ORDER BY position, created_at")
        let items = try query("SELECT * FROM month_items ORDER BY position, created_at")
        let spends = try query("SELECT * FROM daily_spends ORDER BY day, created_at")
        let byMonth = Dictionary(grouping: items) { $0["month_id"] as? String }
        let daily = Dictionary(grouping: spends) { $0["month_id"] as? String }
        let months = try query("SELECT * FROM months ORDER BY year DESC, month DESC").map { row in
            var month = try decode(Month.self, row.merging(["items": [], "spends": []]) { _, new in new })
            month.items = try (byMonth[month.id] ?? []).map { try decode(Item.self, $0) }
            month.spends = try (daily[month.id] ?? []).map { try decode(Spend.self, $0) }
            return month
        }
        let ledger = try Ledger(currencies: currencies.map { try decode(Currency.self, $0) },
                                template: template.map { try decode(Item.self, $0) }, months: months)
        var cache = Cache(onboarded: setting("onboarded") == "true", backup: backup, ledger: ledger,
                          sources: [:], fetchedAt: [:])
        for row in try query("SELECT * FROM stored_rates") {
            guard let base = row["base"] as? String else { throw Failure.restore }
            cache.rates[base] = try object(row["rates"]) as? [String: Double]
            cache.sources?[base] = row["source"] as? String
            cache.fetchedAt?[base] = row["fetched_at"] as? String
        }
        guard owner != nil else { return cache }
        func path(_ row: Row) throws -> String {
            if row["type"] as? String == "templateItem" { return "template/items" }
            guard let year = row["year"] as? NSNumber, let month = row["month"] as? NSNumber else { throw Failure.restore }
            let prefix = "months/\(year)/\(month)"
            switch row["type"] as? String {
            case "month": return prefix
            case "monthItem": return prefix + "/items"
            case "dailySpend": return prefix + "/spends"
            default: throw Failure.restore
            }
        }
        for row in try query("SELECT * FROM outbox ORDER BY seq") {
            guard let id = row["record_id"] as? String, let op = row["op"] as? String else { throw Failure.restore }
            let collection = try path(row)
            let target = row["type"] as? String == "month" ? collection : collection + "/" + id
            var base = try object(row["base"])
            let sent = try object(row["sent"])
            if op == "delete" {
                cache.pending.append(try Edit(record: id, path: target, method: "DELETE", version: versions[id],
                                              before: base, after: sent.isEmpty ? base : sent))
                continue
            }
            guard let local = ledger.record(id), op == "create" || op == "update" else { throw Failure.restore }
            var create = op == "create"
            for value in [sent, local.fields] where !value.isEmpty {
                var fields = value.filter { local.fields.keys.contains($0.key) }
                if create { fields.removeValue(forKey: "needsReview") }
                let edit = try Edit(record: id, path: create ? collection : target, method: create ? "POST" : "PATCH",
                                    version: versions[id], before: base, after: fields)
                if try !edit.changes().isEmpty { cache.pending.append(edit) }
                base = value
                create = false
            }
        }
        for row in try query("SELECT * FROM conflicts ORDER BY id") {
            guard let id = row["record_id"] as? String else { throw Failure.restore }
            let mine = try object(row["mine"])
            let lost = try object(row["lost"])
            var current = ledger.record(id)?.fields ?? [:]
            current["version"] = versions[id]
            let kind = row["kind"] as? String
            let target = try path(row) + (row["type"] as? String == "month" ? "" : "/" + id)
            let edit = try Edit(record: id, path: target, method: kind == "deleted" ? "DELETE" : "PATCH",
                                version: versions[id], before: current, after: lost.isEmpty ? mine : current.merging(lost) { _, new in new })
            let data = kind == "rejected" || current.isEmpty ? nil : try JSONSerialization.data(withJSONObject: current)
            cache.conflicts.append(Conflict(edit: edit, current: data))
        }
        return cache
    }
}
