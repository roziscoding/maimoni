import Foundation

// One atomic file per account. The visible edits and the requests that deliver them
// must survive a relaunch together, including a reply lost after the server wrote.
struct Cache: Codable {
    var onboarded: Bool?
    var backup: Bool?
    var ledger = Ledger()
    var rates: [String: [String: Double]] = [:]
    var sources: [String: String]?
    var fetchedAt: [String: String]?
    var pending: [Edit] = []
    var conflicts: [Conflict] = []

    static func read(from file: URL) throws -> Cache {
        guard FileManager.default.fileExists(atPath: file.path) else { return Cache() }
        return try JSONDecoder().decode(Cache.self, from: Data(contentsOf: file))
    }

    func write(to file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        var options: Data.WritingOptions = .atomic
        #if os(iOS)
        options.insert(.completeFileProtection)
        #endif
        try JSONEncoder().encode(self).write(to: file, options: options)
        #if os(iOS)
        var url = file
        var values = URLResourceValues()
        values.isExcludedFromBackup = backup != true
        try url.setResourceValues(values)
        #endif
    }

    mutating func accept(_ edit: Edit, version: Int?) {
        pending.removeFirst()
        guard let version else { return }
        if let index = pending.firstIndex(where: { $0.record == edit.record }) {
            pending[index].version = version
        }
        if let i = ledger.template.firstIndex(where: { $0.id == edit.record }) {
            ledger.template[i].version = version
        }
        for i in ledger.months.indices {
            if ledger.months[i].id == edit.record { ledger.months[i].version = version }
            if let j = ledger.months[i].items.firstIndex(where: { $0.id == edit.record }) {
                ledger.months[i].items[j].version = version
            }
            if let j = ledger.months[i].spends.firstIndex(where: { $0.id == edit.record }) {
                ledger.months[i].spends[j].version = version
            }
        }
    }

    mutating func reject(_ edit: Edit, current: Data?) throws {
        var last = pending.last(where: { $0.record == edit.record }) ?? edit
        last.before = edit.before
        if edit.method == "PATCH", last.method == "PATCH", let current {
            let theirs = try Edit.fields(current)
            if let version = theirs["version"] as? Int, version != edit.version {
                var base = try Edit.fields(edit.before)
                let sent = try edit.changes()
                // The first write may have succeeded before the connection was lost.
                for group in Edit.groups(sent) where group.allSatisfy({ Edit.equal(sent[$0], theirs[$0]) }) {
                    for key in group { base[key] = sent[key] }
                }
                last.before = try JSONSerialization.data(withJSONObject: base)
                let mine = try last.changes()
                var retry = [String: Any]()
                var lost = [String: Any]()
                for group in Edit.groups(mine) {
                    if group.allSatisfy({ Edit.equal(mine[$0], theirs[$0]) }) { continue }
                    let independent = group.allSatisfy { Edit.equal(base[$0], theirs[$0]) }
                    for key in group {
                        if independent { retry[key] = mine[key] }
                        else { lost[key] = mine[key] }
                    }
                }
                pending.removeAll { $0.record == edit.record }
                let merged = theirs.merging(retry) { _, new in new }
                try ledger.apply(merged, to: edit)
                if !retry.isEmpty {
                    pending.insert(try Edit(record: edit.record, path: edit.path, method: "PATCH",
                                            version: version, before: theirs, after: merged), at: 0)
                }
                if !lost.isEmpty {
                    if let prior = conflicts.first(where: { $0.id == edit.record && $0.edit.method == "PATCH" }) {
                        lost = try prior.edit.changes().merging(lost) { _, new in new }
                    }
                    conflicts.removeAll { $0.id == edit.record }
                    let rejected = try Edit(record: edit.record, path: edit.path, method: "PATCH", version: version,
                                            before: merged, after: merged.merging(lost) { _, new in new })
                    conflicts.append(Conflict(edit: rejected, current: try JSONSerialization.data(withJSONObject: merged)))
                }
                return
            }
        }
        pending.removeAll { $0.record == edit.record }
        conflicts.removeAll { $0.edit.record == edit.record }
        conflicts.append(Conflict(edit: last, current: current))
    }
}

struct Conflict: Codable, Identifiable {
    var edit: Edit
    var current: Data?
    var id: String { edit.record }
    var version: Int? {
        guard let current else { return nil }
        return (try? Edit.fields(current))?["version"] as? Int
    }
}

struct Edit: Codable {
    let record: String
    let path: String
    let method: String
    var version: Int?
    var before: Data
    let after: Data

    init(record: String, path: String, method: String, version: Int?,
         before: [String: Any], after: [String: Any]) throws {
        self.record = record
        self.path = path
        self.method = method
        self.version = version
        self.before = try JSONSerialization.data(withJSONObject: before)
        self.after = try JSONSerialization.data(withJSONObject: after)
    }

    static func fields(_ data: Data) throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
    }

    static func equal(_ a: Any?, _ b: Any?) -> Bool {
        (a as? NSObject ?? NSNull()).isEqual(b ?? NSNull())
    }

    static func groups(_ fields: [String: Any]) -> [[String]] {
        var groups = fields.keys.filter { $0 != "amount" && $0 != "expression" }.map { [$0] }
        if fields["amount"] != nil || fields["expression"] != nil { groups.append(["amount", "expression"]) }
        return groups
    }

    func changes() throws -> [String: Any] {
        let mine = try Self.fields(after)
        if method == "POST" { return mine }
        let original = try Self.fields(before)
        var changed = mine.filter { !Self.equal(original[$0.key], $0.value) }
        if changed["amount"] != nil || changed["expression"] != nil {
            changed["amount"] = mine["amount"]
            changed["expression"] = mine["expression"] ?? NSNull()
        }
        return changed
    }

    func request() throws -> (path: String, body: [String: Any]?) {
        if method == "POST" {
            var body = try changes()
            body["id"] = record
            return (path, body)
        }
        if method == "DELETE" {
            return (path + (version.map { "?version=\($0)" } ?? ""), nil)
        }
        guard let version else { throw CocoaError(.coderValueNotFound) }
        var body = try changes()
        body["version"] = version
        if path.hasPrefix("months/") && path.split(separator: "/").count == 3 { body["id"] = record }
        if body["amount"] != nil, let review = try Self.fields(after)["needsReview"] {
            body["needsReview"] = review
        }
        return (path, body)
    }
}

extension Item {
    func fields(template: Bool) -> [String: Any] {
        var fields: [String: Any] = ["name": name, "currency": currency, "kind": kind,
                                     "amount": amount as Any, "expression": expression as Any]
        if template { fields["variable"] = variable ?? false }
        else {
            fields["paid"] = paid ?? false
            fields["needsReview"] = needsReview ?? false
        }
        return fields
    }
}

extension Spend {
    var fields: [String: Any] {
        ["day": day, "amount": amount, "currency": currency, "note": note as Any, "expression": expression as Any]
    }
}

extension Ledger {
    func record(_ id: String) -> (fields: [String: Any], version: Int?)? {
        if let item = template.first(where: { $0.id == id }) { return (item.fields(template: true), item.version) }
        for month in months {
            if month.id == id { return (month.fields, month.version) }
            if let item = month.items.first(where: { $0.id == id }) { return (item.fields(template: false), item.version) }
            if let spend = month.spends.first(where: { $0.id == id }) { return (spend.fields, spend.version) }
        }
        return nil
    }

    mutating func apply(_ values: [String: Any], to edit: Edit) throws {
        let id = edit.record
        func update<T: Codable>(_ record: inout T) throws {
            var row = try Edit.fields(JSONEncoder().encode(record))
            for (key, value) in values where key != "items" && key != "spends" { row[key] = value }
            record = try JSONDecoder().decode(T.self, from: JSONSerialization.data(withJSONObject: row))
        }
        if let i = template.firstIndex(where: { $0.id == id }) {
            if edit.method == "DELETE" {
                template.remove(at: i)
                for m in months.indices {
                    for j in months[m].items.indices where months[m].items[j].templateItemId == id {
                        months[m].items[j].templateItemId = nil
                    }
                }
            } else { try update(&template[i]) }
            return
        }
        for i in months.indices {
            if months[i].id == id { try update(&months[i]); return }
            if let j = months[i].items.firstIndex(where: { $0.id == id }) {
                if edit.method == "DELETE" { months[i].items.remove(at: j) }
                else { try update(&months[i].items[j]) }
                return
            }
            if let j = months[i].spends.firstIndex(where: { $0.id == id }) {
                if edit.method == "DELETE" { months[i].spends.remove(at: j) }
                else { try update(&months[i].spends[j]) }
                return
            }
        }
    }
}
