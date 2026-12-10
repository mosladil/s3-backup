import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model

    @ViewState private var s3 = S3Config()
    @ViewState private var resticPath = ""
    @ViewState private var accessKeyID = ""
    @ViewState private var secretAccessKey = ""
    @ViewState private var password = ""
    @ViewState private var passwordConfirm = ""
    @ViewState private var hadPassword = false
    @ViewState private var storedPassword = ""
    @ViewState private var saveMessage: String?
    @ViewState private var loaded = false
    /// False while the keys are still locked: the fields are hidden and Save leaves the keys alone.
    @ViewState private var secretsLoaded = false
    @AppStorage(AppPreferences.showInDockKey, store: AppPreferences.defaults) private var showInDock = true
    @AppStorage(AppPreferences.showInMenuBarKey, store: AppPreferences.defaults) private var showInMenuBar = true

    var body: some View {
        @Bindable var model = model
        PageScaffold(title: "Settings") {
            Button("Save", systemImage: "checkmark") { save() }
                .buttonStyle(PillButtonStyle(kind: .primary))
                .keyboardShortcut("s")
                .help("Save settings")
        } content: {
        Form {
            Section {
                TextField("S3 endpoint URL", text: $s3.endpoint,
                          prompt: Text("https://<account>.eu.r2.cloudflarestorage.com"))
                TextField("Region", text: $s3.region,
                          prompt: Text(s3.effectiveRegion.isEmpty ? "Optional" : "Automatic (\(s3.effectiveRegion))"))
                TextField("Bucket", text: $s3.bucket, prompt: Text(s3.effectiveBucket.isEmpty ? "my-backups" : "\(s3.effectiveBucket) (from URL)"))
                TextField("Folder in bucket", text: $s3.prefix, prompt: Text("restic"))
                LabeledContent("Repository") {
                    Text(s3.isComplete ? s3.repository : "—")
                        .font(.callout.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                }
            } header: {
                Text("S3 Bucket")
            } footer: {
                Text("Paste the S3 API URL of any S3-compatible service. For Cloudflare R2, copy it from the bucket's Settings (it already contains your account ID, the EU jurisdiction and the bucket name) and use an R2 API token with Object Read & Write for the keys below.")
            }

            Section {
                if secretsLoaded {
                    TextField("Access key ID", text: $accessKeyID)
                    SecureField("Secret access key", text: $secretAccessKey)
                } else {
                    LockedRow { Task { await unlock() } }
                }
            } header: {
                Text("Credentials")
            } footer: {
                Text(SecretStore.usesSecureEnclave
                     ? "Encrypted on this Mac with a key in the Secure Enclave. Touch ID unlocks them once when the app starts; they are never in the app's settings file."
                     : "Stored in your login Keychain, never in the app's settings file.")
            }

            Section {
                if secretsLoaded {
                    SecureField("Repository password", text: $password)
                    if !hadPassword || password != storedPassword {
                        SecureField("Confirm password", text: $passwordConfirm)
                    }
                }
                LabeledContent("Status") {
                    HStack(spacing: 8) {
                        if model.repositoryStatus == .checking || model.isInitializing { ProgressView().controlSize(.small) }
                        Text(model.isInitializing ? "Initializing…" : model.repositoryStatus.label)
                            .foregroundStyle(statusColor)
                            .lineLimit(3)
                    }
                }
                HStack {
                    Button("Save and Check Connection") {
                        save(quiet: true)  // saving re-checks the repository
                    }
                        .buttonStyle(PillButtonStyle())
                        .disabled(model.isBusy)
                    if model.repositoryStatus == .notInitialized {
                        Button("Initialize Repository") { Task { await model.initializeRepository() } }
                            .buttonStyle(PillButtonStyle(kind: .primary))
                            .disabled(model.isBusy)
                    }
                }
            } header: {
                Text("restic Repository")
            } footer: {
                Text("restic encrypts every backup with this password. Keep a copy somewhere safe: without it your backups cannot be restored.")
            }

            Section {
                Toggle("Open at login", isOn: $model.launchAtLogin)
                Toggle("Show icon in Dock", isOn: $showInDock)
                    .disabled(showInDock && !showInMenuBar)
                Toggle("Show icon in menu bar", isOn: $showInMenuBar)
                    .disabled(showInMenuBar && !showInDock)
            } header: {
                Text("App")
            } footer: {
                Text("When opened at login, S3 Backup starts in the background without a window. At least one icon stays visible so you can open the app.")
            }

            Section("Schedule") {
                Text("Each folder has its own interval, set in Sources. Scheduled backups run while S3 Backup is open; it keeps running in the menu bar when you close the window.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                TextField("restic path", text: $resticPath, prompt: Text("Detect automatically"))
                LabeledContent("Using") {
                    Text(Restic.locate(customPath: resticPath)?.path ?? "Not found")
                        .font(.callout.monospaced())
                        .foregroundStyle(Restic.locate(customPath: resticPath) == nil ? Theme.failure : .secondary)
                }
            } header: {
                Text("restic")
            } footer: {
                Text("Install restic with `brew install restic`. Leave the path empty to look in Homebrew's usual locations.")
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        }
        .safeAreaInset(edge: .bottom) {
            if let saveMessage {
                Text(saveMessage)
                    .font(.callout)
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    .foregroundStyle(Theme.onAccent)
                    .background(Theme.accent, in: .capsule)
                    .padding(.bottom, 12)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .onAppear(perform: loadIfNeeded)
        .onChange(of: showInDock) { AppPreferences.applyDockPolicy() }
    }

    private var statusColor: Color {
        switch model.repositoryStatus {
        case .ready: Theme.success
        case .notInitialized, .locked: Theme.warning
        case .error: Theme.failure
        default: .secondary
        }
    }

    private func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        s3 = model.s3
        resticPath = model.resticPath
        loadSecrets()
    }

    private func loadSecrets() {
        guard let secrets = model.isDemo ? DemoMode.secrets : SecretStore.unlocked else { return }
        secretsLoaded = true
        accessKeyID = secrets.accessKeyID
        secretAccessKey = secrets.secretAccessKey
        password = secrets.repositoryPassword
        hadPassword = !password.isEmpty
        storedPassword = password
        passwordConfirm = password
    }

    @discardableResult
    private func save(quiet: Bool = false) -> Bool {
        if password != storedPassword && password != passwordConfirm {
            flash("The two passwords don't match.")
            return false
        }
        if secretsLoaded, !model.isDemo {
            do {
                try SecretStore.save(Secrets(accessKeyID: accessKeyID.trimmed,
                                             secretAccessKey: secretAccessKey.trimmed,
                                             repositoryPassword: password))
            } catch {
                model.lastError = error.localizedDescription
                return false
            }
        }
        hadPassword = !password.isEmpty
        storedPassword = password
        passwordConfirm = password
        model.updateSettings(s3: s3, resticPath: resticPath.trimmed)
        if !quiet { flash("Settings saved") }
        return true
    }

    private func unlock() async {
        await model.unlockAndConnect()
        loadSecrets()
    }

    private func flash(_ text: String) {
        withAnimation { saveMessage = text }
        Task {
            try? await Task.sleep(for: .seconds(2.5))
            withAnimation { saveMessage = nil }
        }
    }
}

/// Shown in place of the key fields while the keys are still locked.
private struct LockedRow: View {
    let unlock: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "touchid").font(.system(size: 18)).foregroundStyle(Theme.accent)
            Text("Keys are locked").foregroundStyle(Theme.text)
            Spacer()
            Button("Unlock", action: unlock).buttonStyle(PillButtonStyle(kind: .primary))
        }
    }
}
