import SwiftUI
import PhotosUI

struct LibraryView: View {
    var vault = false
    var search = false
    var close: (() -> Void)?
    @AppStorage("look") private var look = "System"
    @State private var selecting = false
    @State private var selection: Set<UUID> = []
    @State private var showVault = false
    @State private var confirmBulk = false
    @State private var exporting = false
    @Environment(\.scenePhase) private var phase
    @Environment(Store.self) private var store
    @Environment(Cloud.self) private var cloud
    @State private var query = ""
    @State private var picked: Set<String> = []
    @State private var sort = "Newest"
    @State private var editing: Prompt?
    @State private var deleting: Prompt?

    private var all: [Prompt] { store.prompts.filter { $0.isVault == vault } }
    private var tags: [String] { Set(all.flatMap(\.tags)).sorted() }
    private var shown: [Prompt] {
        let tags = picked.intersection(tags)
        return all.filter { p in
            (query.isEmpty || (p.title + " " + p.content).localizedStandardContains(query))
            && tags.isSubset(of: p.tags)
        }.sorted {
            switch sort {
            case "Oldest": $0.createdAt < $1.createdAt
            case "A–Z": $0.title.localizedStandardCompare($1.title) == .orderedAscending
            default: $0.createdAt > $1.createdAt
            }
        }
    }

    init(vault: Bool = false, search: Bool = false, close: (() -> Void)? = nil) {
        self.vault = vault
        self.search = search
        self.close = close
    }

    private var title: String { vault ? "Vault" : search ? "Search" : "Prompy" }
    private var background: Color { look == "AMOLED" ? Color.black : Color(.systemGroupedBackground) }

    var body: some View {
        NavigationStack { presented }
    }

    private var presented: some View {
        screen
            .sheet(isPresented: $exporting) { ExportSheet(prompts: chosen) }
            .sheet(item: $editing) { (p: Prompt) in EditorView(prompt: p) }
            .fullScreenCover(isPresented: $showVault) { VaultScreen() }
            .onChange(of: phase) { _, new in
                if new == ScenePhase.background { showVault = false }
            }
            .confirmationDialog("Delete selected prompts?", isPresented: $confirmBulk, titleVisibility: .visible) {
                Button("Delete", role: .destructive) { deleteChosen() }
            }
            .confirmationDialog("Delete this prompt?", isPresented: askingDelete, titleVisibility: .visible, presenting: deleting) { (p: Prompt) in
                Button("Delete", role: .destructive) { store.delete(p) }
            }
    }

    private var screen: some View {
        grid
            .background(background)
            .overlay { emptyState }
            .overlay(alignment: .bottomTrailing) { addButton }
            .safeAreaInset(edge: .bottom) {
                if selecting { bulkBar }
                else if cloud.busy { Text(cloud.status).padding(12).glassEffect() }
            }
            .navigationTitle(title)
            .modifier(Searchable(on: search || vault, text: $query))
            .toolbar { toolbarItems }
            .toolbar(selecting ? Visibility.hidden : Visibility.automatic, for: .tabBar)
            .navigationDestination(for: UUID.self) { (id: UUID) in DetailView(id: id) }
    }

    private var grid: some View {
        ScrollView {
            LazyVStack(spacing: 12) {
                ForEach(shown) { (p: Prompt) in cell(p) }
            }
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
            .padding(16)
            .padding(.bottom, 80)
        }
    }

    @ViewBuilder private func cell(_ p: Prompt) -> some View {
        if selecting {
            let mark: String = selection.contains(p.id) ? "checkmark.circle.fill" : "circle"
            card(p)
                .allowsHitTesting(false)
                .overlay(alignment: .topTrailing) {
                    Image(systemName: mark).font(.title2).foregroundStyle(.tint).padding(8)
                }
                .contentShape(Rectangle())
                .onTapGesture { selection.formSymmetricDifference([p.id]) }
        } else {
            card(p)
        }
    }

    @ViewBuilder private var emptyState: some View {
        if shown.isEmpty {
            let heading: String = all.isEmpty ? "No Prompts Yet" : "No Matches"
            let hint: String = all.isEmpty ? "Tap + to add one." : "Try another search or filter."
            ContentUnavailableView(heading, systemImage: "text.quote", description: Text(hint))
        }
    }

    @ViewBuilder private var addButton: some View {
        if !selecting && !search {
            Button { editing = Prompt(isVault: vault) } label: {
                Image(systemName: "plus").font(.title.weight(.semibold)).frame(width: 44, height: 44)
            }
            .buttonStyle(.glassProminent)
            .buttonBorderShape(.circle)
            .accessibilityLabel("New Prompt")
            .padding(20)
        }
    }

    @ToolbarContentBuilder private var toolbarItems: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) { leadingButton }
        ToolbarItem(placement: .topBarTrailing) {
            Button(selecting ? "Done" : "Select") {
                selecting.toggle()
                selection = []
            }
        }
        ToolbarItem(placement: .topBarTrailing) { filterMenu }
        if vault {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink { VaultSettingsView() } label: { Image(systemName: "gearshape") }
                    .accessibilityLabel("Vault Settings")
            }
        }
    }

    @ViewBuilder private var leadingButton: some View {
        if let close {
            Button("Close", systemImage: "xmark", action: close)
        } else {
            Button("Vault", systemImage: "lock.shield") { showVault = true }
        }
    }

    private var filterMenu: some View {
        Menu("Filter and Sort", systemImage: "line.3.horizontal.decrease") {
            Picker("Sort", selection: $sort) {
                ForEach(["Newest", "Oldest", "A–Z"], id: \.self) { (s: String) in Text(s) }
            }
            Section("Tags") {
                ForEach(tags, id: \.self) { (t: String) in Toggle(t, isOn: tagBinding(t)) }
            }
        }
    }

    private func tagBinding(_ t: String) -> Binding<Bool> {
        Binding<Bool>(get: { picked.contains(t) }, set: { on in
            if on { picked.insert(t) } else { picked.remove(t) }
        })
    }

    private var askingDelete: Binding<Bool> {
        Binding<Bool>(get: { deleting != nil }, set: { if !$0 { deleting = nil } })
    }

    private func deleteChosen() {
        for p in chosen { store.delete(p) }
        selecting = false
    }

    private var chosen: [Prompt] { all.filter { selection.contains($0.id) } }
    private var bulkBar: some View {
        HStack(spacing: 24) {
            Button("Delete", systemImage: "trash", role: .destructive) { confirmBulk = true }
            Button("Move", systemImage: vault ? "lock.open" : "lock") {
                for var p in chosen { p.isVault.toggle(); store.upsert(p) }
                selecting = false
            }
            Button("Upload", systemImage: "icloud.and.arrow.up") {
                let picked = chosen
                selecting = false
                Task { await cloud.upload(picked) }
            }.disabled(cloud.busy)
            Button("Export ZIP", systemImage: "square.and.arrow.up") { exporting = true }
        }
        .labelStyle(.iconOnly).font(.title2).padding(18).glassEffect()
        .disabled(selection.isEmpty)
    }

    private func card(_ p: Prompt) -> some View {
        HStack(alignment: .top, spacing: 16) {
            if let d = p.images.first, let img = UIImage(data: d) {
                NavigationLink(value: p.id) {
                    Color.clear.frame(width: 96, height: 96)
                        .overlay { Image(uiImage: img).resizable().scaledToFill() }
                        .clipShape(.rect(cornerRadius: 12))
                }.buttonStyle(.plain).accessibilityLabel("Open " + p.title)
            }
            VStack(alignment: .leading, spacing: 8) {
                NavigationLink(value: p.id) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(p.title.isEmpty ? "Untitled" : p.title).font(.headline).lineLimit(1)
                        Text(p.content).font(.subheadline).foregroundStyle(.secondary).lineLimit(3)
                    }.frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                }.buttonStyle(.plain)
                HStack(spacing: 8) {
                    Text(p.tags.map { "#" + $0 }.joined(separator: " ")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    Spacer(minLength: 0)
                    CopyButton(text: p.content)
                }
            }
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 16))
        .contentShape(.rect)
        .contextMenu {
            Button("Edit", systemImage: "pencil") { editing = p }
            ShareLink(item: p.content)
            Button(vault ? "Move to Library" : "Move to Vault", systemImage: vault ? "lock.open" : "lock") {
                var m = p; m.isVault.toggle(); store.upsert(m)
            }
            Button("Delete", systemImage: "trash", role: .destructive) { deleting = p }
        }
    }
}

struct CopyButton: View {
    let text: String
    @State private var count = 0
    @State private var done = false
    var body: some View {
        Button(done ? "Copied" : "Copy", systemImage: done ? "checkmark" : "doc.on.doc") {
            UIPasteboard.general.string = text
            count += 1; done = true
            Task { try? await Task.sleep(for: .seconds(1.5)); done = false }
        }
        .buttonStyle(.glass)
        .sensoryFeedback(.success, trigger: count)
    }
}

struct EditorView: View {
    @State var prompt: Prompt
    @State private var tagText = ""
    @State private var photos: [PhotosPickerItem] = []
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                TextField("Title", text: $prompt.title)
                Section("Prompt") { TextField("Describe the image…", text: $prompt.content, axis: .vertical).lineLimit(6...) }
                Section("Tags, separated by commas") { TextField("portrait, cinematic", text: $tagText).textInputAutocapitalization(.never) }
                if !knownTags.isEmpty {
                    ScrollView(.horizontal) {
                        HStack(spacing: 8) {
                            ForEach(knownTags, id: \.self) { t in
                                Button(t, systemImage: currentTags.contains(t) ? "checkmark" : "plus") { toggle(t) }
                                    .buttonStyle(.bordered)
                            }
                        }
                    }.scrollIndicators(.hidden)
                }
                Section("Reference Images") {
                    ForEach(prompt.images, id: \.self) { d in
                        if let img = UIImage(data: d) { Image(uiImage: img).resizable().scaledToFit().frame(maxHeight: 200) }
                    }
                    .onDelete { prompt.images.remove(atOffsets: $0) }
                    PhotosPicker("Add Photos", selection: $photos, matching: .images)
                }
            }
            .navigationTitle("Prompt").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(role: .cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(role: .confirm) {
                        prompt.tags = tagText.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                        store.upsert(prompt); dismiss()
                    }.disabled(prompt.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear { tagText = prompt.tags.joined(separator: ", ") }
            .onChange(of: photos) {
                let items = photos
                guard !items.isEmpty else { return }
                photos = []
                Task {
                    for item in items {
                        if let d = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: d),
                           let small = await img.byPreparingThumbnail(ofSize: fit(img.size))?.jpegData(compressionQuality: 0.8) {
                            prompt.images.append(small)
                        }
                    }
                }
            }
            .interactiveDismissDisabled()
        }
    }
    private var currentTags: [String] {
        tagText.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
    private var knownTags: [String] { Set(store.prompts.filter { $0.isVault == prompt.isVault }.flatMap(\.tags)).sorted() }
    private func toggle(_ t: String) {
        var tags = currentTags
        if tags.contains(t) { tags.removeAll { $0 == t } } else { tags.append(t) }
        tagText = tags.joined(separator: ", ")
    }
    private func fit(_ s: CGSize) -> CGSize {
        let k = min(1, 1600 / max(s.width, s.height))
        return CGSize(width: s.width * k, height: s.height * k)
    }
}

struct Searchable: ViewModifier {
    let on: Bool
    @Binding var text: String
    func body(content: Content) -> some View {
        if on { content.searchable(text: $text) } else { content }
    }
}

struct VaultScreen: View {
    @State private var open = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    var body: some View {
        Group {
            if open { LibraryView(vault: true, close: { dismiss() }) }
            else { VStack { LockView(title: "Unlock Vault", slot: "vault", unlocked: $open); Button("Cancel") { dismiss() }.padding() } }
        }.blur(radius: phase == .active ? 0 : 30)
    }
}

struct DetailView: View {
    let id: UUID
    @Environment(Store.self) private var store
    @State private var editing: Prompt?
    var body: some View {
        if let p = store.prompts.first(where: { $0.id == id }) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(p.images, id: \.self) { d in
                        if let img = UIImage(data: d) { Image(uiImage: img).resizable().scaledToFit().clipShape(.rect(cornerRadius: 16)) }
                    }
                    Text(p.content).textSelection(.enabled)
                    Text(p.tags.map { "#" + $0 }.joined(separator: " ")).foregroundStyle(.tint)
                }.frame(maxWidth: .infinity, alignment: .leading).padding()
            }
            .safeAreaInset(edge: .bottom) { CopyButton(text: p.content).controlSize(.large).padding() }
            .navigationTitle(p.title.isEmpty ? "Untitled" : p.title).navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Edit") { editing = p } }
            .sheet(item: $editing) { EditorView(prompt: $0) }
        } else { ContentUnavailableView("Prompt Removed", systemImage: "trash") }
    }
}

