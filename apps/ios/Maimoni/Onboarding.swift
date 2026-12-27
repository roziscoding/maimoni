import SwiftUI

struct Onboarding: View {
    @Environment(Store.self) private var store
    @State private var setup: Setup
    @State private var query = ""
    @State private var editing: Item?
    @State private var leaving = false

    init(ledger: Ledger, local: Bool) {
        _setup = State(initialValue: Setup(ledger: ledger, local: local))
    }

    private var month: Month {
        Month(year: calendar.component(.year, from: store.date),
              month: calendar.component(.month, from: store.date), mainCurrency: store.ledger.main)
    }

    private var current: Month? { store.ledger.month(at: store.date) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if store.showingCompletion {
                        completion
                    } else {
                        if let index = setup.steps.firstIndex(of: setup.step) {
                            ProgressView(value: Double(index + 1), total: Double(setup.steps.count))
                                .tint(.gold).accessibilityLabel("Etapa \(index + 1) de \(setup.steps.count)")
                        }
                        question
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(22)
            }
            .id(setup.step)
            .scrollDismissesKeyboard(.interactively)
            .background(Color(.systemGroupedBackground))
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 10) {
                    if store.busy { ProgressView() }
                    else { actions }
                }
                .padding(.horizontal, 22).padding(.vertical, 12)
                .background(Color(.systemGroupedBackground))
            }
            .navigationTitle("maimoni").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !store.showingCompletion {
                    if let index = setup.steps.firstIndex(of: setup.step) {
                        ToolbarItem(placement: .topBarLeading) {
                            Button("Voltar", systemImage: "chevron.left") {
                                setup.step = index == 0 ? .welcome : setup.steps[index - 1]
                                query = ""
                            }
                        }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(store.local ? "Início" : "Sair") {
                            if store.local { leaving = true }
                            else { Task { await store.run { try await store.logout() } } }
                        }
                    }
                }
            }
            .disabled(store.busy)
            .confirmationDialog("Descartar a configuração e voltar ao início?", isPresented: $leaving, titleVisibility: .visible) {
                Button("Descartar e voltar", role: .destructive) {
                    Task { await store.run { try await store.abandonSetup() } }
                }
            }
            .sheet(item: $editing) { item in ItemEditor(item: item, month: nil, onboarding: true) }
            .sensoryFeedback(.success, trigger: store.showingCompletion)
        }
    }

    @ViewBuilder private var question: some View {
        switch setup.step {
        case .welcome:
            heading("Boas-vindas ao maimoni", "O que sobra depois das contas do mês vira seu orçamento diário. Vamos calcular quanto você pode gastar hoje?")
        case .currencies:
            heading("Quais moedas você usa?", "Marque todas as moedas que fazem parte do seu mês.")
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Buscar por nome ou código", text: $query).autocorrectionDisabled()
                if !query.isEmpty {
                    Button("Limpar", systemImage: "xmark.circle.fill") { query = "" }.labelStyle(.iconOnly)
                }
            }.padding(14).background(.background, in: .capsule)
            let options = setup.options(matching: query)
            if options.isEmpty { Text("Nenhuma moeda com esse nome.").foregroundStyle(.secondary) }
            else { currencyList(options, single: false) }
        case .main:
            heading("Qual delas é a principal?", "Você verá o orçamento diário nessa moeda. Os outros valores serão convertidos.")
            currencyList(setup.selected, single: true)
        case .income:
            heading("O que entra todo mês?", "Inclua o salário e outras entradas recorrentes. Você pode ajustar os valores depois.")
            items(kind: "income", suggestions: ["Salário", "Freelance"])
        case .expenses:
            heading("E o que sai todo mês?", "Adicione as contas recorrentes. Os gastos do dia a dia ficam para quando acontecerem.")
            items(kind: "expense", suggestions: ["Aluguel", "Condomínio", "Internet", "Celular", "Luz", "Academia"])
        case .backup:
            heading("Guardar uma cópia no backup do iPhone?", "Sem conta, os dados ficam neste aparelho. Se você usa o Backup do iCloud, pode incluir seu orçamento para recuperá-lo ao trocar de iPhone.")
            Text("Você pode mudar essa escolha nos ajustes.").foregroundStyle(.secondary)
        case .daily:
            daily
        }
    }

    private func heading(_ title: String, _ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
            Text(subtitle).font(.body).foregroundStyle(.secondary).lineSpacing(3)
        }
    }

    private func currencyList(_ codes: [String], single: Bool) -> some View {
        VStack(spacing: 0) {
            ForEach(codes, id: \.self) { code in
                let checked = single ? setup.main == code : setup.selected.contains(code)
                Button {
                    if single { setup.main = code } else { setup.toggle(code) }
                } label: {
                    HStack(spacing: 12) {
                        Text(code).font(.subheadline.bold()).fixedSize().frame(minWidth: 46)
                        VStack(alignment: .leading) {
                            Text(Currency.name(code))
                            if !single && code == setup.suggested {
                                Text("Região deste iPhone").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(checked ? Color.accent : Color.secondary).font(.title2)
                    }.padding(15).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(checked ? .isSelected : [])
                if code != codes.last { Divider().padding(.leading, 16) }
            }
        }.background(.background, in: .rect(cornerRadius: 22))
    }

    private func items(kind: String, suggestions: [String]) -> some View {
        let saved = store.ledger.template.filter { $0.kind == kind }
        let available = suggestions.filter { name in
            !saved.contains { $0.name.localizedStandardCompare(name) == .orderedSame }
        }
        return VStack(alignment: .leading, spacing: 18) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 138))], alignment: .leading, spacing: 10) {
                ForEach(available + [""], id: \.self) { name in
                    Button {
                        editing = Item(name: name, currency: store.ledger.main, kind: kind)
                    } label: {
                        Label(name.isEmpty ? (kind == "income" ? "Outra entrada" : "Outra saída") : name,
                              systemImage: "plus").frame(maxWidth: .infinity)
                    }.buttonStyle(.bordered).controlSize(.large).font(.subheadline.weight(.medium))
                }
            }
            if !saved.isEmpty {
                VStack(spacing: 0) {
                    ForEach(saved) { item in
                        Button { editing = item } label: {
                            HStack {
                                EntryLabels(details: Text(item.name),
                                            amounts: Text(money(item.amount, item.currency)).fontWeight(.medium).minimumScaleFactor(0.75))
                                Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                            }.padding(16).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        if item.id != saved.last?.id { Divider().padding(.leading) }
                    }
                }.background(.background, in: .rect(cornerRadius: 22))
            }
        }
    }

    @ViewBuilder private var daily: some View {
        let name = month.name.lowercased()
        let budget = store.budget(store.ledger.create(month, copying: false))
        if current != nil {
            heading("\(month.name) já está criado", "Seu orçamento deste mês continua como está. As mudanças no modelo valem para os próximos meses.")
        } else if store.ledger.template.isEmpty {
            heading("Criar o mês de \(name)?", "Você pode preencher as entradas e as contas direto no mês quando quiser.")
        } else if let amount = budget.amount, let net = budget.net {
            Text("Seu orçamento para \(name)").font(.title.bold())
            VStack(alignment: .leading, spacing: 8) {
                Text(money(amount, budget.main)).font(.system(size: 48, weight: .bold, design: .rounded))
                    .foregroundStyle(amount < 0 ? Color.red : .primary).minimumScaleFactor(0.45).lineLimit(1)
                Text("por dia").foregroundStyle(.secondary)
            }
            let rest = net < 0 ? "Faltam \(money(-net, budget.main)) para cobrir as contas." : "Sobram \(money(net, budget.main)) depois das contas."
            Text(rest + (budget.days == 1 ? " Hoje é o último dia do mês." : " Dividimos esse valor pelos \(budget.days) dias restantes, contando hoje."))
                .foregroundStyle(.secondary)
        } else {
            heading("Criar o mês de \(name)?", "A cotação ainda não está disponível. O valor diário aparece quando ela voltar.")
            Button("Atualizar cotações") { Task { await store.refresh() } }
        }
    }

    private var completion: some View {
        VStack(alignment: .leading, spacing: 20) {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 48)).foregroundStyle(Color.accent)
            heading(store.firstName.map { "Tudo pronto, \($0)" } ?? "Tudo pronto",
                    current == nil ? "Seu modelo está salvo. Crie o mês na tela Hoje quando quiser começar." :
                    "Registre as movimentações ao longo do dia. Quando você fechar o dia, o saldo passa para os dias seguintes.")
        }
    }

    @ViewBuilder private var actions: some View {
        if store.showingCompletion {
            let open = current?.openDay(on: store.date) != nil
            primary(open ? "Registrar um gasto" : "Abrir o maimoni") {
                store.firstSpend = open
                store.showingCompletion = false
            }
        } else {
            switch setup.step {
            case .welcome:
                primary("Começar") { setup.step = .currencies }
            case .currencies, .main:
                primary("Continuar") {
                    if setup.step == .currencies && setup.selected.count > 1 { setup.step = .main }
                    else { saveCurrencies() }
                }.disabled(setup.selected.isEmpty)
            case .income, .expenses:
                let kind = setup.step == .income ? "income" : "expense"
                let next: Setup.Step = setup.step == .income ? .expenses : store.local ? .backup : .daily
                primary("Continuar") { setup.step = next }
                    .disabled(!store.ledger.template.contains { $0.kind == kind })
                Button("Pular") { setup.step = next }
            case .backup:
                primary("Ativar o backup") { chooseBackup(true) }
                Button("Agora não") { chooseBackup(false) }
            case .daily:
                primary(current == nil ? "Criar \(month.name.lowercased())" : "Concluir") {
                    Task { await store.run { try await store.finishSetup(month: month) } }
                }
                if current == nil {
                    Button("Agora não") { Task { await store.run { try await store.finishSetup(month: nil) } } }
                }
            }
        }
    }

    private func primary(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).frame(maxWidth: .infinity).foregroundStyle(.black)
        }.buttonStyle(.glassProminent).controlSize(.large).tint(.gold)
    }

    private func saveCurrencies() {
        Task {
            if await store.run({
                let values = try setup.currencies(in: store.ledger)
                if Set(store.ledger.enabled) != Set(setup.selected) || setup.main != store.ledger.main {
                    try await store.setCurrencies(values)
                }
            }) { setup.step = .income }
        }
    }

    private func chooseBackup(_ enabled: Bool) {
        do {
            try store.setBackup(enabled)
            setup.step = .daily
        } catch { store.error = error.localizedDescription }
    }
}
