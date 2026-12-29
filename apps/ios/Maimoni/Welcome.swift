import AuthenticationServices
import CryptoKit
import GoogleSignIn
import SwiftUI
import UniformTypeIdentifiers

struct Welcome: View {
    @Environment(Store.self) private var store
    @State private var importing = false
    @State private var imported: Ledger?
    @State private var confirmImport = false
    @State private var backup = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("maimoni").font(.largeTitle.bold())
                    Text("Organize as contas do mês e veja quanto você pode gastar por dia.")
                        .font(.title3).foregroundStyle(.secondary)
                    Button {
                        Task { await store.run { try await store.useLocal() } }
                    } label: {
                        Text("Usar sem conta").frame(maxWidth: .infinity).foregroundStyle(.black)
                    }
                    .buttonStyle(.glassProminent).tint(.gold).controlSize(.large).padding(.top, 24)
                    Text("Seus dados ficam neste iPhone.").font(.subheadline).foregroundStyle(.secondary)
                    Button("Tenho um arquivo exportado") { importing = true }
                    Divider().padding(.vertical, 12)
                    NavigationLink { Login() } label: {
                        Text("Entrar com uma conta").frame(maxWidth: .infinity)
                    }.buttonStyle(.glass).controlSize(.large)
                    NavigationLink("Criar conta") { Login(registering: true) }
                    Text("Com uma conta, você também pode usar o maimoni pelo navegador e em outros dispositivos.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    if store.busy { ProgressView() }
                }.padding(24).padding(.top, 48)
            }
            .disabled(store.busy)
            .background(LinearGradient(colors: [.gold.opacity(0.2), Color(.systemGroupedBackground)],
                                       startPoint: .top, endPoint: .center).ignoresSafeArea())
            .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
                do {
                    let url = try result.get()
                    let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    imported = try Ledger.imported(Data(contentsOf: url))
                    confirmImport = true
                } catch { store.error = error.localizedDescription }
            }
            .alert("Importar orçamento?", isPresented: $confirmImport) {
                Button("Cancelar", role: .cancel) { imported = nil }
                Button("Importar", role: .destructive) { backup = true }
            } message: {
                Text("O arquivo substituirá os dados locais desta versão do app. Sua conta não será alterada.")
            }
            .confirmationDialog("Incluir os dados no backup do iCloud deste iPhone?", isPresented: $backup, titleVisibility: .visible) {
                Button("Incluir no backup") { restore(true) }
                Button("Agora não") { restore(false) }
                Button("Cancelar", role: .cancel) { imported = nil }
            }
        }
    }

    private func restore(_ enabled: Bool) {
        guard let imported else { return }
        Task { await store.run { try await store.importLocal(imported, backup: enabled) } }
    }
}

private struct ImportChoice: View {
    @Environment(Store.self) private var store
    @State private var replacement: Store.ImportStrategy?
    @State private var document: ExportFile?
    @State private var exporting = false
    @State private var confirming = false

    var body: some View {
        VStack(spacing: 18) {
            Text("Essa conta já tem dados").font(.title2.bold())
            Text("Ao combinar, reunimos os lançamentos de cada mês. Para o mesmo registro, vale a versão da conta.")
                .foregroundStyle(.secondary)
            if let replacement {
                let remote = replacement == .local
                Text(remote ? "Substituir os dados da conta pelos deste iPhone?" : "Substituir os dados deste iPhone pelos da conta?")
                    .font(.headline)
                Button(remote ? "Exportar dados da conta" : "Exportar dados deste iPhone") {
                    Task {
                        exporting = await store.run {
                            document = ExportFile(data: try await store.exportBeforeReplacing(replacement))
                        }
                    }
                }.buttonStyle(.glass)
                Button("Continuar sem exportar") { confirming = true }
                Button("Voltar") { self.replacement = nil }
            } else {
                Button("Combinar os dados") { Task { await store.run { try await store.transfer(.merge) } } }
                    .buttonStyle(.glassProminent).tint(.gold).foregroundStyle(.black)
                Button("Substituir os dados da conta pelos deste iPhone") { replacement = .local }
                Button("Substituir os dados deste iPhone pelos da conta") { replacement = .account }
                Button("Cancelar", role: .cancel) { store.cancelImport() }
            }
        }
        .fileExporter(isPresented: $exporting, document: document, contentType: .json, defaultFilename: "maimoni") { result in
            switch result {
            case .success: confirming = true
            case .failure(let error): store.error = error.localizedDescription
            }
        }
        .alert(replacement == .local ? "Substituir os dados da conta?" : "Substituir os dados deste iPhone?", isPresented: $confirming) {
            Button("Cancelar", role: .cancel) {}
            Button("Substituir", role: .destructive) {
                if let replacement { Task { await store.run { try await store.transfer(replacement) } } }
            }
        } message: {
            Text(replacement == .local ? "Só ficarão os dados deste iPhone. Não dá para desfazer." : "Só ficarão os dados da conta. Não dá para desfazer.")
        }
    }
}

struct Login: View {
    @State var registering = false
    @State private var name = ""
    @Environment(Store.self) private var store
    @Environment(\.colorScheme) private var scheme
    @State private var email = ""
    @Environment(\.authorizationController) private var authorization
    @State private var resetting = false
    @State private var sent = false
    @State private var password = ""
    @State private var visible = false
    @FocusState private var passwordFocused: Bool
    @State private var providers: [String]?
    @State private var retry = false
    @State private var nonce: String?
    private let providerHeight: CGFloat = 48

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                if store.needsRecovery {
                    Text("Há alterações pendentes na conta").font(.headline)
                    Text("Abra a conta para sincronizar ou revisar as alterações. Seu orçamento sem conta ficará separado. Depois, escolha “Sair” e “Usar sem conta” para retomar a transferência.")
                    Button("Abrir conta sem transferir") { Task { await store.run { try store.recoverAccount() } } }
                    Button("Cancelar", role: .cancel) { store.cancelImport() }
                } else if store.choosingImport {
                    ImportChoice()
                } else {
                    form
                }
                if store.busy { ProgressView() }
            }
            .frame(maxWidth: 420)
            .padding(24)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.center, for: .alignment)
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(store.choosingImport ? "Usar com uma conta" : registering ? "Criar conta" : "Entrar")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(store.busy || store.choosingImport || store.needsRecovery)
        .toolbar(.hidden, for: .tabBar)
        .background(Color(.systemGroupedBackground))
        .disabled(store.busy || nonce != nil)
        .alert("Recuperar senha", isPresented: $resetting) {
            TextField("E-mail", text: $email).keyboardType(.emailAddress).textInputAutocapitalization(.never)
            Button("Cancelar", role: .cancel) {}
            Button("Enviar link") {
                Task { sent = await store.run { try await store.resetPassword(email.trimmingCharacters(in: .whitespaces)) } }
            }.disabled(!email.contains("@"))
        } message: { Text("Informe o e-mail da conta para receber um link de recuperação.") }
        .alert("Confira seu e-mail", isPresented: $sent) {
            Button("OK") {}
        } message: { Text("Se houver uma conta com esse e-mail, você receberá um link válido por uma hora.") }
        .task(id: retry) {
            guard !retry else { return }
            do { providers = try await store.providers() }
            catch { if !Task.isCancelled { retry = true } }
        }
    }

    @ViewBuilder private var form: some View {
        if store.local {
            Text("Vamos levar os dados deste iPhone para a conta. Se ela já tiver dados, você escolhe o que manter.")
                .foregroundStyle(.secondary)
        }
        if let providers {
            if providers.contains("apple") {
                SignInWithAppleButton(.signIn) { request in
                    let raw = UUID().uuidString + UUID().uuidString
                    nonce = raw
                    request.requestedScopes = [.email, .fullName]
                    request.nonce = SHA256.hash(data: Data(raw.utf8)).map { String(format: "%02x", $0) }.joined()
                } onCompletion: { result in
                    apple(result)
                }
                .signInWithAppleButtonStyle(scheme == .dark ? .white : .black)
                .frame(maxWidth: .infinity).frame(height: providerHeight).clipShape(.capsule)
            }
            if providers.contains("google") {
                Button {
                    Task { await store.run { try await google() } }
                } label: {
                    HStack(spacing: 12) {
                        Image(uiImage: UIImage(contentsOfFile: Bundle.main.bundleURL.appending(path: "google-g.png").path)!)
                            .renderingMode(.original).resizable()
                            .frame(width: 20, height: 20).accessibilityHidden(true)
                        Text("Entrar com o Google")
                            .font(.custom("GoogleSans-Regular", fixedSize: 14).weight(.medium))
                            .frame(height: 20)
                            .lineLimit(1)
                    }
                    .foregroundStyle(Color(white: 31 / 255))
                    .padding(.horizontal, 16)
                    .frame(maxWidth: .infinity).frame(height: providerHeight)
                    .background(.white, in: .capsule)
                    .overlay {
                        Capsule().strokeBorder(Color(red: 116/255, green: 119/255, blue: 117/255), lineWidth: 1)
                    }
                    .contentShape(.capsule)
                }.buttonStyle(.plain)
            }
            if providers.contains("apple") || providers.contains("google") {
                HStack { Divider().frame(height: 1); Text("ou").foregroundStyle(.secondary); Divider().frame(height: 1) }
            }
        } else if retry {
            Button("Tentar carregar opções de login novamente") { retry = false }
        } else { ProgressView() }
        VStack(spacing: 16) {
            if registering {
                TextField("Nome", text: $name).textContentType(.name).textInputAutocapitalization(.words)
                Divider()
            }
            TextField("E-mail", text: $email).textContentType(.username).keyboardType(.emailAddress)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            Divider()
            HStack {
                Group {
                    if visible { TextField("Senha", text: $password) }
                    else { SecureField("Senha", text: $password) }
                }
                .textContentType(registering ? .newPassword : .password).textInputAutocapitalization(.never).autocorrectionDisabled()
                .focused($passwordFocused)
                Button {
                    let editing = passwordFocused
                    visible.toggle()
                    if editing { Task { @MainActor in passwordFocused = true } }
                } label: {
                    Image(systemName: visible ? "eye.slash" : "eye").frame(width: 44, height: 44)
                }.accessibilityLabel(visible ? "Ocultar senha" : "Mostrar senha")
            }
        }.padding(20).background(.background, in: .rect(cornerRadius: 22))
        if registering {
            Text("Use de 8 a 128 caracteres na senha.").font(.footnote).foregroundStyle(.secondary)
        }
        Button {
            Task {
                await store.run {
                    try await store.login(email: email.trimmingCharacters(in: .whitespaces), password: password,
                                          name: registering ? name.trimmingCharacters(in: .whitespacesAndNewlines) : nil)
                }
            }
        } label: {
            Text(registering ? "Criar conta" : "Entrar").frame(maxWidth: .infinity).foregroundStyle(.black)
        }
        .buttonStyle(.glassProminent).controlSize(.large).tint(.gold)
        .disabled(email.isEmpty || password.isEmpty || (registering &&
            (name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !(8...128).contains(password.utf16.count))))
        Button(registering ? "Já tenho uma conta" : "Criar conta") {
            registering.toggle()
            password = ""
            visible = false
        }
        if !registering {
            Button("Entrar com passkey", systemImage: "person.badge.key") {
                Task { await store.run { try await passkey() } }
            }.buttonStyle(.glass).controlSize(.large)
            Button("Esqueci minha senha") { resetting = true }
        }
    }

    private func passkey() async throws {
        let (domain, challenge, cookie) = try await store.passkeyOptions()
        let provider = ASAuthorizationPlatformPublicKeyCredentialProvider(relyingPartyIdentifier: domain)
        let request = provider.createCredentialAssertionRequest(challenge: challenge)
        func encode(_ data: Data) -> String {
            data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        }
        do {
            guard case .passkeyAssertion(let key) = try await authorization.performRequest(request, options: []) else {
                throw Failure.social
            }
            let id = encode(key.credentialID)
            try await store.login(assertion: [
                "id": id, "rawId": id, "type": "public-key", "clientExtensionResults": [String: String](),
                "response": ["authenticatorData": encode(key.rawAuthenticatorData), "signature": encode(key.signature),
                             "userHandle": encode(key.userID), "clientDataJSON": encode(key.rawClientDataJSON)]
            ], cookie: cookie)
        } catch let error as ASAuthorizationError where error.code == .canceled {
            return
        }
    }

    private func apple(_ result: Result<ASAuthorization, Error>) {
        defer { nonce = nil }
        do {
            guard let nonce, let credential = try result.get().credential as? ASAuthorizationAppleIDCredential,
                  let data = credential.identityToken, let token = String(data: data, encoding: .utf8) else {
                throw Failure.social
            }
            Task { await store.run { try await store.login(provider: "apple", token: token, nonce: nonce) } }
        } catch let error as ASAuthorizationError where error.code == .canceled {
            return
        } catch { store.error = Failure.social.localizedDescription }
    }

    private func google() async throws {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }),
              let presenter = scene.keyWindow?.rootViewController else { throw Failure.social }
        let token: String
        do {
            let result = try await GIDSignIn.sharedInstance.signIn(withPresenting: presenter)
            guard let value = result.user.idToken?.tokenString else { throw Failure.social }
            token = value
        } catch let error as NSError where error.domain == kGIDSignInErrorDomain && error.code == GIDSignInError.canceled.rawValue {
            return
        } catch { throw Failure.social }
        try await store.login(provider: "google", token: token)
    }
}
