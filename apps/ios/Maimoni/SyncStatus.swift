import SwiftUI

struct SyncStatus: View {
    @Environment(Store.self) private var store
    @State private var reviewing = false

    var body: some View {
        if let removed = store.removed, let month = store.ledger.months.first(where: { $0.id == removed.monthID }) {
            HStack {
                Text("Lançamento excluído")
                Spacer()
                Button("Desfazer") {
                    var copy = removed.spend
                    copy.id = UUID().uuidString.lowercased()
                    copy.version = nil
                    do {
                        try store.save(copy, in: month)
                        store.removed = nil
                    } catch { store.error = error.localizedDescription }
                }
            }.padding().glassEffect()
            .task(id: removed.spend.id) {
                do { try await Task.sleep(for: .seconds(7)) } catch { return }
                store.removed = nil
            }
        } else if !store.cache.conflicts.isEmpty {
            Button {
                reviewing = true
            } label: {
                Label("Revisar alterações (\(store.cache.conflicts.count))", systemImage: "exclamationmark.arrow.triangle.2.circlepath")
                    .font(.subheadline.weight(.medium)).padding(8)
            }
            .sheet(isPresented: $reviewing) { Review() }
        } else if store.offline || store.staleRates || !store.cache.pending.isEmpty {
            Button { store.sync() } label: {
                Label(status, systemImage: store.offline ? "icloud.slash" : "arrow.triangle.2.circlepath")
                    .font(.caption.weight(.medium)).padding(8)
            }
            .accessibilityHint("Tentar sincronizar agora")
        }
    }

    private var status: String {
        if !store.cache.pending.isEmpty {
            return "Salvo no iPhone · \(store.cache.pending.count) por enviar"
        }
        return store.offline ? "Sem sincronização · Dados do iPhone" : "Cotações desatualizadas"
    }
}

struct Review: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(store.cache.conflicts) { conflict in
                let mine = conflict.edit
                Section {
                    if mine.method == "PATCH", let current = conflict.current {
                        let changes = (try? mine.changes()) ?? [:]
                        let theirs = (try? Edit.fields(current)) ?? [:]
                        let local = (try? Edit.fields(mine.after)) ?? [:]
                        Text("Estes campos mudaram nos dois dispositivos. As outras alterações foram preservadas.")
                            .font(.subheadline).foregroundStyle(.secondary)
                        ForEach(changes.keys.filter { $0 != "expression" }.sorted(), id: \.self) { key in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(labels[key] ?? key).font(.headline)
                                LabeledContent("Na conta", value: value(key, theirs))
                                LabeledContent("Neste iPhone", value: value(key, local))
                            }.textSelection(.enabled)
                        }
                    } else {
                        LabeledContent("Neste iPhone", value: mine.method == "DELETE" ? "Excluir" : summary(mine.after))
                            .textSelection(.enabled)
                        LabeledContent("Na conta", value: conflict.current.map(summary) ?? "Alteração recusada ou item removido")
                    }
                    if conflict.version != nil {
                        Button(mine.method == "DELETE" ? "Confirmar exclusão" : "Usar minha alteração") {
                            resolve(conflict, keepMine: true)
                        }
                    }
                    Button("Descartar minha alteração", role: .destructive) { resolve(conflict, keepMine: false) }
                } header: {
                    let parts = mine.path.split(separator: "/")
                    if parts.first == "template" { Text("Modelo") }
                    else if parts.count >= 3 { Text("\(parts[2])/\(parts[1])") }
                }
            }
            .navigationTitle("Revisar alterações")
            .toolbar { Button("Concluir") { dismiss() } }
            .storeErrors()
        }
    }

    private func resolve(_ conflict: Conflict, keepMine: Bool) {
        Task {
            await store.run { try store.resolve(conflict, keepMine: keepMine) }
            if store.cache.conflicts.isEmpty { dismiss() }
        }
    }

    private let labels = ["name": "Nome", "currency": "Moeda", "kind": "Tipo", "amount": "Valor",
                          "day": "Dia", "note": "Nota", "activeDay": "Dia aberto", "lockedRates": "Cotações fixadas",
                          "paid": "Pago", "variable": "Variável", "needsReview": "Revisar valor"]

    private func value(_ key: String, _ row: [String: Any]) -> String {
        if key == "amount" {
            let amount = money(row[key] as? Double, row["currency"] as? String ?? store.ledger.main)
            return amount + ((row["expression"] as? String).map { " (\($0))" } ?? "")
        }
        if key == "kind" { return row[key] as? String == "income" ? "Entrada" : "Conta" }
        if let rates = row[key] as? [String: Double] {
            return rates.isEmpty ? "Nenhuma" : rates.keys.sorted().map { "\($0) \(rates[$0]!.formatted())" }.joined(separator: ", ")
        }
        if ["paid", "variable", "needsReview"].contains(key) { return row[key] as? Bool == true ? "Sim" : "Não" }
        if let day = row[key] as? Int { return String(day) }
        return row[key] as? String ?? "—"
    }

    private func summary(_ data: Data) -> String {
        guard let values = try? Edit.fields(data) else { return "—" }
        if values.keys.contains("activeDay") {
            var details = [(values["activeDay"] as? Int).map { "Dia \($0)" } ?? "Dia atual"]
            if let note = values["note"] as? String { details.append(note) }
            if let rates = values["lockedRates"] as? [String: Double] {
                for code in rates.keys.sorted() { details.append("\(code) \(rates[code]!.formatted())") }
            }
            return details.joined(separator: " · ")
        }
        var parts = [String]()
        if let name = (values["name"] ?? values["note"]) as? String { parts.append(name) }
        if let day = values["day"] as? Int { parts.append("Dia \(day)") }
        if let code = values["currency"] as? String {
            parts.append(money(values["amount"] as? Double, code))
        }
        if let paid = values["paid"] as? Bool { parts.append(paid ? "Pago" : "Pendente") }
        if let variable = values["variable"] as? Bool { parts.append(variable ? "Variável" : "Fixo") }
        return parts.joined(separator: " · ")
    }
}
