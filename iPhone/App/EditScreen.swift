import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

let fileColors: [Color] = [.blue, .orange, .green, .pink, .teal, .purple, .brown, .indigo]

struct EditScreen: View {
    @EnvironmentObject private var store: PhoneStore
    @State private var photos: [PhotosPickerItem] = []
    @State private var choosingPhotos = false
    @State private var selecting = false
    @State private var chosen: Set<UUID> = []
    @State private var editing: PageItem?
    @State private var saving = false
    @State private var dragged: UUID?
    @State private var dragMoved = false

    var body: some View {
        NavigationStack {
            Group {
                if store.pages.isEmpty {
                    ContentUnavailableView {
                        Label("Merge and Edit", systemImage: "doc.on.doc")
                    } description: { Text("Combine PDFs and photos, put pages in order, and write, highlight or redact on them.") } actions: {
                        Button("Choose PDFs") { store.choose(for: .edit) }.buttonStyle(.borderedProminent).controlSize(.large)
                        Button("Choose Photos") { choosingPhotos = true }.controlSize(.large)
                        if store.canUndo { Button("Undo") { store.undo() } }
                    }
                } else { grid }
            }
            .navigationTitle(selecting ? "\(chosen.count) selected" : "Edit")
            .navigationBarTitleDisplayMode(store.pages.isEmpty ? .automatic : .inline)
            .toolbar { if !store.pages.isEmpty { toolbar } }
        }
        .photosPicker(isPresented: $choosingPhotos, selection: $photos, matching: .images)
        .onChange(of: photos) { if !photos.isEmpty { let p = photos; photos = []; Task { await addPhotos(p) } } }
        .onChange(of: store.pages.isEmpty) { if store.pages.isEmpty { selecting = false; chosen = [] } }
        .onChange(of: store.arrivals) { editing = nil; saving = false; choosingPhotos = false; store.locked = [] }
        .fullScreenCover(item: $editing) { PageEditorScreen(first: $0.id) }
        .sheet(isPresented: $saving) { SavePagesSheet(chosen: selecting && !chosen.isEmpty ? chosen : nil) }
        .sheet(isPresented: Binding(get: { !store.locked.isEmpty && store.tool == .edit && !store.busy }, set: { if !$0 { store.locked = [] } })) { LockedSheet() }
    }

    private func addPhotos(_ items: [PhotosPickerItem]) async {
        var files: [OpenedFile] = []
        for (i, item) in items.enumerated() {
            if let data = try? await item.loadTransferable(type: Data.self) { files.append(OpenedFile(name: "Photo \(i + 1)", data: data)) }
        }
        if files.count < items.count { store.tell("Some photos couldn’t be read.") }
        if !files.isEmpty { store.add(files) }
    }

    private var grid: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 100, maximum: 170), spacing: 14)], spacing: 16) {
                ForEach(Array(store.pages.enumerated()), id: \.element.id) { i, page in cell(i, page) }
            }
            .padding(16)
            Text(selecting ? "Tap pages to choose them." : "Tap a page to write on it. Hold and drag to reorder.")
                .font(.footnote).foregroundStyle(.secondary).padding(.bottom, 20)
        }
        .background(Color(.systemGroupedBackground))
        .safeAreaInset(edge: .bottom) { if selecting { selectionBar } }
    }

    private func cell(_ i: Int, _ page: PageItem) -> some View {
        let isChosen = chosen.contains(page.id)
        return Button {
            if !selecting { editing = page } else if isChosen { chosen.remove(page.id) } else { chosen.insert(page.id) }
        } label: {
            VStack(spacing: 6) {
                PageThumb(page: page)
                    .overlay { if selecting && isChosen { RoundedRectangle(cornerRadius: 4).strokeBorder(Color.accentColor, lineWidth: 3) } }
                    .overlay(alignment: .bottomTrailing) {
                        if selecting {
                            Image(systemName: isChosen ? "checkmark.circle.fill" : "circle").font(.title3)
                                .foregroundStyle(isChosen ? Color.accentColor : .secondary).background(Circle().fill(.background)).padding(6)
                        }
                    }
                    .frame(height: 145)
                HStack(spacing: 5) {
                    Circle().fill(fileColors[page.source.colorIndex % fileColors.count]).frame(width: 7, height: 7)
                    Text("\(i + 1)").font(.caption).monospacedDigit().foregroundStyle(.secondary)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Page \(i + 1), from \(page.source.name)")
        .accessibilityAddTraits(isChosen ? .isSelected : [])
        .onDrag { dragged = page.id; dragMoved = false; return NSItemProvider(object: page.id.uuidString as NSString) }
        .onDrop(of: [.plainText], delegate: Reorder(target: page.id, store: store, dragged: $dragged, moved: $dragMoved))
        .contextMenu {
            Button("Rotate Left", systemImage: "rotate.left") { store.rotate([page.id], -90) }
            Button("Rotate Right", systemImage: "rotate.right") { store.rotate([page.id], 90) }
            if i > 0 { Button("Move Earlier", systemImage: "arrow.left") { store.shift(page.id, by: -1) } }
            if i < store.pages.count - 1 { Button("Move Later", systemImage: "arrow.right") { store.shift(page.id, by: 1) } }
            Button("Remove", systemImage: "trash", role: .destructive) { store.remove([page.id]) }
        }
    }

    private var selectionBar: some View {
        HStack {
            Button { store.rotate(chosen, -90) } label: { Label("Rotate Left", systemImage: "rotate.left") }
            Spacer()
            Button { store.rotate(chosen, 90) } label: { Label("Rotate Right", systemImage: "rotate.right") }
            Spacer()
            Button { saving = true } label: { Label("Save These Pages", systemImage: "square.and.arrow.down") }
            Spacer()
            Button(role: .destructive) { store.remove(chosen); chosen = [] } label: { Label("Remove", systemImage: "trash") }
        }
        .labelStyle(.iconOnly).font(.title3).disabled(chosen.isEmpty)
        .padding(.horizontal, 28).padding(.vertical, 14).background(.bar)
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            if selecting { Button("Done") { selecting = false; chosen = [] } } else {
                Menu {
                    Button("Select Pages", systemImage: "checkmark.circle") { selecting = true }
                    Button("Undo", systemImage: "arrow.uturn.backward") { store.undo() }.disabled(!store.canUndo)
                    Button("Redo", systemImage: "arrow.uturn.forward") { store.redo() }.disabled(!store.canRedo)
                    Divider()
                    Button("Start Over", systemImage: "xmark", role: .destructive) { store.startOver() }
                } label: { Label("More", systemImage: "ellipsis.circle") }
            }
        }
        if !selecting {
            ToolbarItemGroup(placement: .primaryAction) {
                Menu {
                    Button("PDFs or Pictures from Files", systemImage: "folder") { store.choose(for: .edit) }
                    Button("Photos", systemImage: "photo") { choosingPhotos = true }
                } label: { Label("Add", systemImage: "plus") }
                Button("Save") { saving = true }.fontWeight(.semibold)
            }
        }
    }
}

/// Moves pages out of the way as one is dragged over them.
private struct Reorder: DropDelegate {
    let target: UUID
    let store: PhoneStore
    @Binding var dragged: UUID?
    @Binding var moved: Bool

    func dropEntered(info: DropInfo) {
        guard let dragged, dragged != target else { return }
        withAnimation(.snappy) { store.drag(dragged, over: target, first: !moved) }
        moved = true
    }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
    func performDrop(info: DropInfo) -> Bool { dragged = nil; return true }
}

struct PageThumb: View {
    let page: PageItem
    @State private var image: CGImage?
    private static let cache = NSCache<NSString, CGImage>()

    private var key: String { "\(page.id)-\(page.rotation)-\(page.markups.hashValue)" }

    var body: some View {
        let s = page.displaySize
        ZStack {
            Color.white
            if let image = Self.cache.object(forKey: key as NSString) ?? image { Image(decorative: image, scale: 1).resizable() }
        }
        .aspectRatio(max(s.width, 1) / max(s.height, 1), contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .shadow(color: .black.opacity(0.2), radius: 2, y: 1)
        .task(id: key) {
            let page = page, key = key as NSString
            guard Self.cache.object(forKey: key) == nil else { return }
            let new = try? await PDFEngine.run { PDFEngine.render(page, maxSide: 450) }
            if let new { Self.cache.countLimit = 150; Self.cache.setObject(new, forKey: key); if !Task.isCancelled { image = new } }
        }
    }
}

/// One page of the workspace, full screen.
private struct PageEditorScreen: View {
    @EnvironmentObject private var store: PhoneStore
    @Environment(\.dismiss) private var dismiss
    @State private var current: UUID
    @State private var tool: PageTool = .select
    @State private var opened: Int?      // the pages' step count when this screen opened

    init(first: UUID) { _current = State(initialValue: first) }

    var body: some View {
        NavigationStack {
            if let i = store.pages.firstIndex(where: { $0.id == current }) {
                PageWorkspace(page: store.pages[i], tools: PageTool.allCases, commit: { store.setMarkups($0, for: current) }, tool: $tool)
                    .navigationTitle("\(i + 1) of \(store.pages.count)").navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItemGroup(placement: .topBarLeading) {
                            Button("Previous Page", systemImage: "chevron.left") { current = store.pages[i - 1].id }.disabled(i == 0)
                            Button("Next Page", systemImage: "chevron.right") { current = store.pages[i + 1].id }.disabled(i == store.pages.count - 1)
                        }
                        ToolbarItemGroup(placement: .topBarTrailing) {
                            Button("Undo", systemImage: "arrow.uturn.backward") { undo() }.disabled(!store.canUndo || store.steps <= opened ?? store.steps)
                            Button("Rotate", systemImage: "rotate.right") { store.rotate([current], 90) }
                            Button("Done") { dismiss() }.fontWeight(.semibold)
                        }
                    }
            } else { Color.clear.onAppear { dismiss() } }
        }
        .onAppear { if opened == nil { opened = store.steps } }
    }

    /// Takes back the last change made on this screen, and turns to the page it was on.
    private func undo() {
        let before = store.pages
        store.undo()
        if let changed = zip(before, store.pages).first(where: { $0.markups != $1.markups || $0.extraRotation != $1.extraRotation })?.1 { current = changed.id }
    }
}

private struct SavePagesSheet: View {
    @EnvironmentObject private var store: PhoneStore
    @Environment(\.dismiss) private var dismiss
    let chosen: Set<UUID>?
    @State private var protects = false
    @State private var password = ""
    @State private var again = ""

    private var pages: [PageItem] { chosen.map { c in store.pages.filter { c.contains($0.id) } } ?? store.pages }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Lock it with a password", isOn: $protects.animation())
                    if protects {
                        SecureField("Password", text: $password).accessibilityLabel("Password").textContentType(.newPassword)
                        SecureField("Password again", text: $again).accessibilityLabel("Password again").textContentType(.newPassword)
                    }
                } header: { Text(pages.count == 1 ? "1 page" : "\(pages.count) pages") } footer: {
                    if protects { Text(!again.isEmpty && again != password ? "The passwords don’t match." : "LatchPDF can’t recover a forgotten password.") }
                }
                if pages.losesSignatures {
                    Section { Text("This PDF was digitally signed. The new copy won’t keep that signature, because its pages are saved again.").font(.callout) }
                }
            }
            .navigationTitle("Save PDF").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Continue") { dismiss(); store.closingSomething(); store.savePages(chosen, password: protects ? password : nil) }
                        .disabled(protects && (password.isEmpty || password != again))
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

private struct LockedSheet: View {
    @EnvironmentObject private var store: PhoneStore
    @State private var password = ""
    @State private var failed = false
    @FocusState private var typing: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(store.locked) { f in Label(f.name, systemImage: "lock.fill") }
                    SecureField("Password", text: $password).accessibilityLabel("Password").focused($typing).submitLabel(.go).onSubmit(open)
                } footer: { if failed { Text("That password didn’t work.").foregroundStyle(.red) } }
            }
            .navigationTitle(store.locked.count == 1 ? "This PDF is locked" : "These PDFs are locked").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Skip") { store.locked = [] } }
                ToolbarItem(placement: .confirmationAction) { Button("Open", action: open).disabled(password.isEmpty) }
            }
        }
        .presentationDetents([.medium])
        .onAppear { typing = true }
    }

    private func open() {
        guard !password.isEmpty else { return }
        Task { failed = !(await store.openLocked(password)); password = "" }
    }
}
