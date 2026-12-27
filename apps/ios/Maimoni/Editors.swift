import SwiftUI

private struct Editor<Content: View>: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var confirming = false
    let title: String
    let valid: Bool
    let existing: Bool
    let save: (Bool) async throws -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        NavigationStack {
            Form {
                content()
                if existing {
                    Button("Excluir", role: .destructive) { confirming = true }
                        .confirmationDialog("Excluir este registro?", isPresented: $confirming, titleVisibility: .visible) {
                            Button("Excluir", role: .destructive) { submit(deleting: true) }
                        }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Salvar", systemImage: "checkmark") { submit(deleting: false) }
                        .disabled(!valid)
                }
            }
            .disabled(store.busy)
        }
        .interactiveDismissDisabled(store.busy)
        .storeErrors()
    }

    private func submit(deleting: Bool) {
        Task { if await store.run({ try await save(deleting) }) { dismiss() } }
    }
}

private struct ValueField: View {
    @Environment(Store.self) private var store
    @Binding var text: String
    @Binding var currency: String
    var autofocus = false
    var fixedCurrency = false
    var quickSwap = false
    @FocusState private var focused: Bool
    @State private var formula = false

    var body: some View {
        Section {
            HStack {
                let options = Set(store.ledger.enabled + [currency]).sorted()
                if quickSwap, options.count == 2, let other = options.first(where: { $0 != currency }) {
                    Button {
                        currency = other
                    } label: {
                        HStack(spacing: 5) {
                            Text(currency)
                            Image(systemName: "arrow.left.arrow.right").font(.caption)
                        }
                    }.buttonStyle(.bordered).fixedSize()
                        .accessibilityLabel("Moeda \(currency), trocar para \(other)")
                } else if options.count == 1 || fixedCurrency {
                    Text(currency).foregroundStyle(.secondary)
                } else {
                    Picker("Moeda", selection: $currency) {
                        ForEach(options, id: \.self) { Text($0).tag($0) }
                    }.labelsHidden().fixedSize().accessibilityLabel("Moeda")
                }
                TextField("0,00", text: $text)
                    .font(.system(.largeTitle, design: .rounded, weight: .semibold))
                    .keyboardType(formula ? .numbersAndPunctuation : .decimalPad)
                    .focused($focused)
                    .accessibilityLabel("Valor")
                    .onAppear { focused = autofocus }
                Button {
                    formula.toggle()
                    focused = true
                } label: { Image(systemName: "function") }
                    .buttonStyle(.borderless).accessibilityLabel("Alternar teclado de cálculo")
            }
        } footer: {
            if let amount = Amount(text), amount.expression != nil {
                Text("= " + money(amount.value, currency))
            } else if !text.isEmpty && Amount(text) == nil {
                Text("Confira o valor ou a expressão.")
            }
        }
    }
}

struct SpendEditor: View {
    @Environment(Store.self) private var store
    let month: Month
    let day: Int
    let existing: Spend?
    @AppStorage("lastCurrency") private var lastCurrency = ""
    @State private var income: Bool
    @State private var text: String
    @State private var currency: String
    @State private var note: String
    @State private var id = UUID().uuidString.lowercased()

    init(month: Month, day: Int, existing: Spend? = nil) {
        self.month = month
        self.day = day
        self.existing = existing
        _income = State(initialValue: (existing?.amount ?? 0) < 0)
        _currency = State(initialValue: existing?.currency ?? month.mainCurrency)
        _note = State(initialValue: existing?.note ?? "")
        let value = existing.map { abs($0.amount).formatted(.number.locale(portuguese).grouping(.never)) } ?? ""
        var expression = existing?.expression
        if let raw = expression, raw.hasPrefix("-("), raw.hasSuffix(")"), (existing?.amount ?? 0) < 0 {
            expression = String(raw.dropFirst(2).dropLast())
        }
        _text = State(initialValue: expression.flatMap { Amount($0)?.value == existing.map({ abs($0.amount) }) ? $0 : nil } ?? value)
    }

    var body: some View {
        let amount = Amount(text)
        Editor(title: existing == nil ? "Novo lançamento" : "Editar lançamento",
               valid: (amount?.value ?? 0) > 0 && note.count <= 200 && (!income || (amount?.expression?.count ?? 0) <= 197), existing: existing != nil) { deleting in
            if deleting, let existing {
                try store.remove(existing, from: month)
                return
            }
            guard let amount else { throw Failure.refused }
            var spend = existing ?? Spend(id: id, day: day, amount: 0, currency: currency)
            spend.amount = income ? -amount.value : amount.value
            spend.currency = currency
            spend.expression = amount.expression.map { income ? "-(\($0))" : $0 }
            let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
            spend.note = trimmed.isEmpty ? nil : trimmed
            try store.save(spend, in: month)
            if existing == nil { lastCurrency = currency }
        } content: {
            Picker("Tipo", selection: $income) {
                Text("Gasto").tag(false)
                Text("Entrada").tag(true)
            }.pickerStyle(.segmented).listRowBackground(Color.clear)
            ValueField(text: $text, currency: $currency, autofocus: true, quickSwap: true)
            Section {
                TextField("Descrição", text: $note)
            } footer: {
                Text("\(day) de \(month.name.lowercased()) de \(String(month.year))")
            }
        }
        .onAppear {
            if existing == nil, store.ledger.enabled.contains(lastCurrency) { currency = lastCurrency }
        }
        .presentationDetents([.medium, .large])
    }
}

struct ItemEditor: View {
    @Environment(Store.self) private var store
    @State var item: Item
    let month: Month?
    @State private var text: String

    let onboarding: Bool

    init(item: Item, month: Month?, onboarding: Bool = false) {
        self.onboarding = onboarding
        _item = State(initialValue: item)
        self.month = month
        _text = State(initialValue: item.expression ?? item.amount?.formatted(.number.locale(portuguese).grouping(.never)) ?? "")
    }

    var body: some View {
        let existing = (month?.items ?? store.ledger.template).contains { $0.id == item.id }
        let name = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let amount = Amount(text)
        let valid = !name.isEmpty && name.count <= 120 && (amount != nil || (!onboarding && text.isEmpty))
        let title = onboarding ? (item.kind == "income" ? "Entrada" : "Saída") : (existing ? "Editar item" : "Novo item")
        Editor(title: title, valid: valid, existing: existing) { deleting in
            var updated = item
            updated.name = name
            updated.amount = amount?.value
            updated.expression = amount?.expression
            if month != nil { updated.needsReview = amount == nil }
            try store.save(updated, in: month, deleting: deleting)
        } content: {
            if !onboarding {
                Picker("Tipo", selection: $item.kind) {
                    Text("Conta").tag("expense")
                    Text("Entrada").tag("income")
                }.pickerStyle(.segmented)
            }
            TextField("Nome", text: $item.name)
            ValueField(text: $text, currency: $item.currency, autofocus: onboarding && !item.name.isEmpty,
                       fixedCurrency: onboarding && existing)
            if month == nil && !onboarding {
                Toggle("Valor variável", isOn: Binding(get: { item.variable ?? false }, set: { item.variable = $0 }))
            } else if month != nil {
                Toggle(item.kind == "income" ? "Recebido" : "Pago",
                       isOn: Binding(get: { item.paid ?? false }, set: { item.paid = $0 }))
                if item.needsReview == true { Text("Salvar confirma o valor deste mês.").foregroundStyle(.secondary) }
            }
        }
    }
}
