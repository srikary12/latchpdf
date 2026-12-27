import SwiftUI

/// Opens one PDF, makes it smaller, and shows how it will look before saving.
struct CompressView: View {
    @EnvironmentObject private var store: Store
    @ViewState private var targeted = false

    var body: some View {
        Group {
            if let file = store.compressing {
                VStack(spacing: 0) {
                    HStack(spacing: 10) {
                        Text(file.name).font(.headline).lineLimit(1).truncationMode(.middle)
                        RemoveButton(label: "Close this file") { store.closeCompressing() }
                        Spacer()
                        Button("Open Another…") { store.chooseFiles() }
                        MoveMenu(targets: [.pages, .sign]) { store.moveCompressed(to: $0) }
                            .disabled(store.compressed == nil || store.isCompressing)
                            .help("Continue in another tab with the compressed copy")
                        Button("Save…") { store.startSaving() }.buttonStyle(.borderedProminent)
                            .disabled(!store.canSaveCompressed)
                    }
                    .disabled(store.busy)
                    .padding(12)
                    Divider()
                    HStack(spacing: 0) {
                        CompressOptions(file: file).frame(width: 270)
                        Divider()
                        CompressPreview(file: file)
                    }
                    .id(file.id)
                }
                .overlay { if targeted { Rectangle().strokeBorder(Color.accentColor, lineWidth: 2) } }
            } else {
                DropPrompt(title: "Drop a PDF to make it smaller",
                           detail: "Pick a quality or the size you need, and see how it looks before you save. Your original isn’t changed.",
                           targeted: targeted, choose: store.chooseFiles)
                    .overlay { if store.busy { ProgressView() } }
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $targeted) { providers in
            Task { if let url = await urls(from: providers).first { store.openForCompressing(Incoming(url)) } }
            return true
        }
    }
}

func fileSize(_ bytes: Int) -> String { ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file) }

private struct CompressOptions: View {
    @EnvironmentObject private var store: Store
    let file: CompressFile
    @FocusState private var typing: Bool

    /// Common upload limits this file is over.
    private var limits: [Int] {
        [100_000, 200_000, 500_000, 1_000_000, 2_000_000, 5_000_000, 10_000_000, 20_000_000].filter { $0 < file.data.count }
    }

    private var settings: CompressSettings { store.compressSettings }

    private func words(_ m: CompressSettings.Mode) -> (String, String) {
        switch m {
        case .high: return ("High quality", "Sharp enough to print")
        case .balanced: return ("Balanced", "For email and everyday use")
        case .small: return ("Small file", "Pictures look softer")
        case .size: return ("Choose a size", "Fit under an upload limit")
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Picker("Compression", selection: $store.compressSettings.mode) {
                    ForEach(CompressSettings.Mode.allCases, id: \.self) { m in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(words(m).0)
                            Text(words(m).1).font(.callout).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 3).tag(m)
                    }
                }
                .pickerStyle(.radioGroup).labelsHidden()
                if settings.mode == .size { sizeField }
                Divider()
                outcome
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onChange(of: settings.mode) {
            guard settings.mode == .size else { return }
            if settings.number.isEmpty { store.compressSettings.fill(limits.last ?? max(1000, file.data.count / 2)) }
            typing = true
        }
        // Wait for a pause in typing, so "1" isn't tried on the way to "150".
        .task(id: settings.choice) {
            guard let choice = settings.choice else { return }
            if settings.mode == .size { try? await Task.sleep(for: .milliseconds(450)) }
            if !Task.isCancelled { store.compress(choice) }
        }
    }

    private var sizeField: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("Up to")
                TextField("Size", text: $store.compressSettings.number).textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing)
                    .frame(width: 64).focused($typing).accessibilityLabel("Largest size")
                Picker("Unit", selection: $store.compressSettings.unit) {
                    Text("KB").tag(CompressSettings.Unit.kb)
                    Text("MB").tag(CompressSettings.Unit.mb)
                }
                .labelsHidden().fixedSize()
            }
            if !limits.isEmpty {
                Menu("Common Limits") { ForEach(limits, id: \.self) { l in Button(fileSize(l)) { store.compressSettings.fill(l) } } }.fixedSize()
            }
            if settings.target == nil { Text("Enter a size, such as 500 KB or 2 MB.").font(.callout).foregroundStyle(.secondary) }
        }
        .padding(.leading, 20)
    }

    @ViewBuilder private var outcome: some View {
        if store.isCompressing {
            HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Compressing…").foregroundStyle(.secondary) }
        } else if let done = store.compressed {
            let r = done.result
            VStack(alignment: .leading, spacing: 6) {
                Text(fileSize(r.data.count)).font(.title.weight(.semibold)).monospacedDigit()
                if !r.unchanged {
                    Text("\(saved(r))% smaller than \(fileSize(file.data.count))").foregroundStyle(.secondary)
                }
                ForEach(notes(done), id: \.text) { n in
                    Label { Text(n.text).fixedSize(horizontal: false, vertical: true) } icon: {
                        Image(systemName: n.warns ? "exclamationmark.triangle.fill" : "info.circle").foregroundStyle(n.warns ? .orange : .secondary)
                    }
                    .font(.callout)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    private func saved(_ r: CompressionResult) -> Int { max(1, min(99, 100 - r.data.count * 100 / max(1, file.data.count))) }

    private func notes(_ done: CompressedFile) -> [(text: String, warns: Bool)] {
        let r = done.result
        var out: [(String, Bool)] = []
        if case .target(let size) = done.choice, !r.reachedTarget {
            out.append(("LatchPDF can’t get this under \(fileSize(size)). This is the smallest it can go while keeping all the text and pages.", true))
        } else if r.unchanged {
            if case .target(let size) = done.choice { out.append(("This PDF is already under \(fileSize(size)).", false)) }
            else { out.append(("This PDF is already compact, so this option can’t make it smaller.", false)) }
        }
        if let dpi = r.dpi {
            out.append(dpi < 90 ? ("Small print in pictures and scans may be hard to read. Check the preview.", true)
                                : ("Only pictures and scans lose detail. Other text stays sharp.", false))
        } else if !r.unchanged { out.append(("Nothing looks different. Only unused data was removed.", false)) }
        if file.compressor.isSigned && !r.unchanged { out.append(("Compressing removes this PDF’s digital signature.", true)) }
        return out
    }
}

/// Flips between the original and the compressed page in the same spot, so differences stand out.
private struct CompressPreview: View {
    @EnvironmentObject private var store: Store
    let file: CompressFile
    @ViewState private var showOriginal = false
    @ViewState private var index = 0
    @ViewState private var zoom: CGFloat = 1
    @ViewState private var images: [Bool: CGImage] = [:]

    private struct RenderKey: Hashable { let page: UUID?; let pixels: Int }

    private var before: PageItem { file.pages[min(index, file.pages.count - 1)] }
    private var after: PageItem? { store.compressed.flatMap { $0.pages.indices.contains(index) ? $0.pages[index] : nil } }

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { geo in
                let s = before.displaySize
                let fit = max(0.05, min((geo.size.width - 48) / max(s.width, 1), (geo.size.height - 48) / max(s.height, 1)))
                let scale = fit * zoom
                let pixels = Int(min(5000, (max(s.width, s.height) * scale * 2 / 200).rounded(.up) * 200))
                ScrollView([.horizontal, .vertical]) {
                    ZStack {
                        Color.white
                        if let image = images[showOriginal] ?? images[!showOriginal] {
                            Image(decorative: image, scale: 1).resizable()
                        }
                    }
                    .frame(width: s.width * scale, height: s.height * scale)
                    .shadow(color: .black.opacity(0.25), radius: 4, y: 1)
                    .padding(24)
                    .frame(minWidth: geo.size.width, minHeight: geo.size.height)
                }
                .accessibilityLabel("Page \(index + 1), \(showOriginal ? "original" : "compressed")")
                .task(id: RenderKey(page: before.id, pixels: pixels)) { await render(before, original: true, pixels) }
                .task(id: RenderKey(page: after?.id, pixels: pixels)) { if let after { await render(after, original: false, pixels) } }
            }
            .background(Color(nsColor: .underPageBackgroundColor))
            Divider()
            footer
        }
        .onChange(of: index) { images = [:] }
    }

    private func render(_ page: PageItem, original: Bool, _ pixels: Int) async {
        let new = try? await PDFEngine.run { PDFEngine.render(page, maxSide: CGFloat(pixels)) }
        if !Task.isCancelled, let new { images[original] = new }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Picker("Show", selection: $showOriginal) {
                Text("Original").tag(true)
                Text("Compressed").tag(false)
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            .disabled(store.compressed == nil)
            .help("Switch between the two to compare them")
            Spacer()
            Button { index -= 1 } label: { Image(systemName: "chevron.left") }
                .disabled(index == 0).help("Previous page").accessibilityLabel("Previous page")
            Text("\(index + 1) of \(file.pages.count)").monospacedDigit()
            Button { index += 1 } label: { Image(systemName: "chevron.right") }
                .disabled(index >= file.pages.count - 1).help("Next page").accessibilityLabel("Next page")
            Button { zoom = max(1, zoom / 1.4) } label: { Image(systemName: "minus.magnifyingglass") }
                .disabled(zoom <= 1).help("Zoom out").accessibilityLabel("Zoom out").padding(.leading, 10)
            Button { zoom = min(6, zoom * 1.4) } label: { Image(systemName: "plus.magnifyingglass") }
                .disabled(zoom >= 6).help("Zoom in").accessibilityLabel("Zoom in")
        }
        .font(.callout).foregroundStyle(.secondary)
        .padding(.horizontal, 14).padding(.vertical, 7)
    }
}
