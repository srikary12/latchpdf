import SwiftUI

struct UnlockScreen: View {
    @EnvironmentObject private var store: PhoneStore
    @State private var password = ""
    @FocusState private var typing: Bool

    private var waiting: [UnlockJob] { store.jobs.filter(\.needsWork) }
    private var needsPassword: Bool { waiting.contains { $0.status != .restricted } }

    var body: some View {
        NavigationStack {
            Group {
                if store.jobs.isEmpty {
                    EmptyTool(icon: "lock.open", title: "Unlock PDFs", detail: "Type the password you know and save copies that open without it. Your originals aren’t changed.",
                              action: "Choose PDFs") { store.choose(for: .unlock) }
                } else { list }
            }
            .navigationTitle("Unlock")
            .toolbar {
                if !store.jobs.isEmpty {
                    ToolbarItem(placement: .cancellationAction) { Button("Clear") { store.jobs = []; password = "" } }
                    ToolbarItem(placement: .primaryAction) { Button { store.choose(for: .unlock) } label: { Label("Add PDFs", systemImage: "plus") } }
                }
            }
        }
        .onChange(of: waiting.count) { if waiting.isEmpty { password = "" } }
    }

    private var list: some View {
        List {
            Section {
                ForEach(store.jobs) { job in
                    HStack(spacing: 12) {
                        Image(systemName: icon(job.status).0).foregroundStyle(icon(job.status).1).frame(width: 24)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(job.file.name).lineLimit(2)
                            Text(describe(job.status)).font(.callout).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        if job.status == .notProtected {
                            Menu {
                                ForEach([PhoneStore.Tool.edit, .compress, .sign, .verify], id: \.self) { t in
                                    Button(t.action) { store.jobs.removeAll { $0.id == job.id }; store.open([job.file], in: t) }
                                }
                            } label: { Label("Use in another tool", systemImage: "ellipsis.circle").labelStyle(.iconOnly) }
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
                .onDelete { store.jobs.remove(atOffsets: $0) }
            }
            if !waiting.isEmpty {
                Section {
                    if needsPassword {
                        SecureField("Password", text: $password).accessibilityLabel("Password").focused($typing).submitLabel(.go).onSubmit(unlock)
                    }
                    Button(waiting.count == 1 ? "Unlock" : "Unlock \(waiting.count) PDFs", action: unlock)
                        .fontWeight(.semibold).disabled(needsPassword && password.isEmpty)
                } footer: { if waiting.count > 1 && needsPassword { Text("The password is tried on every PDF in the list.") } }
            }
        }
    }

    private func unlock() {
        guard !(needsPassword && password.isEmpty) else { return }
        typing = false
        store.unlock(password)
    }

    private func icon(_ s: UnlockJob.Status) -> (String, Color) {
        switch s {
        case .locked, .restricted: return ("lock.fill", .secondary)
        case .notProtected: return ("lock.open", .secondary)
        case .wrongPassword, .failed: return ("exclamationmark.triangle.fill", .orange)
        }
    }

    private func describe(_ s: UnlockJob.Status) -> String {
        switch s {
        case .locked: return "Needs a password"
        case .restricted: return "Opens without a password, but has restrictions that will be removed"
        case .notProtected: return "Not protected, nothing to do"
        case .wrongPassword: return "That password didn’t work"
        case .failed(let m): return m
        }
    }
}
