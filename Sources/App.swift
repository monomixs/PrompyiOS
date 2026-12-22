import SwiftUI
import LocalAuthentication

struct Prompt: Codable, Identifiable, Hashable {
    var id = UUID()
    var title = ""
    var content = ""
    var tags: [String] = []
    var images: [Data] = []
    var isVault = false
    var createdAt = Date()
    var remoteID: String?
}

@Observable final class Store {
    private(set) var prompts: [Prompt] = []
    var error: String?
    private var canSave = true
    private let url = URL.documentsDirectory.appending(path: "prompts.json")

    init() {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        do { prompts = try JSONDecoder().decode([Prompt].self, from: Data(contentsOf: url)) }
        catch { canSave = false; self.error = "Couldn’t read your library. Nothing will be overwritten." }
    }
    func upsert(_ p: Prompt) {
        if let i = prompts.firstIndex(where: { $0.id == p.id }) { prompts[i] = p } else { prompts.append(p) }
        save()
    }
    func delete(_ p: Prompt) { prompts.removeAll { $0.id == p.id }; save() }
    func deleteAll() { prompts = []; canSave = true; save() }
    private func save() {
        guard canSave else { return }
        do { try JSONEncoder().encode(prompts).write(to: url, options: [.atomic, .completeFileProtection]) }
        catch { self.error = "Couldn’t save: \(error.localizedDescription)" }
    }
}

/// Face ID / Touch ID, falling back to the device passcode.
func authenticate(_ reason: String) async -> Bool {
    (try? await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
}

struct LockView: View {
    let title: String
    @Binding var unlocked: Bool
    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: "lock.fill")
        } actions: {
            Button("Unlock", systemImage: "faceid") { Task { unlocked = await authenticate(title) } }
                .buttonStyle(.glassProminent).controlSize(.large)
        }
    }
}

@main struct PrompyApp: App {
    @Environment(\.scenePhase) private var phase
    @AppStorage("appLock") private var appLock = false
    @AppStorage("accent") private var accent = "5856D6"
    @AppStorage("look") private var look = "System"
    @State private var store = Store()
    @State private var unlocked = false
    @State private var cloud = Cloud()

    var body: some Scene {
        WindowGroup {
            Group {
                if appLock && !unlocked {
                    LockView(title: "Prompy is Locked", unlocked: $unlocked)
                } else {
                    TabView {
                        Tab("Library", systemImage: "square.grid.2x2") { LibraryView() }
                        Tab("Settings", systemImage: "gear") { SettingsView() }
                        Tab(role: .search) { LibraryView(search: true) }
                    }
                }
            }
            .blur(radius: phase == .active ? 0 : 30)
            .tint(Color(hex: accent))
            .preferredColorScheme(look == "System" ? nil : look == "Light" ? .light : .dark)
            .environment(store)
            .environment(cloud)
            .alert("Storage Problem", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) {} message: { Text(store.error ?? "") }
            .onChange(of: phase) { if phase == .background { unlocked = false } }
        }
    }
}
extension Color {
    init(hex: String) {
        let v = UInt(hex, radix: 16) ?? 0x5856D6
        self.init(red: Double(v >> 16 & 255) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255)
    }
    var hex: String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0
        UIColor(self).getRed(&r, green: &g, blue: &b, alpha: nil)
        return [r, g, b].map { String(format: "%02X", Int(max(0, min(1, $0)) * 255)) }.joined()
    }
}
