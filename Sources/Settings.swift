import SwiftUI

extension View {
    func nativeList() -> some View { modifier(NativeList()) }
}

/// Standard grouped background, or true black for AMOLED.
struct NativeList: ViewModifier {
    @AppStorage("look") private var look = "System"
    func body(content: Content) -> some View {
        content.scrollContentBackground(look == "AMOLED" ? .hidden : .automatic)
            .background(look == "AMOLED" ? Color.black : Color.clear)
    }
}

struct SettingsView: View {
    @AppStorage("accent") private var accent = "5856D6"
    @AppStorage("look") private var look = "System"
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var phase
    @State private var showVault = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ColorPicker(selection: Binding(get: { Color(hex: accent) }, set: { accent = $0.hex }), supportsOpacity: false) {
                        Label("Theme Color", systemImage: "paintpalette")
                    }
                    Button { accent = "5856D6" } label: { Label("Reset Theme Color", systemImage: "arrow.counterclockwise") }
                    Toggle(isOn: Binding(get: { scheme == .dark }, set: { look = $0 ? "Dark" : "Light" })) {
                        Label("Dark Mode", systemImage: "moon")
                    }
                    Toggle(isOn: Binding(get: { look == "AMOLED" }, set: { look = $0 ? "AMOLED" : "Dark" })) {
                        Label("AMOLED Dark", systemImage: "circle.fill")
                    }
                } header: { Text("Appearance") }
                Section {
                    Button { showVault = true } label: { Label("Secure Prompt Vault", systemImage: "lock.shield") }
                } header: { Text("Vault") }
                Section {
                    NavigationLink { AdvancedView() } label: { Label("Advanced Settings", systemImage: "slider.horizontal.3") }
                } header: { Text("System") }
                Section {
                    NavigationLink { AboutView() } label: { Label("Prompy", systemImage: "info.circle") }
                } header: { Text("About") }
            }
            .nativeList()
            .navigationTitle("Settings")
            .fullScreenCover(isPresented: $showVault) { VaultScreen() }
            .onChange(of: phase) { if phase == .background { showVault = false } }
        }
    }

}

struct AdvancedView: View {
    @AppStorage("appLock") private var appLock = false
    var body: some View {
        Form {
            Section {
                Toggle(isOn: Binding(get: { appLock }, set: { new in
                    Task { if await authenticate("Change app lock") { appLock = new } }
                })) { Label("App Entry Lock", systemImage: "faceid") }
            } header: { Text("System Security") }
            PINSection()
            BackupSection(vault: false)
            CloudSection(vaultOnly: false)
            Section { NavigationLink("Sync Console") { ConsoleView() } }
        }.nativeList().navigationTitle("Advanced Settings").navigationBarTitleDisplayMode(.inline)
    }
}

struct VaultSettingsView: View {
    var body: some View {
        Form {
            BackupSection(vault: true)
            CloudSection(vaultOnly: true)
        }.nativeList().navigationTitle("Vault Settings").navigationBarTitleDisplayMode(.inline)
    }
}

struct AboutView: View {
    var body: some View {
        Form {
            item("Privacy First", "Prompts are stored on this device. Cloud sync only runs when you start it.", "hand.raised")
            item("Secure Vault", "Private prompts sit behind Face ID or your passcode.", "lock.shield")
            item("Cloud Backup via Backendless", "Optionally sync with your own Backendless account.", "icloud")
            item("Organized Flow", "Tag, search and sort your prompts.", "tag")
        }.nativeList().navigationTitle("About").navigationBarTitleDisplayMode(.inline)
    }

    private func item(_ title: String, _ detail: String, _ icon: String) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
        } icon: { Image(systemName: icon) }
    }
}
