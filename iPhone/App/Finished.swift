import SwiftUI
import UIKit

/// Copies on disk just long enough to save or share them. iOS keeps them encrypted while the phone is locked.
enum TemporaryFiles {
    private static var folder: URL { FileManager.default.temporaryDirectory.appendingPathComponent("Finished", isDirectory: true) }

    static func write(_ files: [OpenedFile]) throws -> [URL] {
        let place = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        var used: Set<String> = []
        return try files.map { f in
            var name = f.name, n = 2
            while !used.insert(name.lowercased()).inserted { name = (f.name as NSString).deletingPathExtension + " \(n).pdf"; n += 1 }
            let url = place.appendingPathComponent(name)
            try f.data.write(to: url, options: [.atomic, .completeFileProtection])
            return url
        }
    }

    static func clear() { try? FileManager.default.removeItem(at: folder) }

    /// Some apps hand over a copy instead of the original. iOS leaves those for us to tidy up.
    static func removeIfCopied(_ url: URL) {
        let inbox = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Inbox").standardizedFileURL.path
        if url.standardizedFileURL.path.hasPrefix(inbox + "/") { try? FileManager.default.removeItem(at: url) }
    }
}

/// Where a finished PDF goes: saved, shared, or on to another tool.
struct FinishedSheet: View {
    @EnvironmentObject private var store: PhoneStore
    @Environment(\.dismiss) private var dismiss
    let finished: Finished
    @State private var urls: [URL] = []
    @State private var problem: String?
    @State private var saving = false
    @State private var sharing = false
    @State private var isSaved = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(finished.files) { f in
                        LabeledContent { Text(fileSize(f.data.count)) } label: { Label(f.name, systemImage: "doc.fill").lineLimit(2) }
                    }
                } footer: { if isSaved { Label("Saved. Your original is unchanged.", systemImage: "checkmark.circle.fill").foregroundStyle(.green) } }
                Section {
                    Button { saving = true } label: { Label("Save to Files", systemImage: "folder") }
                    Button { sharing = true } label: { Label("Share", systemImage: "square.and.arrow.up") }
                }
                .disabled(urls.isEmpty)
                if !next.isEmpty {
                    Section("Keep working on it") {
                        ForEach(next, id: \.self) { t in Button(t.action) { move(to: t) } }
                    }
                }
                if let problem { Text(problem).foregroundStyle(.red) }
            }
            .navigationTitle(finished.title).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
        .onAppear { do { urls = try TemporaryFiles.write(finished.files) } catch { problem = error.localizedDescription } }
        .onDisappear { TemporaryFiles.clear() }
        .sheet(isPresented: $saving) { SavePicker(urls: urls) { if $0 { markSaved() } }.ignoresSafeArea() }
        .sheet(isPresented: $sharing) { ShareSheet(urls: urls) { if $0 { markSaved() } }.ignoresSafeArea().presentationDetents([.medium, .large]) }
    }

    /// Verify only reads files, so a signed copy has to be saved before going there or it would be lost.
    private var next: [PhoneStore.Tool] { finished.next.filter { $0 != .verify || isSaved } }

    private func markSaved() { isSaved = true; finished.saved() }

    private func move(to tool: PhoneStore.Tool) {
        let files = finished.files.map { OpenedFile(name: $0.name, data: $0.data, unsaved: !isSaved) }
        dismiss()
        store.closingSomething()
        finished.moved()
        store.open(files, in: tool)
    }
}

private struct SavePicker: UIViewControllerRepresentable {
    let urls: [URL]
    let done: (Bool) -> Void

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let p = UIDocumentPickerViewController(forExporting: urls, asCopy: true)
        p.delegate = context.coordinator
        return p
    }
    func updateUIViewController(_ p: UIDocumentPickerViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(done: done) }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let done: (Bool) -> Void
        init(done: @escaping (Bool) -> Void) { self.done = done }
        func documentPicker(_ c: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { done(!urls.isEmpty) }
    }
}

private struct ShareSheet: UIViewControllerRepresentable {
    let urls: [URL]
    let done: (Bool) -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let v = UIActivityViewController(activityItems: urls, applicationActivities: nil)
        v.completionWithItemsHandler = { _, completed, _, _ in done(completed) }
        return v
    }
    func updateUIViewController(_ v: UIActivityViewController, context: Context) {}
}
