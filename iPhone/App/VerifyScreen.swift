import SwiftUI

/// Checks the digital signatures in a PDF.
struct VerifyScreen: View {
    @EnvironmentObject private var store: PhoneStore
    @ObservedObject private var identities = IdentityStore.shared
    @State private var remembering: SignatureReport?
    @State private var name = ""

    var body: some View {
        NavigationStack {
            Group {
                if let file = store.checked {
                    List {
                        Section { Text(file.summary) } header: { Text(file.name).textCase(nil) }
                        ForEach(file.reports) { r in SignatureSection(report: r) { name = r.certificate?.name ?? ""; remembering = r } }
                    }
                } else {
                    EmptyTool(icon: "checkmark.seal", title: "Check signatures", detail: "See who digitally signed a PDF and whether it has changed since.") { store.choose(for: .verify) }
                }
            }
            .navigationTitle("Verify")
            .toolbar {
                if store.checked != nil {
                    ToolbarItem(placement: .cancellationAction) { Button("Close") { store.closeChecked() } }
                    ToolbarItem(placement: .primaryAction) { Button("Open Another") { store.choose(for: .verify) } }
                }
            }
        }
        .onChange(of: identities.remembered) { store.recheck() }
        .alert("Remember this signer?", isPresented: isSet($remembering), presenting: remembering) { r in
            TextField("Name", text: $name)
            Button("Remember") {
                guard let c = r.certificate else { return }
                do { try identities.remember(c, as: name, postQuantum: r.postQuantumCertificate) } catch { store.message = error.localizedDescription }
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Anyone can put any name on a certificate. First ask the person to read you their fingerprint, by phone or face to face, and check it matches the one shown here.")
        }
    }
}

private struct SignatureSection: View {
    @EnvironmentObject private var store: PhoneStore
    let report: SignatureReport
    let remember: () -> Void

    var body: some View {
        Section {
            Label { Text(report.title).font(.headline) } icon: { Image(systemName: report.symbol).foregroundStyle(report.tint) }
            ForEach(report.lines, id: \.self) { Text($0).font(.callout) }
            if let c = report.certificate, report.verdict != .bad {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Certificate fingerprint").font(.caption).foregroundStyle(.secondary)
                    Text(c.groupedFingerprint).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                }
            }
            if report.later == .changes { Button("Get the Version They Signed") { store.saveSignedVersion(report) } }
            if report.canRemember { Button("Remember This Signer") { remember() } }
            if case .remembered = report.identity, let c = report.certificate {
                Button("Forget This Signer") { do { try IdentityStore.shared.forget(c) } catch { store.message = error.localizedDescription } }
            }
        }
    }
}
