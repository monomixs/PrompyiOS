import SwiftUI

/// Android-style row: icon tile, title, one line of explanation.
struct RowLabel: View {
    let title: String, detail: String, icon: String
    var chevron = false
    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: icon).frame(width: 40, height: 40).background(.tint.opacity(0.12), in: .rect(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.body.weight(.semibold)).foregroundStyle(.primary)
                Text(detail).font(.footnote).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if chevron { Image(systemName: "chevron.right").foregroundStyle(.tertiary) }
        }.contentShape(.rect)
    }
}

struct SectionTitle: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text.uppercased()).font(.caption.weight(.heavy)).kerning(1).foregroundStyle(.secondary) }
}

extension View {
    func cardRows() -> some View {
        listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 16, leading: 32, bottom: 16, trailing: 32))
            .listRowBackground(RoundedRectangle(cornerRadius: 16).fill(Color(.secondarySystemGroupedBackground))
                .stroke(Color(.separator), lineWidth: 1).padding(.horizontal, 16).padding(.vertical, 4))
    }
    func cardList() -> some View { modifier(CardList()) }
}

struct CardList: ViewModifier {
    @AppStorage("look") private var look = "System"
    func body(content: Content) -> some View {
        content.listStyle(.plain).scrollContentBackground(.hidden).buttonStyle(.borderless)
            .background(look == "AMOLED" ? Color.black : Color(.systemGroupedBackground))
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
            List {
                Section {
                    ColorPicker(selection: Binding(get: { Color(hex: accent) }, set: { accent = $0.hex }), supportsOpacity: false) {
                        RowLabel(title: "Theme Color", detail: "Customize the accent color", icon: "paintpalette")
                    }
                    Button { accent = "5856D6" } label: { RowLabel(title: "Reset Theme Color", detail: "Restore the default accent", icon: "arrow.counterclockwise") }
                    Toggle(isOn: Binding(get: { scheme == .dark }, set: { look = $0 ? "Dark" : "Light" })) {
                        RowLabel(title: "Dark Mode", detail: "Switch to a dark color scheme", icon: "moon")
                    }
                    Toggle(isOn: Binding(get: { look == "AMOLED" }, set: { look = $0 ? "AMOLED" : "Dark" })) {
                        RowLabel(title: "AMOLED Dark", detail: "Pure black for OLED displays", icon: "circle.fill")
                    }
                } header: { SectionTitle("Appearance") }.cardRows()
                Section {
                    Button { showVault = true } label: { RowLabel(title: "Secure Prompt Vault", detail: "Access your private prompts", icon: "lock.shield", chevron: true) }
                } header: { SectionTitle("Vault") }.cardRows()
                Section {
                    link("Advanced Settings", "Security, privacy and data options", "slider.horizontal.3") { AdvancedView() }
                } header: { SectionTitle("System") }.cardRows()
                Section {
                    link("Prompy", "About the app", "info.circle") { AboutView() }
                } header: { SectionTitle("About") }.cardRows()
            }
            .cardList()
            .navigationTitle("Settings")
            .fullScreenCover(isPresented: $showVault) { VaultScreen() }
            .onChange(of: phase) { if phase == .background { showVault = false } }
        }
    }

    private func link<V: View>(_ title: String, _ detail: String, _ icon: String, @ViewBuilder to: @escaping () -> V) -> some View {
        ZStack {
            RowLabel(title: title, detail: detail, icon: icon, chevron: true)
            NavigationLink(destination: to) { EmptyView() }.opacity(0)
        }
    }
}

struct AdvancedView: View {
    @AppStorage("appLock") private var appLock = false
    var body: some View {
        List {
            Section {
                Toggle(isOn: Binding(get: { appLock }, set: { new in
                    Task { if await authenticate("Change app lock") { appLock = new } }
                })) { RowLabel(title: "App Entry Lock", detail: "Require Face ID or passcode on startup", icon: "faceid") }
            } header: { SectionTitle("System Security") }.cardRows()
            BackupSection(vault: false)
            CloudSection(vaultOnly: false)
        }.cardList().navigationTitle("Advanced Settings").navigationBarTitleDisplayMode(.inline)
    }
}

struct VaultSettingsView: View {
    var body: some View {
        List {
            BackupSection(vault: true)
            CloudSection(vaultOnly: true)
        }.cardList().navigationTitle("Vault Settings").navigationBarTitleDisplayMode(.inline)
    }
}

struct AboutView: View {
    var body: some View {
        List {
            Section {
                RowLabel(title: "Privacy First", detail: "Prompts are stored on this device. Cloud sync only runs when you start it.", icon: "hand.raised")
                RowLabel(title: "Secure Vault", detail: "Private prompts sit behind Face ID or your passcode.", icon: "lock.shield")
                RowLabel(title: "Cloud Backup via Backendless", detail: "Optionally sync with your own Backendless account.", icon: "icloud")
                RowLabel(title: "Organized Flow", detail: "Tag, search and sort your prompts.", icon: "tag")
            }.cardRows()
        }.cardList().navigationTitle("About").navigationBarTitleDisplayMode(.inline)
    }
}
