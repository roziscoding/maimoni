import GoogleSignIn
import SwiftUI

extension Color {
    static let gold = Color(red: 250/255, green: 204/255, blue: 21/255)
    static let accent = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 250/255, green: 204/255, blue: 21/255, alpha: 1)
            : UIColor(red: 120/255, green: 86/255, blue: 0, alpha: 1)
    })
}

@main
struct MaimoniApp: App {
    @AppStorage("appearance") private var appearance = "system"
    @State private var store = Store()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            Root()
                .environment(store)
                .preferredColorScheme(appearance == "dark" ? .dark : appearance == "light" ? .light : nil)
                .environment(\.locale, portuguese)
                .tint(.accent)
                .onOpenURL { url in _ = GIDSignIn.sharedInstance.handle(url) }
                .task {
                    #if DEBUG && targetEnvironment(simulator)
                    if Store.preview,
                       let encoded = ProcessInfo.processInfo.environment["MAIMONI_PREVIEW"],
                       let data = Data(base64Encoded: encoded) {
                        await store.run { try await store.importLocal(Ledger.imported(data), backup: false) }
                        return
                    }
                    #endif
                    if store.signedIn { await store.run { try await store.load() } }
                }
                .task(id: phase) {
                    guard phase == .active else { return }
                    while !Task.isCancelled {
                        await store.retrySignouts()
                        do { try await Task.sleep(for: .seconds(30)) } catch { return }
                        store.retryIfNeeded()
                    }
                }
                .onChange(of: phase) {
                    if phase == .active {
                        store.date = .now
                        store.sync()
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
                    store.date = .now
                }
        }
    }
}

struct Root: View {
    @Environment(Store.self) private var store

    var body: some View {
        Group {
            if Store.preview && !store.signedIn {
                if store.busy { ProgressView() }
                else { Text("Abra a prévia com mise run ios:preview.") }
            } else if !store.signedIn {
                Welcome()
            } else if !store.loaded {
                if store.busy { ProgressView("Carregando…") }
                else {
                    ContentUnavailableView {
                        Label("Dados indisponíveis", systemImage: "wifi.exclamationmark")
                    } actions: {
                        Button("Tentar novamente") { Task { await store.run { try await store.load() } } }
                        Button("Sair") { Task { await store.run { try await store.logout() } } }
                    }
                }
            } else if store.needsSetup {
                Onboarding(ledger: store.ledger, local: store.local)
            } else if store.ledger.enabled.isEmpty {
                NavigationStack { CurrencySettings() }
            } else {
                TabView {
                    Tab("Hoje", systemImage: "sun.max") { NavigationStack { Today() } }
                    Tab("Meses", systemImage: "calendar") { NavigationStack { Months() } }
                    Tab("Modelo", systemImage: "list.bullet.rectangle") { NavigationStack { Plan(monthID: nil) } }
                }
                .safeAreaInset(edge: .top, spacing: 0) { SyncStatus() }
                .id(store.local)
            }
        }
        .storeErrors()
    }
}

extension View {
    func storeErrors() -> some View { modifier(StoreErrors()) }
}

private struct StoreErrors: ViewModifier {
    @Environment(Store.self) private var store
    func body(content: Content) -> some View {
        content.alert("Maimoni", isPresented: Binding(
            get: { store.error != nil }, set: { if !$0 { store.error = nil } }
        )) { Button("OK") {} } message: { Text(store.error ?? "") }
    }
}

struct AddButton: View {
    let title: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: "plus")
                Text(title)
            }.font(.subheadline.weight(.semibold)).foregroundStyle(.black)
        }
        .buttonStyle(.glassProminent)
        .tint(.gold)
    }
}

struct CurrencySettings: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var values: [Currency] = []

    var body: some View {
        Form {
            Section("Moedas") {
                ForEach($values) { $value in
                    Toggle(value.currency, isOn: $value.enabled).disabled(value.main)
                        .swipeActions {
                            if !value.main {
                                Button("Remover", role: .destructive) {
                                    let code = value.currency
                                    let ledger = store.ledger
                                    if ledger.template.contains(where: { $0.currency == code }) || ledger.months.contains(where: {
                                        $0.mainCurrency == code || $0.items.contains { $0.currency == code } ||
                                        $0.spends.contains { $0.currency == code }
                                    }) { store.error = Failure.inUse.localizedDescription }
                                    else { values.removeAll { $0.currency == code } }
                                }
                            }
                        }
                }
                if !values.isEmpty {
                    Picker("Principal", selection: Binding(
                        get: { values.first(where: \.main)?.currency ?? "" },
                        set: { code in
                            for i in values.indices { values[i].main = values[i].currency == code }
                        }
                    )) {
                        ForEach(values.filter(\.enabled)) { Text($0.currency).tag($0.currency) }
                    }
                }
            }
            Section("Adicionar moeda") {
                let setup = Setup(ledger: store.ledger, local: store.local)
                ForEach(setup.options(matching: search).filter { !values.map(\.currency).contains($0) }, id: \.self) { code in
                    Button(code + " · " + Currency.name(code), systemImage: "plus.circle") {
                        values.append(Currency(currency: code, main: values.isEmpty))
                        search = ""
                    }
                }
            }
        }
        .searchable(text: $search, prompt: "Buscar moeda")
        .navigationTitle(values.isEmpty ? "Escolha sua moeda" : "Moedas")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Salvar", systemImage: "checkmark") {
                    Task { if await store.run({ try await store.setCurrencies(values) }) { dismiss() } }
                }.disabled(values.isEmpty)
            }
        }
        .disabled(store.busy)
        .onAppear { values = store.ledger.currencies }
    }
}
