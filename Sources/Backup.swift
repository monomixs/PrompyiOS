import SwiftUI
import UniformTypeIdentifiers
import ZipArchive

/// Same layout as the Android app: one folder per prompt holding prompt_info.txt.
struct BackupSection: View {
    let vault: Bool
    @Environment(Store.self) private var store
    @State private var password = ""
    @State private var importing = false
    @State private var file: URL?
    @State private var message = ""
    private let fm = FileManager.default

    var body: some View {
        Section {
            SecureField("Password (optional)", text: $password).onChange(of: password) { file = nil }
            Button {
                Task { if await authenticate(vault ? "Export the vault" : "Export prompts") { export() } }
            } label: {
                Label(vault ? "Export Vault" : "Export Prompts", systemImage: "square.and.arrow.up")
            }
            if let file { ShareLink("Save Backup File", item: file) }
            Button { importing = true } label: {
                Label(vault ? "Import Vault" : "Import Prompts", systemImage: "square.and.arrow.down")
            }
        } header: { Text(vault ? "Vault Data" : "Data Management") } footer: {
            Text(message.isEmpty ? "Leave the password empty for an unencrypted ZIP. To import an encrypted one, enter its password." : message)
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.zip]) { result in
            if case .success(let url) = result {
                Task { if await authenticate("Import prompts") { load(url) } }
            }
        }
    }

    private func export() {
        do {
            file = try makeBackup(store.prompts.filter { $0.isVault == vault }, password: password)
            message = file == nil ? "Backup failed." : "Backup ready."
        } catch { message = error.localizedDescription }
    }

    private func load(_ url: URL) {
        let access = url.startAccessingSecurityScopedResource()
        let dir = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { if access { url.stopAccessingSecurityScopedResource() }; try? fm.removeItem(at: dir) }
        do {
            try SSZipArchive.unzipFile(atPath: url.path, toDestination: dir.path, overwrite: true, password: password.isEmpty ? nil : password)
            var added = 0
            for case let f as URL in fm.enumerator(at: dir, includingPropertiesForKeys: nil) ?? .init() where f.pathExtension.lowercased() == "txt" {
                guard let j = try? JSONSerialization.jsonObject(with: Data(contentsOf: f)) as? [String: Any],
                      j["title"] != nil || j["content"] != nil else { continue }
                var p = Prompt()
                p.title = j["title"] as? String ?? ""
                p.content = j["content"] as? String ?? ""
                p.tags = j["tags"] as? [String] ?? []
                p.isVault = vault || j["isVault"] as? Bool == true
                if let s = j["createdAt"] as? String, let d = Cloud.stamp.date(from: s) { p.createdAt = d }
                if let ms = j["createdAt"] as? Double { p.createdAt = Date(timeIntervalSince1970: ms / 1000) }
                p.images = (j["images"] as? [String] ?? []).compactMap { Data(base64Encoded: String($0.split(separator: ",").last ?? "")) }
                if p.images.isEmpty {
                    // Old app exports keep images as files beside the text file.
                    let siblings = (try? fm.contentsOfDirectory(at: f.deletingLastPathComponent(), includingPropertiesForKeys: nil)) ?? []
                    p.images = siblings.filter { ["png", "jpg", "jpeg", "webp", "gif"].contains($0.pathExtension.lowercased()) }
                        .sorted { $0.lastPathComponent < $1.lastPathComponent }.compactMap { try? Data(contentsOf: $0) }
                }
                if store.prompts.contains(where: { $0.title == p.title && $0.content == p.content }) { continue }
                store.upsert(p); added += 1
            }
            message = "Imported \(added) prompts."
        } catch { message = "Couldn’t open the backup. Check the password." }
    }
}
