import SwiftUI
import LocalAuthentication
import Security
import ZipArchive

enum PIN {
    private static func query(_ name: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "com.wedley.prompy", kSecAttrAccount as String: name]
    }
    static func get(_ name: String) -> String? {
        var q = query(name); q[kSecReturnData as String] = true
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
    static func set(_ name: String, _ value: String?) {
        SecItemDelete(query(name) as CFDictionary)
        guard let value else { return }
        var q = query(name)
        q[kSecValueData as String] = Data(value.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        SecItemAdd(q as CFDictionary, nil)
    }
}

/// Uses the PIN if one is set (with optional biometrics), otherwise the device's own lock.
struct LockView: View {
    let title: String
    let slot: String
    @Binding var unlocked: Bool
    @State private var entry = ""
    @State private var wrong = 0
    @State private var waiting = false

    private var biometrics: Bool { UserDefaults.standard.object(forKey: slot + "Bio") as? Bool ?? true }

    var body: some View {
        let pin = PIN.get(slot)
        ContentUnavailableView {
            Label(title, systemImage: "lock.fill")
        } description: {
            if waiting { Text("Too many tries. Wait 30 seconds.") }
        } actions: {
            if let pin {
                SecureField("4-digit PIN", text: $entry)
                    .keyboardType(.numberPad).multilineTextAlignment(.center)
                    .textFieldStyle(.roundedBorder).frame(width: 160).disabled(waiting)
                    .onChange(of: entry) {
                        guard entry.count >= 4 else { return }
                        if entry == pin { unlocked = true } else { wrong += 1 }
                        entry = ""
                        if wrong >= 5 {
                            waiting = true
                            Task { try? await Task.sleep(for: .seconds(30)); waiting = false; wrong = 0 }
                        }
                    }
                if biometrics {
                    Button("Use Face ID or Touch ID", systemImage: "faceid") {
                        Task { unlocked = (try? await LAContext().evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: title)) ?? false }
                    }
                }
            } else {
                Button("Unlock", systemImage: "faceid") { Task { unlocked = await authenticate(title) } }
                    .buttonStyle(.glassProminent).controlSize(.large)
            }
        }
    }
}

struct PINSection: View {
    @AppStorage("appBio") private var appBio = true
    @AppStorage("vaultBio") private var vaultBio = true
    @State private var slot = "app"
    @State private var entry = ""
    @State private var asking = false
    @State private var revision = 0

    var body: some View {
        Section {
            row("App PIN", "app")
            row("Vault PIN", "vault")
            Toggle("Biometric Unlock for App", isOn: $appBio)
            .alert("New 4-digit PIN", isPresented: $asking) {
                SecureField("PIN", text: $entry).keyboardType(.numberPad)
                Button("Save") {
                    if entry.count == 4, entry.allSatisfy(\.isNumber) { PIN.set(slot, entry); revision += 1 }
                }
                Button("Cancel", role: .cancel) {}
            } message: { Text("Enter exactly four digits.") }
            Toggle("Biometric Unlock for Vault", isOn: $vaultBio)
        } header: { Text("Security Credentials") } footer: {
            Text("Biometric switches apply when a PIN is set. Your device passcode can reset a forgotten PIN.")
        }
        .id(revision)
    }

    @ViewBuilder private func row(_ title: String, _ name: String) -> some View {
        let exists = PIN.get(name) != nil
        Button(exists ? "Change \(title)" : "Set \(title)") {
            Task { if await authenticate("Change \(title)") { slot = name; entry = ""; asking = true } }
        }
        if exists {
            Button("Remove \(title)", role: .destructive) {
                Task { if await authenticate("Remove \(title)") { PIN.set(name, nil); revision += 1 } }
            }
        }
    }
}

/// Writes prompts in the Android backup layout. An empty password means no encryption.
func makeBackup(_ prompts: [Prompt], password: String) throws -> URL? {
    let fm = FileManager.default
    let dir = URL.temporaryDirectory.appending(path: UUID().uuidString)
    let zip = URL.temporaryDirectory.appending(path: "Prompy-Backup.zip")
    defer { try? fm.removeItem(at: dir) }
    try? fm.removeItem(at: zip)
    for p in prompts {
        let folder = dir.appending(path: p.id.uuidString)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let info: [String: Any] = ["id": p.remoteID ?? p.id.uuidString, "title": p.title, "content": p.content, "tags": p.tags,
            "isVault": p.isVault, "createdAt": p.createdAt.timeIntervalSince1970 * 1000,
            "images": p.images.map { "data:image/jpeg;base64," + $0.base64EncodedString() }]
        try JSONSerialization.data(withJSONObject: info).write(to: folder.appending(path: "prompt_info.txt"))
    }
    let ok = SSZipArchive.createZipFile(atPath: zip.path, withContentsOfDirectory: dir.path, keepParentDirectory: false,
        compressionLevel: -1, password: password.isEmpty ? nil : password, aes: !password.isEmpty, progressHandler: nil)
    return ok ? zip : nil
}

struct ExportSheet: View {
    let prompts: [Prompt]
    @State private var password = ""
    @State private var file: URL?
    @State private var failed = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField("Password (optional)", text: $password).onChange(of: password) { file = nil }
                    Button("Create ZIP") {
                        Task {
                            if prompts.contains(where: \.isVault), !(await authenticate("Export vault prompts")) { return }
                            file = try? makeBackup(prompts, password: password)
                            failed = file == nil
                        }
                    }
                    if let file { ShareLink("Save or Share", item: file) }
                } footer: {
                    Text(failed ? "Export failed. Try again." : "Without a password, anyone with the file can read it.")
                }
            }
            .navigationTitle("Export \(prompts.count) Selected").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
    }
}

struct ConsoleView: View {
    @Environment(Cloud.self) private var cloud
    var body: some View {
        List(Array(cloud.log.enumerated()), id: \.offset) { Text($0.element).font(.footnote).textSelection(.enabled) }
            .overlay { if cloud.log.isEmpty { ContentUnavailableView("No Sync Activity", systemImage: "terminal") } }
            .navigationTitle("Sync Console")
            .toolbar {
                ShareLink(item: cloud.log.joined(separator: "\n")).disabled(cloud.log.isEmpty)
                Button("Clear", systemImage: "trash") { cloud.log = [] }
            }
    }
}
