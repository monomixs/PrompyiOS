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
            SecureField("Backup password", text: $password)
            Button {
                Task { if await authenticate(vault ? "Export the vault" : "Export prompts") { export() } }
            } label: {
                RowLabel(title: vault ? "Export Vault" : "Export Prompts", detail: "Save a password-protected ZIP", icon: "square.and.arrow.up")
            }.disabled(password.isEmpty)
            if let file { ShareLink("Save Backup File", item: file) }
            Button { importing = true } label: {
                RowLabel(title: vault ? "Import Vault" : "Import Prompts", detail: "Restore from a ZIP backup", icon: "square.and.arrow.down")
            }
        } header: { SectionTitle(vault ? "Vault Data" : "Data Management") } footer: {
            Text(message.isEmpty ? "For an encrypted import, enter its password first." : message)
        }
        .cardRows()
        .fileImporter(isPresented: $importing, allowedContentTypes: [.zip]) { result in
            if case .success(let url) = result {
                Task { if await authenticate("Import prompts") { load(url) } }
            }
        }
    }

    private func export() {
        let dir = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let zip = URL.temporaryDirectory.appending(path: "Prompy-Backup.zip")
        defer { try? fm.removeItem(at: dir) }
        do {
            for p in store.prompts where p.isVault == vault {
                let folder = dir.appending(path: p.id.uuidString)
                try fm.createDirectory(at: folder, withIntermediateDirectories: true)
                let info: [String: Any] = ["id": p.id.uuidString, "title": p.title, "content": p.content, "tags": p.tags,
                    "isVault": p.isVault, "createdAt": p.createdAt.timeIntervalSince1970 * 1000,
                    "images": p.images.map { "data:image/jpeg;base64," + $0.base64EncodedString() }]
                try JSONSerialization.data(withJSONObject: info).write(to: folder.appending(path: "prompt_info.txt"))
            }
            let ok = SSZipArchive.createZipFile(atPath: zip.path, withContentsOfDirectory: dir.path, keepParentDirectory: false,
                compressionLevel: -1, password: password, aes: true, progressHandler: nil)
            file = ok ? zip : nil
            message = ok ? "Backup ready." : "Backup failed."
        } catch { message = error.localizedDescription }
    }

    private func load(_ url: URL) {
        let access = url.startAccessingSecurityScopedResource()
        let dir = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { if access { url.stopAccessingSecurityScopedResource() }; try? fm.removeItem(at: dir) }
        do {
            try SSZipArchive.unzipFile(atPath: url.path, toDestination: dir.path, overwrite: true, password: password.isEmpty ? nil : password)
            var added = 0
            for case let f as URL in fm.enumerator(at: dir, includingPropertiesForKeys: nil) ?? .init() where f.lastPathComponent == "prompt_info.txt" {
                guard let j = try JSONSerialization.jsonObject(with: Data(contentsOf: f)) as? [String: Any] else { continue }
                var p = Prompt()
                p.title = j["title"] as? String ?? ""
                p.content = j["content"] as? String ?? ""
                p.tags = j["tags"] as? [String] ?? []
                p.isVault = vault || j["isVault"] as? Bool == true
                if let s = j["createdAt"] as? String, let d = Cloud.stamp.date(from: s) { p.createdAt = d }
                if let ms = j["createdAt"] as? Double { p.createdAt = Date(timeIntervalSince1970: ms / 1000) }
                p.images = (j["images"] as? [String] ?? []).compactMap { Data(base64Encoded: String($0.split(separator: ",").last ?? "")) }
                if p.images.isEmpty, let d = try? Data(contentsOf: f.deletingLastPathComponent().appending(path: "image.png")) { p.images = [d] }
                if store.prompts.contains(where: { $0.title == p.title && $0.content == p.content }) { continue }
                store.upsert(p); added += 1
            }
            message = "Imported \(added) prompts."
        } catch { message = "Couldn’t open the backup. Check the password." }
    }
}
