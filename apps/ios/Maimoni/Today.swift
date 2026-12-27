import SwiftUI

struct Today: View {
    @Environment(Store.self) private var store
    @State private var adding = false
    @State private var closing = false
    @State private var undo: Month?
    @State private var creating = false

    var body: some View {
        Group {
            if let month = store.ledger.month(at: store.date) {
                daily(month, store.budget(month))
            } else {
                ContentUnavailableView {
                    Label("Mês em aberto", systemImage: "calendar.badge.plus")
                } description: {
                    Text("Crie o orçamento deste mês para começar a lançar.")
                } actions: {
                    AddButton(title: "Mês") { creating = true }
                }
            }
        }
        .navigationTitle("Hoje")
        .onAppear {
            if store.firstSpend {
                store.firstSpend = false
                adding = true
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                NavigationLink { Settings() } label: { Label("Ajustes", systemImage: "gearshape") }
            }
        }
        .sheet(isPresented: $creating) { NewMonth(date: store.date) { _ in } }
        .refreshable { await store.refresh() }
        .background(LinearGradient(colors: [.gold.opacity(0.22), Color(.systemGroupedBackground)],
                                   startPoint: .top, endPoint: .center).ignoresSafeArea())
    }

    private func daily(_ month: Month, _ budget: Budget) -> some View {
        List {
            if let day = budget.day {
                let next = month.closing(day: day, on: store.date)
                let after = store.budget(next)
                Section {
                    VStack(spacing: 14) {
                        let date = calendar.date(byAdding: .day, value: day - 1, to: month.start)!
                        Text(date, format: .dateTime.weekday(.wide).day().month(.wide))
                            .foregroundStyle(.secondary)
                        if day != calendar.component(.day, from: store.date) {
                            Text(day < calendar.component(.day, from: store.date)
                                 ? "O dia \(day) ainda está aberto. Feche-o para registrar os lançamentos de hoje."
                                 : "Dia \(day) aberto").font(.headline).multilineTextAlignment(.center)
                        }
                        if let balance = budget.remaining {
                            Dial(budget: budget, balance: balance)
                            ForEach(store.ledger.enabled.filter { $0 != budget.main }, id: \.self) { code in
                                if let rate = budget.rates[code] {
                                    Text("≈ " + money(balance * rate, code)).foregroundStyle(.secondary)
                                }
                            }
                        } else {
                            Label("Sem cotação para " + budget.missing.joined(separator: ", "), systemImage: "exclamationmark.triangle")
                        }
                    }
                    .frame(maxWidth: .infinity)
                }.listRowBackground(Color.clear)
                Section("Movimentações") {
                    if budget.entries.isEmpty { Text("Nada lançado ainda.").foregroundStyle(.secondary) }
                    SpendRows(month: month, spends: budget.entries)
                }
                Section {
                    Button("Fechar o dia \(day)") { closing = true }
                        .frame(maxWidth: .infinity).fontWeight(.semibold)
                        .disabled(store.busy || budget.remaining == nil)
                        .confirmationDialog("Fechar o dia \(day)?", isPresented: $closing, titleVisibility: .visible) {
                            Button("Fechar o dia") {
                                Task {
                                    if await store.run({ try store.moveDay(month, to: next.activeDay) }) {
                                        undo = month
                                    }
                                }
                            }
                        } message: {
                            if let value = after.amount {
                                Text("A partir do dia \(after.day ?? 1), ficam \(money(value, budget.main)) por dia.")
                            } else { Text("É o último dia do mês.") }
                        }
                }
                Section {
                    DisclosureGroup("Como foi calculado?") {
                        LabeledContent("Livre no mês", value: money(budget.net, budget.main))
                        LabeledContent("Gasto nos outros dias", value: money(budget.spentBefore, budget.main))
                        LabeledContent("Dias restantes", value: String(budget.days))
                        LabeledContent("Por dia", value: money(budget.amount, budget.main))
                    }
                }
            } else {
                LabeledContent("Gasto líquido", value: money(budget.spentTotal, budget.main))
                LabeledContent("Saldo final", value: money(budget.net.map { $0 - budget.spentTotal }, budget.main))
                ContentUnavailableView("Mês fechado", systemImage: "calendar.badge.checkmark",
                                       description: Text("Todos os dias de \(month.name.lowercased()) foram fechados."))
            }
            if let undo, undo.id == month.id {
                Button("Desfazer fechamento") {
                    Task {
                        if await store.run({ try store.moveDay(month, to: undo.activeDay) }) { self.undo = nil }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .listSectionSpacing(16)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink { History(monthID: month.id) } label: {
                    Label("Histórico", systemImage: "clock.arrow.circlepath")
                }
            }
            if budget.day != nil {
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
                ToolbarItem(placement: .topBarTrailing) {
                    AddButton(title: "Lançar") { adding = true }
                }
            }
        }
        .sheet(isPresented: $adding) {
            if let day = budget.day { SpendEditor(month: month, day: day) }
        }
    }
}

private struct Dial: View {
    let budget: Budget
    let balance: Double
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let available = (budget.amount ?? 0) + budget.income
        let fraction = balance < 0 ? 1 : min(1, balance / max(0.01, available))
        VStack(spacing: 6) {
            if typeSize.isAccessibilitySize {
                Text(balance < 0 ? "Acima do limite" : "Disponível hoje")
                    .foregroundStyle(.secondary).multilineTextAlignment(.center)
                Text(money(abs(balance), budget.main)).font(.title.bold()).minimumScaleFactor(0.5)
                LabeledContent("Gastos", value: money(budget.expenses, budget.main))
                LabeledContent("Entradas", value: money(budget.income, budget.main))
                LabeledContent("Valor do dia", value: money(budget.amount, budget.main))
            } else {
                ZStack {
                    let arc = Circle().trim(from: 0, to: 2/3)
                    let style = StrokeStyle(lineWidth: 16, lineCap: .round)
                    arc.stroke(.secondary.opacity(0.14), style: style)
                    if fraction > 0 {
                        Circle().trim(from: 0, to: fraction * 2/3)
                            .stroke(AngularGradient(colors: balance < 0 ? [.red, .orange] : [.orange, .gold, .yellow],
                                                    center: .center, startAngle: .zero, endAngle: .degrees(240)), style: style)
                            .animation(reduceMotion ? nil : .smooth, value: fraction)
                    }
                }
                .rotationEffect(.degrees(150))
                .frame(width: 244, height: 244)
                .overlay {
                    VStack(spacing: 3) {
                        Text(balance < 0 ? "Acima do limite" : "Disponível hoje").foregroundStyle(.secondary)
                        Text(money(abs(balance), budget.main))
                            .font(.system(size: 43, weight: .semibold, design: .rounded))
                            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.4)
                            .contentTransition(.numericText(value: balance))
                    }.frame(width: 214).accessibilityElement(children: .combine)
                }
                .padding(.bottom, -42)
                HStack(spacing: 8) {
                    stat("Gastos", budget.expenses)
                    Divider()
                    stat("Entradas", budget.income)
                    Divider()
                    stat("Valor do dia", budget.amount)
                }.fixedSize(horizontal: false, vertical: true)
            }
        }.padding(.vertical, 10)
    }

    private func stat(_ title: String, _ value: Double?) -> some View {
        VStack(spacing: 5) {
            Text(title).font(.subheadline).foregroundStyle(.secondary)
            Text(money(value, budget.main)).font(.headline).lineLimit(1).minimumScaleFactor(0.5)
        }.frame(maxWidth: .infinity).accessibilityElement(children: .combine)
    }
}

struct SpendRows: View {
    @Environment(Store.self) private var store
    let month: Month
    let spends: [Spend]
    @State private var editing: Spend?

    var body: some View {
        ForEach(spends) { spend in
            Button { editing = spend } label: {
                HStack(spacing: 12) {
                    Badge(symbol: spend.amount < 0 ? "arrow.down.left" : "arrow.up.right",
                          color: spend.amount < 0 ? .accent : .blue)
                    let details = VStack(alignment: .leading) {
                        Text(spend.title).fixedSize(horizontal: false, vertical: true)
                        if spend.currency != month.mainCurrency, let rate = store.budget(month).rates[spend.currency] {
                            Text("≈ " + money(abs(spend.amount) / rate, month.mainCurrency)).font(.caption).foregroundStyle(.secondary)
                        }
                        if let time = timestamp(spend.createdAt) {
                            Text(time, style: .time).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    let amount = Text((spend.amount < 0 ? "+ " : "") + money(abs(spend.amount), spend.currency))
                        .fontWeight(.medium).minimumScaleFactor(0.75).foregroundStyle(spend.amount < 0 ? Color.accent : .primary)
                    EntryLabels(details: details, amounts: amount)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            .swipeActions {
                Button("Excluir", systemImage: "trash", role: .destructive) {
                    do { try store.remove(spend, from: month) } catch { store.error = error.localizedDescription }
                }
            }
        }
        .sheet(item: $editing) { spend in SpendEditor(month: month, day: spend.day, existing: spend) }
    }
}

struct History: View {
    @Environment(Store.self) private var store
    @State var monthID: String
    @State private var selected: Int?
    @State private var grid = true
    @State private var adding = false

    var body: some View {
        List {
            Picker("Mês", selection: $monthID) {
                ForEach(store.ledger.months) { month in
                    Text(month.name + " " + String(month.year)).tag(month.id)
                }
            }.onChange(of: monthID) { selected = nil }
            Picker("Exibição", selection: $grid) {
                Text("Extrato").tag(false)
                Text("Calendário").tag(true)
            }.pickerStyle(.segmented)
            if let month = store.ledger.months.first(where: { $0.id == monthID }) {
                let groups = Dictionary(grouping: month.spends, by: \.day)
                let budget = store.budget(month)
                let results = budget.history(month)
                let open = budget.day ?? month.length + 1
                let closed = results.filter { $0.id < open && $0.balance != nil }
                if let net = budget.net, !closed.isEmpty {
                    let balance = Double(closed.count) * net / Double(month.length) - closed.reduce(0) { $0 + $1.spent }
                    let within = closed.filter { ($0.balance ?? 0) >= 0 }.count
                    VStack(alignment: .leading) {
                        Text(money(balance, budget.main)).font(.title.bold())
                        Text("Saldo dos dias fechados · \(within) de \(closed.count) dentro do orçamento")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                } else if open == 1 { Text("Nenhum dia fechado ainda.") }
                if grid {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 7), spacing: 10) {
                        ForEach(["Seg", "Ter", "Qua", "Qui", "Sex", "Sáb", "Dom"], id: \.self) { weekday in
                            Text(weekday).font(.caption).lineLimit(1).minimumScaleFactor(0.5).foregroundStyle(.secondary)
                        }
                        let offset = (calendar.component(.weekday, from: month.start) + 5) % 7
                        ForEach((1 - offset)..<1, id: \.self) { _ in Color.clear }
                        ForEach(1...month.length, id: \.self) { day in
                            let result = results[day - 1]
                            let color: Color = day == open ? .accent : day > open || result.balance == nil ? .secondary :
                                (result.balance ?? 0) < 0 ? .red : .blue
                            Button { selected = day } label: {
                                VStack(spacing: 2) {
                                    Text(String(day)).lineLimit(1).minimumScaleFactor(0.5)
                                    Text(day > open ? "…" : result.balance.map { $0.formatted(.number.precision(.fractionLength(0))) } ?? "—")
                                        .font(.caption2).lineLimit(1).minimumScaleFactor(0.6).foregroundStyle(color)
                                }.frame(maxWidth: .infinity, minHeight: 35)
                                    .background(color.opacity(0.12), in: .rect(cornerRadius: 9))
                                    .overlay { if (selected ?? budget.day ?? month.length) == day {
                                        RoundedRectangle(cornerRadius: 9).stroke(color, lineWidth: 2)
                                    } }
                            }.buttonStyle(.plain)
                        }
                    }
                }
                let days = grid ? [selected ?? month.openDay(on: store.date) ?? month.length] : groups.keys.sorted(by: >)
                if days.isEmpty { Text("Nenhuma movimentação neste mês.") }
                ForEach(days, id: \.self) { day in
                    Section("Dia \(day)") {
                        let result = results[day - 1]
                        LabeledContent(day > open ? "Previsão" : "Valor do dia", value: money(result.budget, budget.main))
                        if day <= open {
                            LabeledContent("Gasto líquido", value: money(result.spent, budget.main))
                            LabeledContent(day == open ? "Restam" : "Resultado", value: money(result.balance, budget.main))
                        }
                        if let spends = groups[day] { SpendRows(month: month, spends: spends.sorted { $0.createdAt > $1.createdAt }) }
                        else { Text("Sem movimentações.") }
                        if day < open {
                            Button("Lançar neste dia", systemImage: "plus") { selected = day; adding = true }
                        }
                    }
                }
            }
        }.navigationTitle("Histórico")
        .sheet(isPresented: $adding) {
            if let month = store.ledger.months.first(where: { $0.id == monthID }), let selected {
                SpendEditor(month: month, day: selected)
            }
        }
        .refreshable { await store.refresh() }
    }
}

struct Badge: View {
    let symbol: String
    let color: Color

    var body: some View {
        Image(systemName: symbol).font(.body.weight(.medium))
            .foregroundStyle(color).frame(width: 38, height: 38)
            .background(color.opacity(0.12), in: .circle).accessibilityHidden(true)
    }
}
