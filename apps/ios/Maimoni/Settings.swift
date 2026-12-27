import SwiftUI
import UniformTypeIdentifiers

private struct ExportFile: FileDocument {
    static let readableContentTypes = [UTType.json]
    var data: Data

    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw Failure.invalidExport }
        self.data = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

private struct SharedExport: Identifiable, UIViewControllerRepresentable {
    let id: URL

    init(data: Data) throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        id = folder.appending(path: "maimoni-\(Date.now.ISO8601Format().prefix(10)).json")
        try data.write(to: id, options: [.atomic, .completeFileProtection])
    }

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [id], applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, _ in
            try? FileManager.default.removeItem(at: id.deletingLastPathComponent())
        }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

struct Settings: View {
    @Environment(Store.self) private var store
    @AppStorage("appearance") private var appearance = "system"
    @State private var share: SharedExport?
    @State private var exporting = false
    @State private var document: ExportFile?
    @State private var importing = false
    @State private var imported: Ledger?
    @State private var replacing = false
    @State private var allowPurge = false
    @State private var purging = false
    @State private var confirmation = ""
    @State private var leaving = false
    @State private var backup = false
    @State private var reviewing = false

    private var unsynced: Bool { !store.cache.pending.isEmpty || !store.cache.conflicts.isEmpty }

    var body: some View {
        Form {
            Section {
                if store.local {
                    Label("Usando sem conta", systemImage: "iphone")
                    Toggle("Incluir no backup do iCloud", isOn: Binding(
                        get: { store.cache.backup == true },
                        set: { value in
                            do { try store.setBackup(value) } catch { store.error = error.localizedDescription }
                        }
                    ))
                } else {
                    VStack(alignment: .leading) {
                        Text(store.name ?? "Minha conta").font(.headline)
                        if let email = store.email { Text(email).foregroundStyle(.secondary) }
                    }
                    NavigationLink("Sessões ativas") { Sessions() }
                    if !store.cache.pending.isEmpty {
                        Button("Sincronizar agora (\(store.cache.pending.count))") { Task { await store.refresh() } }
                    }
                    if !store.cache.conflicts.isEmpty { Button("Revisar alterações") { reviewing = true } }
                }
            }
            Section {
                NavigationLink { CurrencySettings() } label: {
                    LabeledContent("Moedas", value: store.ledger.main)
                }
                Picker("Aparência", selection: $appearance) {
                    Text("Sistema").tag("system")
                    Text("Clara").tag("light")
                    Text("Escura").tag("dark")
                }
            }
            Section("Dados") {
                Button("Exportar dados", systemImage: "folder") { export() }
                Button("Compartilhar arquivo", systemImage: "square.and.arrow.up") {
                    Task { await store.run { share = try SharedExport(data: await store.exportData()) } }
                }
                if store.local { Button("Importar arquivo", systemImage: "square.and.arrow.down") { importing = true } }
                if allowPurge {
                    Button("Apagar dados", role: .destructive) { confirmation = ""; purging = true }
                        .disabled(unsynced)
                }
            }
            Section {
                Link("Política de privacidade", destination: URL(string: "https://maimoni.roz.ninja/privacy")!)
                Text("No iPhone, as atualizações chegam pelo TestFlight.").font(.footnote).foregroundStyle(.secondary)
                let info = Bundle.main.infoDictionary
                LabeledContent("Versão", value: (info?["CFBundleShortVersionString"] as? String ?? "") +
                               " (" + (info?["CFBundleVersion"] as? String ?? "") + ")")
            }
            Button(store.local ? "Entrar com uma conta" : "Sair da conta", role: .destructive) { leaving = true }
        }
        .navigationTitle("Ajustes")
        .disabled(store.busy)
        .task { allowPurge = await store.canPurge() }
        .sheet(isPresented: $reviewing) { Review() }
        .sheet(item: $share) { $0 }
        .fileExporter(isPresented: $exporting, document: document, contentType: .json, defaultFilename: "maimoni") {
            if case .failure(let error) = $0 { store.error = error.localizedDescription }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            do {
                let url = try result.get()
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                imported = try Ledger.imported(Data(contentsOf: url))
                replacing = true
            } catch { store.error = error.localizedDescription }
        }
        .alert("Substituir todos os dados locais?", isPresented: $replacing) {
            Button("Cancelar", role: .cancel) { imported = nil }
            Button("Substituir", role: .destructive) {
                if let imported {
                    Task { await store.run { try await store.importLocal(imported, backup: store.cache.backup == true) } }
                }
            }
        } message: { Text("O arquivo substituirá os meses, o modelo e as moedas deste iPhone.") }
        .alert("Apagar todos os meses e o modelo?", isPresented: $purging) {
            TextField("apagar", text: $confirmation).textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("Cancelar", role: .cancel) {}
            Button("Apagar", role: .destructive) {
                Task { await store.run { try await store.purge() } }
            }.disabled(confirmation != "apagar")
        } message: { Text("As moedas serão mantidas. Digite apagar para confirmar. Esta ação é irreversível.") }
        .confirmationDialog(store.local ? "Sair do modo local?" : "Sair da conta?", isPresented: $leaving, titleVisibility: .visible) {
            if store.local {
                Button("Exportar dados") { export() }
                Button("Apagar dados locais e sair", role: .destructive) { Task { await store.run { try await store.leaveLocal() } } }
            } else if unsynced {
                Button("Sincronizar agora") { Task { await store.refresh() } }
                if !store.cache.conflicts.isEmpty { Button("Revisar alterações") { reviewing = true } }
                Button("Descartar alterações e sair", role: .destructive) {
                    Task { await store.run { try await store.logout(discard: true) } }
                }
            } else {
                Button("Sair e usar sem conta") { backup = true }
                Button("Sair", role: .destructive) { Task { await store.run { try await store.logout() } } }
            }
        } message: {
            if store.local { Text("Seus dados serão apagados deste iPhone. Exporte uma cópia antes de sair.") }
            else if unsynced { Text("Há alterações que ainda não foram sincronizadas.") }
            else { Text("Usar sem conta salva uma cópia neste iPhone e substitui os dados locais anteriores.") }
        }
        .confirmationDialog("Incluir a cópia no backup do iCloud?", isPresented: $backup, titleVisibility: .visible) {
            Button("Incluir no backup") { Task { await store.run { try await store.switchToLocal(backup: true) } } }
            Button("Agora não") { Task { await store.run { try await store.switchToLocal(backup: false) } } }
        }
    }

    private func export() {
        Task {
            exporting = await store.run { document = ExportFile(data: try await store.exportData()) }
        }
    }
}

private struct Sessions: View {
    @Environment(Store.self) private var store
    @State private var devices: [DeviceSession] = []
    @State private var selected: DeviceSession?
    @State private var confirming = false
    @State private var loading = true

    var body: some View {
        List {
            ForEach(devices) { device in
                Section(device.current ? "Este dispositivo" : "Outro dispositivo") {
                    Text(device.userAgent ?? "Sessão").font(.subheadline)
                    if let address = device.ipAddress { LabeledContent("IP", value: address) }
                    if let date = timestamp(device.createdAt) { LabeledContent("Início", value: date.formatted()) }
                    if !device.current {
                        Button("Encerrar sessão", role: .destructive) { selected = device; confirming = true }
                    }
                }
            }
            if devices.count > 1 {
                Button("Encerrar outras sessões", role: .destructive) { selected = nil; confirming = true }
            }
            if loading { ProgressView() }
            else if devices.isEmpty { Button("Tentar novamente") { Task { await reload() } } }
        }
        .navigationTitle("Sessões ativas")
        .task { await reload() }
        .refreshable { await reload() }
        .confirmationDialog(selected == nil ? "Encerrar todas as outras sessões?" : "Encerrar esta sessão?",
                            isPresented: $confirming, titleVisibility: .visible) {
            Button("Encerrar", role: .destructive) {
                Task {
                    if await store.run({ try await store.revoke(selected) }) { await reload() }
                }
            }
        }
    }

    private func reload() async {
        loading = true
        await store.run { devices = try await store.sessions() }
        loading = false
    }
}
