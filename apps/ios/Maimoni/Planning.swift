import SwiftUI

struct Months: View {
    @Environment(Store.self) private var store
    @State private var creating = false
    @State private var opened: String?

    var body: some View {
        List {
            let years = Set(store.ledger.months.map(\.year)).sorted(by: >)
            ForEach(years, id: \.self) { year in
                Section(String(year)) {
                    ForEach(store.ledger.months.filter { $0.year == year }) { month in
                        NavigationLink(value: month.id) {
                            let current = calendar.isDate(month.start, equalTo: store.date, toGranularity: .month)
                            HStack(spacing: 12) {
                                Badge(symbol: "calendar", color: current ? .accent : .secondary)
                                VStack(alignment: .leading) {
                                    Text(month.name)
                                    Text(money(store.budget(month).net, month.mainCurrency)).font(.subheadline).foregroundStyle(.secondary)
                                    if current { Text("Mês atual").font(.caption).foregroundStyle(.secondary) }
                                }
                            }
                        }
                    }
                }
            }
        }
        .overlay {
            if store.ledger.months.isEmpty {
                ContentUnavailableView("Nenhum mês", systemImage: "calendar",
                                       description: Text("Use + Mês para criar seu primeiro orçamento."))
            }
        }
        .navigationTitle("Meses")
        .navigationDestination(for: String.self) { Plan(monthID: $0) }
        .navigationDestination(item: $opened) { Plan(monthID: $0) }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                AddButton(title: "Mês") { creating = true }
            }
        }
        .sheet(isPresented: $creating) {
            let date = store.ledger.month(at: store.date) == nil ? store.date :
                calendar.date(byAdding: .month, value: 1, to: store.ledger.months.first?.start ?? store.date)!
            NewMonth(date: date) { opened = $0 }
        }
        .refreshable { await store.refresh() }
    }
}

struct NewMonth: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var year: Int
    @State private var number: Int
    @State private var currency = ""
    let open: (String) -> Void

    init(date: Date, open: @escaping (String) -> Void) {
        _year = State(initialValue: calendar.component(.year, from: date))
        _number = State(initialValue: calendar.component(.month, from: date))
        self.open = open
    }

    var body: some View {
        let month = Month(year: year, month: number, mainCurrency: currency)
        NavigationStack {
            Form {
                Picker("Mês", selection: $number) {
                    ForEach(1...12, id: \.self) { index in
                        Text(Month(year: year, month: index, mainCurrency: currency).name).tag(index)
                    }
                }
                Stepper("Ano \(String(year))", value: $year, in: 2000...2100)
                if let existing = store.ledger.month(at: month.start) {
                    Button("Abrir mês existente") { dismiss(); open(existing.id) }
                } else {
                    Picker("Moeda principal", selection: $currency) {
                        ForEach(store.ledger.enabled, id: \.self) { Text($0).tag($0) }
                    }
                    Section {
                        Button("Criar do modelo") { create(month, previous: false) }
                        if let last = store.ledger.months.first(where: { $0.start < month.start }) {
                            Button("Copiar \(last.name.lowercased()) de \(String(last.year))") { create(month, previous: true) }
                        }
                    }
                }
            }
            .navigationTitle("Novo mês").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(role: .cancel) { dismiss() } } }
            .onAppear { currency = store.ledger.main }
            .disabled(store.busy || currency.isEmpty)
        }
        .interactiveDismissDisabled(store.busy)
        .presentationDetents([.medium, .large])
        .storeErrors()
    }

    private func create(_ month: Month, previous: Bool) {
        Task {
            if await store.run({ try await store.create(month, previous: previous) }),
               let result = store.ledger.month(at: month.start) {
                dismiss()
                open(result.id)
            }
        }
    }
}

struct Plan: View {
    @Environment(Store.self) private var store
    let monthID: String?
    @Environment(\.dismiss) private var dismiss
    @State private var explaining = false
    @State private var deleting = false
    @State private var note = ""
    @State private var writing = false
    @State private var promoting: Item?
    @State private var editing: Item?
    private var month: Month? { store.ledger.months.first { $0.id == monthID } }

    var body: some View {
        let items = month?.items ?? store.ledger.template
        List {
            if let month {
                Overview(budget: store.budget(month), month: month)
                    .listRowBackground(Color.clear)
            } else {
                let next = calendar.date(byAdding: .month, value: 1, to: store.date)!
                let preview = store.ledger.create(Month(year: calendar.component(.year, from: next),
                                                        month: calendar.component(.month, from: next),
                                                        mainCurrency: store.ledger.main), copying: false)
                Section {
                    let budget = store.budget(preview)
                    LabeledContent("Livre no mês", value: money(budget.net, budget.main))
                    LabeledContent("Por dia", value: money(budget.amount, budget.main))
                } header: {
                    Text("Previsão para " + preview.name.lowercased())
                } footer: {
                    Text("Os próximos meses começam com estes itens. Marque os valores que variam para revisar a cada mês.")
                }
            }
            let codes = Set(items.map(\.currency)).sorted()
            ForEach(codes, id: \.self) { code in
                let rows = items.filter { $0.currency == code }
                Section(code) {
                    Totals(items: rows, currency: code, monthly: month != nil)
                    ForEach(["income", "expense"], id: \.self) { kind in
                        let group = rows.filter { $0.kind == kind }
                        if !group.isEmpty {
                            Text(kind == "income" ? "Entradas" : "Contas").font(.subheadline.bold()).foregroundStyle(.secondary)
                            ForEach(group) { item in
                                Button { editing = item } label: { ItemRow(item: item, month: month) }
                                    .buttonStyle(.plain)
                                    .swipeActions(edge: .leading) {
                                        if let month {
                                            Button(item.paid == true ? "Desmarcar" : item.kind == "income" ? "Receber" : "Pagar",
                                                   systemImage: "checkmark") {
                                                var copy = item
                                                copy.paid = item.paid != true
                                                do { try store.save(copy, in: month) }
                                                catch { store.error = error.localizedDescription }
                                            }.tint(.indigo)
                                        }
                                    }
                                    .swipeActions(allowsFullSwipe: false) {
                                        if month != nil {
                                            Button("Salvar no modelo", systemImage: "list.bullet.rectangle") { promoting = item }
                                            if item.needsReview == true && item.amount != nil {
                                                Button("Confirmar valor", systemImage: "checkmark.circle") {
                                                    var copy = item
                                                    copy.needsReview = false
                                                    do { try store.save(copy, in: month) }
                                                    catch { store.error = error.localizedDescription }
                                                }.tint(.blue)
                                            }
                                        }
                                    }
                            }
                            .onMove { offsets, destination in
                                var moved = group
                                moved.move(fromOffsets: offsets, toOffset: destination)
                                var order = items
                                var remaining = moved.makeIterator()
                                for i in order.indices where order[i].kind == kind && order[i].currency == code {
                                    if let next = remaining.next() { order[i] = next }
                                }
                                Task { await store.run { try await store.order(order, in: month) } }
                            }
                        }
                    }
                }
            }
            if let month {
                Rates(month: month)
                Section("Notas") {
                    Button(month.note ?? "Adicionar nota") { note = month.note ?? ""; writing = true }
                }
                Section("Dia a dia") {
                    let budget = store.budget(month)
                    if let day = budget.day {
                        LabeledContent("Por dia (\(budget.days) dias)", value: money(budget.amount, budget.main))
                        LabeledContent("Restam no dia \(day)", value: money(budget.remaining, budget.main))
                    }
                    LabeledContent("Gasto líquido", value: money(budget.spentTotal, budget.main))
                    LabeledContent("Saldo do mês", value: money(budget.net.map { $0 - budget.spentTotal }, budget.main))
                    NavigationLink { History(monthID: month.id) } label: {
                        Label("Histórico", systemImage: "clock.arrow.circlepath")
                    }
                }
                Button("Excluir mês", role: .destructive) { deleting = true }
                    .confirmationDialog("Excluir \(month.name) de \(String(month.year)) e todos os seus lançamentos?",
                                        isPresented: $deleting, titleVisibility: .visible) {
                        Button("Excluir mês", role: .destructive) {
                            Task { await store.run { try await store.delete(month) } }
                        }
                    }
            }
        }
        .disabled(store.busy || (monthID != nil && month == nil))
        .onChange(of: month?.id) { if monthID != nil && month == nil { dismiss() } }
        .alert("Salvar no modelo?", isPresented: Binding(get: { promoting != nil }, set: { if !$0 { promoting = nil } }),
               presenting: promoting) { item in
            Button("Cancelar", role: .cancel) {}
            Button("Salvar") {
                if let month { Task { await store.run { try await store.promote(item, in: month) } } }
            }
        } message: { item in
            Text(item.templateItemId == nil ? "Adicionar \(item.name) aos próximos meses." : "Atualizar \(item.name) no modelo para os próximos meses.")
        }
        .alert("Como funciona o modelo?", isPresented: $explaining) {
            Button("Entendi") {}
        } message: {
            Text("Ao criar um mês a partir do modelo, os itens fixos já vêm com o valor definido aqui. Marque como variável o que muda a cada mês, como a conta de luz. Você pode deixar o valor em branco ou usar uma estimativa para confirmar depois. Alterar o modelo preserva os meses já criados.")
        }
        .sheet(isPresented: $writing) {
            NavigationStack {
                Form {
                    TextField("Nota do mês", text: $note, axis: .vertical).lineLimit(4...15)
                    Text("\(note.count) / 2000").foregroundStyle(.secondary)
                }
                .navigationTitle("Nota do mês")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button(role: .cancel) { writing = false } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Salvar", systemImage: "checkmark") {
                            guard let month else { return }
                            let text = note.trimmingCharacters(in: .whitespacesAndNewlines)
                            do {
                                try store.update(month) { $0.note = text.isEmpty ? nil : text }
                                writing = false
                            } catch { store.error = error.localizedDescription }
                        }.disabled(note.count > 2000)
                    }
                }
            }.presentationDetents([.medium, .large]).storeErrors()
        }
        .navigationTitle(month?.name ?? "Modelo")
        .navigationSubtitle(month.map { String($0.year) } ?? "")
        .toolbar {
            if monthID == nil {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Como funciona o modelo?", systemImage: "questionmark.circle") { explaining = true }
                }
            }
            if items.count > 1 { ToolbarItem(placement: .topBarLeading) { EditButton() } }
            ToolbarItem(placement: .topBarTrailing) {
                AddButton(title: "Item") { editing = Item(currency: month?.mainCurrency ?? store.ledger.main) }
            }
        }
        .sheet(item: $editing) { item in ItemEditor(item: item, month: month) }
        .refreshable { await store.refresh() }
    }
}

private struct Overview: View {
    let budget: Budget
    let month: Month

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Livre depois das contas").foregroundStyle(.secondary)
            Text(money(budget.net, budget.main)).font(.largeTitle.bold()).minimumScaleFactor(0.55).lineLimit(1)
            let currencies = Set(month.items.map(\.currency)).subtracting([budget.main])
            ForEach(currencies.sorted(), id: \.self) { code in
                if let rate = budget.rates[code] {
                    Text("\(money(budget.net.map { $0 * rate }, code)) · \(budget.main) 1 = \(money(rate, code))")
                        .foregroundStyle(.secondary).font(.subheadline)
                } else { Text("Sem cotação para " + code) }
            }
            if let net = budget.net, budget.monthlyIncome > 0 {
                let free = min(1, max(0, net / budget.monthlyIncome))
                GeometryReader { proxy in
                    HStack(spacing: 0) {
                        Color.gold.frame(width: proxy.size.width * free)
                        Color.indigo
                    }.clipShape(.capsule)
                }.frame(height: 11).padding(.top, 10)
                let available = Label("Livre · \(free.formatted(.percent.precision(.fractionLength(0))))", systemImage: "circle.fill")
                    .labelStyle(BarLabel(color: .gold))
                let bills = Label("Contas · \((1-free).formatted(.percent.precision(.fractionLength(0))))", systemImage: "circle.fill")
                    .labelStyle(BarLabel(color: .indigo))
                ViewThatFits(in: .horizontal) {
                    HStack {
                        available
                        Spacer()
                        bills
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        available
                        bills
                    }
                }.font(.subheadline)
            }
        }
    }
}

private struct BarLabel: LabelStyle {
    let color: Color
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.icon.font(.caption2).foregroundStyle(color)
            configuration.title
        }
    }
}

struct EntryLabels<Details: View, Amounts: View>: View {
    let details: Details
    let amounts: Amounts

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack {
                details
                Spacer(minLength: 8)
                amounts
            }
            VStack(alignment: .leading, spacing: 5) {
                details
                amounts
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ItemRow: View {
    @Environment(Store.self) private var store
    let item: Item
    let month: Month?

    var body: some View {
        HStack(spacing: 12) {
            let income = item.kind == "income"
            Badge(symbol: income ? "arrow.down.left" : item.paid == true ? "checkmark" : "creditcard",
                  color: income ? .accent : .indigo)
            let details = VStack(alignment: .leading, spacing: 3) {
                Text(item.name).fixedSize(horizontal: false, vertical: true)
                if item.needsReview == true || item.amount == nil {
                    Text("Revisar valor").font(.caption).foregroundStyle(.orange)
                } else if item.variable == true {
                    Text("Variável").font(.caption).foregroundStyle(.secondary)
                } else if item.paid == true {
                    Text(income ? "Recebido" : "Pago").font(.caption).foregroundStyle(.secondary)
                }
            }
            let amounts = VStack(alignment: .trailing) {
                Text(money(item.amount, item.currency)).fontWeight(.medium).minimumScaleFactor(0.75)
                if let month, let amount = item.amount, month.mainCurrency != item.currency,
                   let rate = month.lockedRates[item.currency] ?? store.rates[month.mainCurrency]?[item.currency] {
                    Text(money(amount / rate, month.mainCurrency)).font(.caption).foregroundStyle(.secondary)
                }
            }
            EntryLabels(details: details, amounts: amounts)
        }.contentShape(Rectangle())
    }
}

private struct Totals: View {
    let items: [Item]
    let currency: String
    let monthly: Bool

    var body: some View {
        let income = items.filter { $0.kind == "income" }.compactMap(\.amount).reduce(0, +)
        let expenses = items.filter { $0.kind == "expense" }
        let bills = expenses.compactMap(\.amount).reduce(0, +)
        let paid = expenses.filter { $0.paid == true }.compactMap(\.amount).reduce(0, +)
        let pending = items.filter { $0.needsReview == true || $0.amount == nil }.count
        DisclosureGroup {
            LabeledContent("Entradas", value: money(income, currency))
            LabeledContent("Contas", value: money(bills, currency))
            if monthly {
                LabeledContent("Pagas", value: money(paid, currency))
                LabeledContent("A pagar", value: money(bills - paid, currency))
            }
        } label: {
            VStack(alignment: .leading) {
                LabeledContent("Livre", value: money(income - bills, currency)).fontWeight(.medium)
                if pending > 0 { Text("A revisar · \(pending)").font(.caption).foregroundStyle(.orange) }
            }
        }
    }
}

private struct Rates: View {
    @Environment(Store.self) private var store
    let month: Month

    var body: some View {
        let base = month.mainCurrency
        let codes = Set(store.ledger.enabled + month.items.map(\.currency) + month.spends.map(\.currency))
            .union(month.lockedRates.keys).subtracting([base]).sorted()
        if !codes.isEmpty {
            Section {
                ForEach(codes, id: \.self) { code in
                    let locked = month.lockedRates[code]
                    let live = store.rates[base]?[code]
                    if let rate = locked ?? live {
                        Button {
                            do { try store.update(month) { $0.lockedRates[code] = locked == nil ? rate : nil } }
                            catch { store.error = error.localizedDescription }
                        } label: {
                            HStack {
                                Text("1 \(base) = \(rate.formatted(.number.precision(.fractionLength(2...6)))) \(code)")
                                Spacer()
                                Label(locked == nil ? "Fixar" : "Liberar", systemImage: locked == nil ? "lock.open" : "lock")
                            }
                        }
                    } else { Text("Sem cotação para " + code) }
                }
                Button("Atualizar cotações", systemImage: "arrow.clockwise") { Task { await store.refresh() } }
            } header: { Text("Cotações") } footer: {
                if let source = store.cache.sources?[base], let stamp = store.cache.fetchedAt?[base], let time = timestamp(stamp) {
                    Text("\(source) · \(time.formatted())")
                }
                Text("As cotações fixadas valem apenas para este mês.")
            }
        }
    }
}
