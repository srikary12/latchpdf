import SwiftUI
import UniformTypeIdentifiers

/// A file on its way into a tool. The original is only ever read.
struct OpenedFile: Identifiable {
    let id = UUID()
    let name: String
    let data: Data
    /// Holds changes that aren't saved anywhere yet.
    var unsaved = false

    /// PDFs can have a few stray bytes before their header.
    var isPDF: Bool { data.prefix(1024).range(of: Data("%PDF".utf8)) != nil }
}

struct UnlockJob: Identifiable {
    enum Status: Equatable { case locked, restricted, notProtected, wrongPassword, failed(String) }
    let id = UUID()
    let file: OpenedFile
    var status: Status
    var needsWork: Bool { [.locked, .restricted, .wrongPassword].contains(status) }
}

/// Finished copies, ready to save, share or take to another tool.
struct Finished: Identifiable {
    let id = UUID()
    let title: String
    let files: [OpenedFile]
    var next: [PhoneStore.Tool] = []
    /// Runs once a copy is safely somewhere else.
    var saved: () -> Void = {}
    /// Runs if the person takes it to another tool instead.
    var moved: () -> Void = {}
}

struct Question {
    let title: String
    let detail: String
    let action: String
    var destructive = true
    let perform: () -> Void
}

@MainActor
final class PhoneStore: ObservableObject {
    static let shared = PhoneStore()

    enum Tool: Hashable, CaseIterable {
        case unlock, edit, compress, sign, verify
        var title: String {
            switch self { case .unlock: return "Unlock"; case .edit: return "Edit"; case .compress: return "Compress"; case .sign: return "Sign"; case .verify: return "Verify" }
        }
        var action: String {
            switch self {
            case .unlock: return "Unlock"; case .edit: return "Merge or Edit"; case .compress: return "Compress"
            case .sign: return "Sign"; case .verify: return "Check Signatures"
            }
        }
    }

    @Published var tool: Tool = .unlock
    @Published var message: String?
    @Published var question: Question?
    @Published var finished: Finished?
    @Published var arrived: OpenedFile?
    @Published var busy = false

    // MARK: One thing on screen at a time

    /// Goes up when a file arrives from another app, so screens close whatever is covering them.
    @Published private(set) var arrivals = 0
    private var settled = Date.distantPast

    /// Call when a sheet or alert starts to close. iOS silently drops one that's shown before the last has gone.
    func closingSomething() { settled = Date() + 0.7 }

    private func whenSettled(_ show: @escaping () -> Void) {
        let wait = settled.timeIntervalSinceNow
        guard wait > 0 else { return show() }
        Task { try? await Task.sleep(for: .seconds(wait)); show() }
    }

    private func show(_ f: Finished) { whenSettled { [self] in finished = f } }
    func tell(_ text: String) { whenSettled { [self] in message = text } }

    // MARK: Choosing files

    @Published var isPicking = false
    private(set) var pickedTypes: [UTType] = [.pdf]
    private(set) var picksSeveral = false
    private var pickingFor: Tool = .unlock

    func choose(for tool: Tool) {
        pickingFor = tool
        pickedTypes = tool == .edit ? [.pdf, .image] : [.pdf]
        picksSeveral = tool == .unlock || tool == .edit
        isPicking = true
    }

    func picked(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let e): tell(e.localizedDescription)
        case .success(let urls):
            let target = pickingFor
            Task {
                let files = await read(urls)
                if !files.isEmpty { open(files, in: target) }
            }
        }
    }

    /// Reads files that belong to other apps, waiting for iCloud to download them if needed.
    private func read(_ urls: [URL]) async -> [OpenedFile] {
        busy = true
        defer { busy = false }
        var files: [OpenedFile] = [], problems: [String] = []
        for url in urls {
            do {
                let data = try await Task.detached { () -> Data in
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    var data: Result<Data, Error> = .failure(PDFEngineError.unreadable), failure: NSError?
                    NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &failure) { u in data = Result { try Data(contentsOf: u) } }
                    if let failure { throw failure }
                    return try data.get()
                }.value
                files.append(OpenedFile(name: url.lastPathComponent, data: data))
            } catch { problems.append("\(url.lastPathComponent): \(error.localizedDescription)") }
        }
        if !problems.isEmpty { tell(problems.joined(separator: "\n")) }
        return files
    }

    /// A file sent here from another app.
    func receive(_ url: URL) async {
        guard url.isFileURL, let file = await read([url]).first else { return }
        TemporaryFiles.removeIfCopied(url)
        arrivals += 1
        isPicking = false
        finished = nil
        question = nil
        message = nil
        closingSomething()
        whenSettled { [self] in arrived = file }
    }

    func open(_ files: [OpenedFile], in target: Tool) {
        switch target {
        case .unlock: addJobs(files)
        case .edit: add(files)
        case .compress: if let f = files.first { openForCompressing(f) }
        case .sign: if let f = files.first { openForSigning(f) }
        case .verify: if let f = files.first { check(f) }
        }
        tool = target
    }

    private func ask(ifUnsaved unsaved: Bool, _ name: String, then perform: @escaping () -> Void) {
        guard unsaved else { return perform() }
        let q = Question(title: "Close “\(name)” without saving?", detail: "Your changes will be lost. The original file is unchanged.",
                         action: "Close Without Saving", perform: perform)
        whenSettled { [self] in question = q }
    }

    private func offerUnlock(_ file: OpenedFile, then target: Tool) {
        let q = Question(title: "“\(file.name)” is protected", detail: "Unlock it first. You can then take it straight to \(target.title).",
                         action: "Go to Unlock", destructive: false) { self.open([file], in: .unlock) }
        whenSettled { [self] in question = q }
    }

    private func base(_ name: String) -> String { (name as NSString).deletingPathExtension }

    /// Adds "(signed)" and so on, without piling them up when a file is saved again.
    private func named(_ name: String, _ what: String) -> String { base(name).replacingOccurrences(of: " (\(what))", with: "") + " (\(what)).pdf" }

    private func work(_ body: @escaping () async throws -> Void) {
        guard !busy else { return }
        busy = true
        Task {
            do { try await body() } catch { tell(error.localizedDescription) }
            busy = false
        }
    }

    // MARK: Unlock

    @Published var jobs: [UnlockJob] = []

    private func addJobs(_ files: [OpenedFile]) {
        Task {
            for f in files {
                let status = try? await PDFEngine.run { () -> UnlockJob.Status in
                    let doc = try PDFEngine.open(f.data)
                    return doc.isLocked ? .locked : doc.isEncrypted ? .restricted : .notProtected
                }
                jobs.append(UnlockJob(file: f, status: status ?? .failed(PDFEngineError.unreadable.localizedDescription)))
            }
        }
    }

    func unlock(_ password: String) {
        work { [self] in
            var ready: [(UUID, OpenedFile)] = []
            for job in jobs where job.needsWork {
                let status: UnlockJob.Status
                do {
                    let data = try await PDFEngine.run { try PDFEngine.unlock(job.file.data, password: password) }
                    ready.append((job.id, OpenedFile(name: named(job.file.name, "unlocked"), data: data, unsaved: true)))
                    continue
                } catch PDFEngineError.wrongPassword { status = .wrongPassword } catch { status = .failed(error.localizedDescription) }
                if let i = jobs.firstIndex(where: { $0.id == job.id }) { jobs[i].status = status }
            }
            guard !ready.isEmpty else { return }
            let ids = Set(ready.map(\.0)), done = { [self] in jobs.removeAll { ids.contains($0.id) } }
            show(Finished(title: ready.count == 1 ? "Unlocked" : "\(ready.count) PDFs unlocked", files: ready.map(\.1),
                                next: ready.count == 1 ? [.edit, .compress, .sign] : [.edit], saved: done, moved: done))
        }
    }

    // MARK: Merge and edit

    @Published private(set) var pages: [PageItem] = []
    @Published var locked: [OpenedFile] = []
    @Published private var past: [[PageItem]] = []
    @Published private var future: [[PageItem]] = []
    @Published private(set) var pagesUnsaved = false
    private var nextColor = 0

    /// How many changes the pages are from the start. Lets the page editor undo only what was done in it.
    private(set) var steps = 0

    var canUndo: Bool { !past.isEmpty }
    var canRedo: Bool { !future.isEmpty }

    func change(_ edit: (inout [PageItem]) -> Void) {
        past.append(pages)
        if past.count > 100 { past.removeFirst() }
        future = []
        steps += 1
        edit(&pages)
        pagesUnsaved = !pages.isEmpty
    }

    func undo() { if let last = past.popLast() { future.append(pages); steps -= 1; pages = last; pagesUnsaved = !pages.isEmpty } }
    func redo() { if let next = future.popLast() { past.append(pages); steps += 1; pages = next; pagesUnsaved = !pages.isEmpty } }

    /// Moves a page while it's being dragged. The whole drag is one undo step.
    func drag(_ id: UUID, over target: UUID, first: Bool) {
        guard let from = pages.firstIndex(where: { $0.id == id }), let to = pages.firstIndex(where: { $0.id == target }), from != to else { return }
        let step = { (p: inout [PageItem]) in p.insert(p.remove(at: from), at: to) }
        if first { change(step) } else { step(&pages) }
    }

    func shift(_ id: UUID, by n: Int) {
        guard let i = pages.firstIndex(where: { $0.id == id }), pages.indices.contains(i + n) else { return }
        change { $0.swapAt(i, i + n) }
    }

    func rotate(_ ids: Set<UUID>, _ degrees: Int) { change { p in for i in p.indices where ids.contains(p[i].id) { p[i].extraRotation += degrees } } }
    func remove(_ ids: Set<UUID>) { change { $0.removeAll { ids.contains($0.id) } } }

    func setMarkups(_ markups: [Markup], for id: UUID) {
        guard let i = pages.firstIndex(where: { $0.id == id }), pages[i].markups != markups else { return }
        change { $0[i].markups = markups }
    }

    func startOver() {
        ask(ifUnsaved: pagesUnsaved, "these pages") { [self] in pages = []; past = []; future = []; pagesUnsaved = false }
    }

    func add(_ files: [OpenedFile]) {
        work { [self] in
            var problems: [String] = []
            for file in files {
                let color = nextColor
                do {
                    let items: [PageItem]? = try await PDFEngine.run {
                        var data = file.data
                        if file.isPDF {
                            let doc = try PDFEngine.open(data)
                            if doc.isLocked { return nil }
                            if doc.isEncrypted { data = try PDFEngine.unlock(data, password: "") }
                        } else {
                            guard let d = try PDFEngine.documentFromImage(data).dataRepresentation() else { throw PDFEngineError.unreadable }
                            data = d
                        }
                        return PDFEngine.pages(of: try SourceFile(name: file.name, url: nil, colorIndex: color, data: data))
                    }
                    if let items { nextColor += 1; change { $0 += items } } else { locked.append(file) }
                } catch { problems.append("\(file.name): \(error.localizedDescription)") }
            }
            if !problems.isEmpty { tell(problems.joined(separator: "\n")) }
        }
    }

    /// Tries the password on every waiting file. Returns false if none opened.
    func openLocked(_ password: String) async -> Bool {
        var opened = false
        for file in locked {
            let color = nextColor
            guard let items = try? await PDFEngine.run({
                PDFEngine.pages(of: try SourceFile(name: file.name, url: nil, colorIndex: color, data: try PDFEngine.unlock(file.data, password: password)))
            }) else { continue }
            nextColor += 1
            opened = true
            change { $0 += items }
            locked.removeAll { $0.id == file.id }
        }
        return opened
    }

    func savePages(_ ids: Set<UUID>?, password: String?) {
        let items = ids.map { ids in pages.filter { ids.contains($0.id) } } ?? pages
        var seen = Set<UUID>()
        let sources = items.filter { seen.insert($0.source.id).inserted }
        let name = named(sources.first?.source.name ?? "Document", sources.count > 1 ? "merged" : "edited")
        work { [self] in
            let data = try await PDFEngine.run { try PDFEngine.build(items, password: password) }
            show(Finished(title: "Your PDF is ready", files: [OpenedFile(name: name, data: data, unsaved: true)],
                                next: password == nil ? [.compress, .sign] : [], saved: { [self] in if ids == nil { pagesUnsaved = false } }))
        }
    }

    // MARK: Compress

    @Published private(set) var compressing: CompressFile?
    @Published private(set) var compressed: CompressedFile?
    @Published private(set) var isCompressing = false
    @Published var compressSettings = CompressSettings()
    private var compressCancel = CancelFlag()
    private let compressQueue = DispatchQueue(label: "latchpdf.compress", qos: .userInitiated)

    private func openForCompressing(_ file: OpenedFile) {
        ask(ifUnsaved: compressing?.unsaved ?? false, compressing?.name ?? "") { [self] in
            work { [self] in
                let opened: CompressFile? = try await PDFEngine.run {
                    let doc = try PDFEngine.open(file.data)
                    if doc.isLocked || doc.isEncrypted { return nil }
                    let pages = PDFEngine.pages(of: try SourceFile(name: file.name, url: nil, colorIndex: 0, data: file.data))
                    return CompressFile(name: file.name, url: nil, data: file.data, pages: pages, compressor: try Compressor.open(file.data),
                                        fingerprint: try Compressor.fingerprint(file.data), unsaved: file.unsaved)
                }
                if let opened { endCompressing(); compressing = opened } else { offerUnlock(file, then: .compress) }
            }
        }
    }

    /// Makes a compressed copy to preview. A newer choice replaces one that's still being worked on.
    func compress(_ choice: CompressionChoice) {
        compressCancel.cancel()
        guard let file = compressing, compressed?.choice != choice else { isCompressing = false; return }
        let cancel = CancelFlag(), compressor = file.compressor
        compressCancel = cancel
        isCompressing = true
        Task {
            do {
                let result: CompressionResult = try await withCheckedThrowingContinuation { c in
                    compressQueue.async { c.resume(with: Result { try cancel.check(); return try compressor.compress(choice, cancel: cancel) }) }
                }
                let pages: [PageItem] = try await PDFEngine.run {
                    try cancel.check()
                    if result.unchanged { return file.pages }
                    guard try Compressor.fingerprint(result.data) == file.fingerprint else { throw PDFEngineError.cantCompress }
                    return PDFEngine.pages(of: try SourceFile(name: file.name, url: nil, colorIndex: 0, data: result.data))
                }
                guard !cancel.isCancelled else { return }
                compressed = CompressedFile(choice: choice, result: result, pages: pages)
            } catch {
                guard !cancel.isCancelled else { return }
                compressed = nil
                tell(error.localizedDescription)
            }
            isCompressing = false
        }
    }

    var canSaveCompressed: Bool {
        guard let c = compressed, let f = compressing, !isCompressing, !busy, c.choice == compressSettings.choice else { return false }
        return !c.result.unchanged || f.unsaved
    }

    func saveCompressed() {
        guard canSaveCompressed, let file = compressing, let done = compressed else { return }
        let name = done.result.unchanged ? file.name : named(file.name, "compressed")
        show(Finished(title: "Your PDF is ready", files: [OpenedFile(name: name, data: done.result.data, unsaved: true)], next: [.edit, .sign],
                            saved: { [self] in if compressing?.id == file.id { compressing?.unsaved = false } }, moved: { [self] in endCompressing() }))
    }

    func closeCompressing() { ask(ifUnsaved: compressing?.unsaved ?? false, compressing?.name ?? "") { [self] in endCompressing() } }

    private func endCompressing() {
        compressCancel.cancel()
        isCompressing = false
        compressing = nil
        compressed = nil
    }

    // MARK: Sign

    @Published private(set) var signing: SigningFile?

    private func openForSigning(_ file: OpenedFile) {
        ask(ifUnsaved: signing?.unsaved ?? false, signing?.name ?? "") { [self] in
            work { [self] in
                let pages: [PageItem]? = try await PDFEngine.run {
                    let doc = try PDFEngine.open(file.data)
                    if doc.isLocked || doc.isEncrypted { return nil }
                    return PDFEngine.pages(of: try SourceFile(name: file.name, url: nil, colorIndex: 0, data: file.data))
                }
                if let pages { signing = SigningFile(name: file.name, url: nil, pages: pages, unsaved: file.unsaved, arrivedUnsaved: file.unsaved) }
                else { offerUnlock(file, then: .sign) }
            }
        }
    }

    func turnSigningPage(_ n: Int) { if let f = signing, f.pages.indices.contains(f.index + n) { signing?.index += n } }

    func setSigningMarkups(_ markups: [Markup], for id: UUID) {
        guard var f = signing, let i = f.pages.firstIndex(where: { $0.id == id }), f.pages[i].markups != markups else { return }
        f.undo.append(f.pages)
        f.redo = []
        f.pages[i].markups = markups
        f.unsaved = true
        signing = f
    }

    func undoSigning() { if var f = signing, let last = f.undo.popLast() { f.redo.append(f.pages); f.show(last); signing = f } }
    func closeSigning() { ask(ifUnsaved: signing?.unsaved ?? false, signing?.name ?? "") { [self] in signing = nil } }

    /// Finishes the file in the Sign tool, digitally signed if `choice` is given.
    func saveSigning(_ choice: SigningChoice?) {
        guard let file = signing else { return }
        work { [self] in
            var data: Data
            if let same = file.pages.untouchedData { data = same } else { data = try await PDFEngine.run { try PDFEngine.build(file.pages, password: nil) } }
            if let choice { data = try await sign(data, choice) }
            show(Finished(title: choice == nil ? "Your PDF is ready" : "Signed", files: [OpenedFile(name: named(file.name, "signed"), data: data, unsaved: true)],
                                next: choice == nil ? [.compress] : [.verify],
                                saved: { [self] in
                                    guard signing?.id == file.id else { return }
                                    // Close a digitally signed file, so signing again starts from the signed copy.
                                    if choice == nil { signing?.unsaved = false } else { signing = nil }
                                },
                                moved: { [self] in if signing?.id == file.id, choice == nil { signing = nil } }))
        }
    }

    private func sign(_ data: Data, _ choice: SigningChoice) async throws -> Data {
        let ids = IdentityStore.shared
        guard let identity = ids.identities.first(where: { $0.id == choice.identity }) else { throw SigningError.badCertificate }
        let extra = choice.kind == .standard ? nil : try ids.postQuantumSigner(for: identity)
        return try await PDFEngine.run {
            if choice.kind == .postQuantum, let extra { return try DigitalSigning.sign(data, with: extra, reason: choice.reason) }
            return try DigitalSigning.sign(data, with: try identity.makeSigner(), postQuantum: extra, reason: choice.reason)
        }
    }

    // MARK: Verify

    @Published private(set) var checked: CheckedFile?

    func check(_ file: OpenedFile) { checked = CheckedFile(name: file.name, url: nil, data: file.data); recheck() }
    func closeChecked() { checked = nil }

    func recheck() {
        guard let file = checked else { return }
        let ids = IdentityStore.shared, known = ids.remembered, mine = ids.ownFingerprints, companions = ids.companions
        Task {
            let result = try? await PDFEngine.run { file.checked(known: known, mine: mine, companions: companions) }
            if let result, checked?.data == file.data { checked = result }
        }
    }

    func saveSignedVersion(_ report: SignatureReport) {
        guard let file = checked else { return }
        show(Finished(title: "The version they signed", files: [OpenedFile(name: named(file.name, "as signed"), data: file.data.prefix(report.signedLength))]))
    }
}
