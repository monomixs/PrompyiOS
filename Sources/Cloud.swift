import SwiftUI
import ZipArchive

/// Backendless sync, using the same folders and ZIP layout as the Android app.
@MainActor @Observable final class Cloud {
    var log: [String] = []
    var status = "" {
        didSet { if !status.isEmpty { log.append("\(Date.now.formatted(date: .omitted, time: .standard))  \(status)") } }
    }
    var busy = false
    static let defaultApp = "A2151141-C723-467B-B96A-6FB8C341314B"

    private var key: String { (UserDefaults.standard.string(forKey: "blKey") ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
    private var base: String {
        let id = (UserDefaults.standard.string(forKey: "blApp") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return "https://api.backendless.com/\(id.isEmpty ? Self.defaultApp : id)/\(key)/files"
    }
    static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd_HH:mm:ss"
        return f
    }()
    private struct Remote: Decodable { let name: String; let publicUrl: String? }
    private struct Failure: LocalizedError { let errorDescription: String? }

    private func check(_ r: URLResponse) throws {
        let code = (r as? HTTPURLResponse)?.statusCode ?? 0
        if !(200..<300).contains(code) { throw Failure(errorDescription: "Server returned \(code).") }
    }

    func upload(_ prompts: [Prompt]) async {
        guard !busy else { return }
        guard !key.isEmpty else { status = "Add your REST API key in Settings first."; return }
        busy = true; defer { busy = false }
        var done = 0, failure = ""
        for (i, p) in prompts.enumerated() {
            status = "Uploading \(i + 1) of \(prompts.count)…"
            do { try await send(p); done += 1 } catch { failure = error.localizedDescription; status = "\(p.title): \(failure)" }
        }
        status = failure.isEmpty ? "Uploaded \(done) prompts." : "Uploaded \(done) of \(prompts.count). \(failure)"
    }

    private func send(_ p: Prompt) async throws {
        let fm = FileManager.default
        let dir = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let zip = dir.appendingPathExtension("zip")
        defer { try? fm.removeItem(at: dir); try? fm.removeItem(at: zip) }
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)

        var files: [String] = []
        for (i, data) in p.images.enumerated() {
            let file = "image_\(i + 1).\(data.first == 0x89 ? "png" : "jpg")"
            try data.write(to: dir.appending(path: file))
            files.append(file)
        }
        let id = p.remoteID ?? p.id.uuidString
        let record: [String: Any] = ["promptId": id, "title": p.title, "content": p.content, "tags": p.tags,
            "imageFiles": files, "imageFile": files.first as Any? ?? NSNull(),
            "isVault": p.isVault, "createdAt": Self.stamp.string(from: p.createdAt)]
        try JSONSerialization.data(withJSONObject: record).write(to: dir.appending(path: "prompt.json"))
        guard SSZipArchive.createZipFile(atPath: zip.path, withContentsOfDirectory: dir.path) else {
            throw Failure(errorDescription: "Couldn’t pack a prompt.")
        }

        let safe = p.title.replacingOccurrences(of: "[^a-zA-Z0-9_-]+", with: "_", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        let name = "\(safe.isEmpty ? "prompt" : String(safe.prefix(40)))_\(id).zip"
        guard let url = URL(string: "\(base)/prompts/\(p.isVault ? "vault" : "normal")/\(name)?overwrite=true") else {
            throw Failure(errorDescription: "Check your App ID and key.")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        let boundary = UUID().uuidString
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        var body = Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(name)\"\r\nContent-Type: application/zip\r\n\r\n".utf8)
        body.append(try Data(contentsOf: zip))
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        let (_, response) = try await URLSession.shared.upload(for: request, from: body)
        try check(response)
    }

    private func list(_ folder: String) async throws -> [Remote] {
        var all: [Remote] = []
        while true {
            guard let url = URL(string: "\(base)/prompts/\(folder)?pageSize=100&offset=\(all.count)&pattern=*.zip&sub=false") else {
                throw Failure(errorDescription: "Check your App ID and key.")
            }
            let (data, response) = try await URLSession.shared.data(from: url)
            if (response as? HTTPURLResponse)?.statusCode == 404 { return all }
            try check(response)
            let page = try JSONDecoder().decode([Remote].self, from: data)
            all += page
            if page.count < 100 { return all }
        }
    }

    func fetch(into store: Store) async {
        guard !busy else { return }
        guard !key.isEmpty else { status = "Add your REST API key in Settings first."; return }
        busy = true; defer { busy = false }
        do {
            status = "Checking the cloud…"
            let files = try await list("normal").map { ($0, "normal") } + list("vault").map { ($0, "vault") }
            var added = 0, moved = 0, failed = 0
            for (i, (file, folder)) in files.enumerated() {
                status = "Fetching \(i + 1) of \(files.count)…"
                do {
                    let fallback = "\(base)/prompts/\(folder)/\(file.name)"
                    guard let url = URL(string: file.publicUrl ?? fallback) else { failed += 1; continue }
                    let (data, response) = try await URLSession.shared.data(from: url)
                    try check(response)
                    var p = try unpack(data, vault: folder == "vault")
                    let id = p.remoteID ?? ""
                    if let old = store.prompts.first(where: { ($0.remoteID ?? $0.id.uuidString) == id }) {
                        // A copy in both folders is ambiguous, so leave the local one where it is.
                        let copies = files.filter { $0.0.name.hasSuffix("_\(id).zip") }.count
                        if old.isVault != p.isVault && copies < 2 {
                            var m = old; m.isVault = p.isVault; store.upsert(m); moved += 1
                        }
                    } else {
                        if let uuid = UUID(uuidString: id) { p.id = uuid }
                        store.upsert(p); added += 1
                    }
                } catch { failed += 1; status = "\(file.name): \(error.localizedDescription)" }
            }
            status = "Added \(added), moved \(moved)" + (failed > 0 ? ", \(failed) failed." : ".")
        } catch { status = error.localizedDescription }
    }

    private func unpack(_ data: Data, vault: Bool) throws -> Prompt {
        let fm = FileManager.default
        let dir = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let zip = dir.appendingPathExtension("zip")
        defer { try? fm.removeItem(at: dir); try? fm.removeItem(at: zip) }
        try data.write(to: zip)
        try SSZipArchive.unzipFile(atPath: zip.path, toDestination: dir.path, overwrite: true, password: nil)
        let json = try Data(contentsOf: dir.appending(path: "prompt.json"))
        guard let j = try JSONSerialization.jsonObject(with: json) as? [String: Any],
              let id = (j["promptId"] ?? j["id"]) as? String else { throw Failure(errorDescription: "Bad backup file.") }
        var p = Prompt()
        p.remoteID = id
        p.title = j["title"] as? String ?? ""
        p.content = j["content"] as? String ?? ""
        p.tags = j["tags"] as? [String] ?? []
        p.isVault = vault || j["isVault"] as? Bool == true
        if let s = j["createdAt"] as? String, let d = Self.stamp.date(from: s) { p.createdAt = d }
        let names = j["imageFiles"] as? [String] ?? (j["imageFile"] as? String).map { [$0] } ?? []
        p.images = names.compactMap { try? Data(contentsOf: dir.appending(path: ($0 as NSString).lastPathComponent)) }
        return p
    }
}

struct CloudSection: View {
    let vaultOnly: Bool
    @Environment(Store.self) private var store
    @Environment(Cloud.self) private var cloud
    @AppStorage("blKey") private var key = ""
    @AppStorage("blApp") private var app = ""
    @State private var choosing = false
    @State private var wiping = false

    var body: some View {
        Section {
            Button {
                if vaultOnly { upload { $0.isVault } } else { choosing = true }
            } label: {
                Label(vaultOnly ? "Upload Vault to Cloud" : "Upload Prompts", systemImage: "icloud.and.arrow.up")
            }
                .disabled(cloud.busy || store.prompts.isEmpty)
                .confirmationDialog("What should be uploaded?", isPresented: $choosing, titleVisibility: .visible) {
                    Button("Library") { upload { !$0.isVault } }
                    Button("Vault") { upload { $0.isVault } }
                    Button("Both") { upload { _ in true } }
                }
            Button {
                Task { if await authenticate("Fetch prompts, including the vault") { await cloud.fetch(into: store) } }
            } label: {
                Label("Fetch from Cloud", systemImage: "icloud.and.arrow.down")
            }.disabled(cloud.busy)
        } header: { Text("Cloud Sync") } footer: { Text(cloud.status) }

        if !vaultOnly {
        Section {
            TextField("App ID (blank uses the default)", text: $app).autocorrectionDisabled()
            SecureField("REST API key", text: $key)
        } header: { Text("API Configuration") }

        Section {
            Button("Delete All Local Data", systemImage: "trash", role: .destructive) { wiping = true }
                .disabled(cloud.busy)
                .confirmationDialog("Delete every prompt and setting on this device?", isPresented: $wiping, titleVisibility: .visible) {
                    Button("Delete Everything", role: .destructive) {
                        Task {
                            guard await authenticate("Delete all data") else { return }
                            store.deleteAll()
                            for k in ["appLock", "accent", "look", "blKey", "blApp", "appBio", "vaultBio"] { UserDefaults.standard.removeObject(forKey: k) }
                            PIN.set("app", nil); PIN.set("vault", nil)
                        }
                    }
                }
        }
        }
    }

    private func upload(_ include: @escaping (Prompt) -> Bool) {
        Task {
            let chosen = store.prompts.filter(include)
            if chosen.contains(where: \.isVault), !(await authenticate("Upload vault prompts")) { return }
            await cloud.upload(chosen)
        }
    }
}
