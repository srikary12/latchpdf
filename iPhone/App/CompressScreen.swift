import SwiftUI

struct CompressScreen: View {
    @EnvironmentObject private var store: PhoneStore

    var body: some View {
        NavigationStack {
            Group {
                if let file = store.compressing { CompressWorkspace(file: file).id(file.id) } else {
                    EmptyTool(icon: "arrow.down.right.and.arrow.up.left", title: "Make a PDF smaller",
                              detail: "Pick a quality or the size you need, and see how it looks before you save. Your original isn’t changed.") { store.choose(for: .compress) }
                }
            }
            .navigationTitle(store.compressing?.name ?? "Compress")
            .navigationBarTitleDisplayMode(store.compressing == nil ? .automatic : .inline)
            .toolbar {
                if store.compressing != nil {
                    ToolbarItem(placement: .cancellationAction) { Button("Close") { store.closeCompressing() } }
                    ToolbarItem(placement: .confirmationAction) { Button("Save") { store.saveCompressed() }.disabled(!store.canSaveCompressed) }
                }
            }
        }
    }
}

private struct CompressWorkspace: View {
    @EnvironmentObject private var store: PhoneStore
    let file: CompressFile
    @State private var index = 0
    @State private var showOriginal = false
    @State private var nothing: UUID?
    @FocusState private var typing: Bool
    @Environment(\.verticalSizeClass) private var height
    @Environment(\.dynamicTypeSize) private var textSize

    private var settings: CompressSettings { store.compressSettings }
    private var shown: PageItem {
        if !showOriginal, let c = store.compressed, c.pages.indices.contains(index) { return c.pages[index] }
        return file.pages[min(index, file.pages.count - 1)]
    }

    var body: some View {
        Group {
            if height == .compact {      // sideways: side by side
                HStack(spacing: 0) {
                    if !typing { preview; Divider() }
                    choices
                }
            } else {
                VStack(spacing: 0) {
                    if !typing { preview }
                    choices
                }
            }
        }
        .toolbar { ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Done") { typing = false } } }
        .onChange(of: settings.mode) {
            if settings.mode == .size && settings.number.isEmpty { store.compressSettings.fill(file.limits.last ?? max(1000, file.data.count / 2)) }
        }
        // Wait for a pause in typing, so "1" isn't tried on the way to "150".
        .task(id: settings.choice) {
            guard let choice = settings.choice else { return }
            if settings.mode == .size { try? await Task.sleep(for: .milliseconds(500)) }
            if !Task.isCancelled { store.compress(choice) }
        }
    }

    private var choices: some View {
        VStack(spacing: 0) {
            if !textSize.isAccessibilitySize {      // stays in view while choosing
                outcome.frame(maxWidth: .infinity, minHeight: 52, alignment: .leading).padding(.horizontal, 20).padding(.vertical, 8)
                Divider()
            }
            List {
                if textSize.isAccessibilitySize { Section { outcome } }      // very large text needs room to scroll
                Section {
                    // While typing, only the size is shown, so the keyboard can't cover it.
                    ForEach(typing ? [] : CompressSettings.Mode.allCases, id: \.self) { m in
                        Button { store.compressSettings.mode = m } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(m.title).foregroundStyle(Color.primary)
                                    Text(m.detail).font(.footnote).foregroundStyle(Color.secondary)
                                }
                                Spacer()
                                if settings.mode == m { Image(systemName: "checkmark").fontWeight(.semibold) }
                            }
                            .contentShape(Rectangle())
                        }
                        .accessibilityAddTraits(settings.mode == m ? .isSelected : [])
                    }
                    if settings.mode == .size { sizeField }
                }
            }
            .listSectionSpacing(.compact)
        }
    }

    private var preview: some View {
        VStack(spacing: 8) {
            LivePage(page: shown, selected: $nothing)
            HStack {
                Picker("Show", selection: $showOriginal) { Text("Original").tag(true); Text("Compressed").tag(false) }
                    .pickerStyle(.segmented).fixedSize().disabled(store.compressed == nil)
                Spacer()
                Button("Previous Page", systemImage: "chevron.left") { index -= 1 }.disabled(index == 0)
                Text("\(index + 1) of \(file.pages.count)").font(.footnote).monospacedDigit().foregroundStyle(.secondary)
                Button("Next Page", systemImage: "chevron.right") { index += 1 }.disabled(index >= file.pages.count - 1)
            }
            .labelStyle(.iconOnly).padding(.horizontal, 16).padding(.bottom, 8)
        }
        .frame(maxHeight: .infinity)
    }

    private var sizeField: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Up to")
                TextField("Size", text: $store.compressSettings.number).keyboardType(.decimalPad).multilineTextAlignment(.trailing).focused($typing)
                    .textFieldStyle(.roundedBorder).frame(width: 90).accessibilityLabel("Largest size")
                    // Tapping it selects the number, so typing replaces it.
                    .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidBeginEditingNotification)) { note in
                        guard let f = note.object as? UITextField, f.keyboardType == .decimalPad else { return }
                        DispatchQueue.main.async { f.selectedTextRange = f.textRange(from: f.beginningOfDocument, to: f.endOfDocument) }
                    }
                Picker("Unit", selection: $store.compressSettings.unit) { Text("KB").tag(CompressSettings.Unit.kb); Text("MB").tag(CompressSettings.Unit.mb) }
                    .labelsHidden().pickerStyle(.segmented).fixedSize()
                Spacer()
                if !file.limits.isEmpty {
                    Menu("Limits") { ForEach(file.limits, id: \.self) { l in Button(fileSize(l)) { store.compressSettings.fill(l) } } }.accessibilityLabel("Common limits")
                }
            }
            .buttonStyle(.borderless)
            if settings.target == nil { Text("Enter a size, such as 500 KB or 2 MB.").font(.footnote).foregroundStyle(.secondary) }
        }
    }

    @ViewBuilder private var outcome: some View {
        if store.isCompressing || (store.compressed == nil && settings.choice != nil) {
            HStack(spacing: 10) { ProgressView(); Text("Compressing…").foregroundStyle(.secondary) }
        } else if let done = store.compressed {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(fileSize(done.result.data.count)).font(.title2.weight(.semibold)).monospacedDigit()
                    if !done.result.unchanged { Text("\(done.percentSmaller(than: file))% smaller than \(fileSize(file.data.count))").font(.callout).foregroundStyle(.secondary) }
                }
                ForEach(done.notes(for: file), id: \.text) { n in
                    Label { Text(n.text) } icon: { Image(systemName: n.warns ? "exclamationmark.triangle.fill" : "info.circle").foregroundStyle(n.warns ? .orange : .secondary) }
                        .font(.footnote)
                }
            }
            .accessibilityElement(children: .combine)
        } else { Text("Choose a size below.").foregroundStyle(.secondary) }
    }
}
