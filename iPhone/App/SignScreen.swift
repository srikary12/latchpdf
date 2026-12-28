import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Opens one PDF to place a signature on it, sign it digitally, or both.
struct SignScreen: View {
    @EnvironmentObject private var store: PhoneStore
    @State private var tool: PageTool = .sign
    @State private var finishing = false

    var body: some View {
        NavigationStack {
            Group {
                if let file = store.signing {
                    PageWorkspace(page: file.pages[file.index], tools: [.sign, .text, .select], commit: { store.setSigningMarkups($0, for: file.pages[file.index].id) }, tool: $tool)
                        .id(file.id)
                        .safeAreaInset(edge: .top, spacing: 0) { if file.pages.count > 1 { pageBar(file) } }
                } else {
                    EmptyTool(icon: "signature", title: "Sign a PDF",
                              detail: "Place your signature on the page, add a digital signature that shows if the file is changed later, or do both.") { store.choose(for: .sign) }
                }
            }
            .navigationTitle(store.signing?.name ?? "Sign")
            .navigationBarTitleDisplayMode(store.signing == nil ? .automatic : .inline)
            .toolbar {
                if let file = store.signing {
                    ToolbarItem(placement: .cancellationAction) { Button("Close") { store.closeSigning() } }
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        Button("Undo", systemImage: "arrow.uturn.backward") { store.undoSigning() }.disabled(file.undo.isEmpty)
                        Button("Next") { finishing = true }.fontWeight(.semibold)
                    }
                }
            }
        }
        .onChange(of: store.signing?.id) { tool = .sign }
        .sheet(isPresented: $finishing) { if let file = store.signing { FinishSigningSheet(pages: file.pages) } }
    }

    private func pageBar(_ file: SigningFile) -> some View {
        HStack {
            Button("Previous Page", systemImage: "chevron.left") { store.turnSigningPage(-1) }.disabled(file.index == 0)
            Spacer()
            Text("Page \(file.index + 1) of \(file.pages.count)").font(.footnote).monospacedDigit().foregroundStyle(.secondary)
            Spacer()
            Button("Next Page", systemImage: "chevron.right") { store.turnSigningPage(1) }.disabled(file.index == file.pages.count - 1)
        }
        .labelStyle(.iconOnly).padding(.horizontal, 20).frame(height: 40).background(.bar)
    }
}

struct FinishSigningSheet: View {
    @EnvironmentObject private var store: PhoneStore
    @Environment(\.dismiss) private var dismiss
    let pages: [PageItem]
    @State private var choice = SigningChoice()
    @State private var digital: Bool

    init(pages: [PageItem]) {
        self.pages = pages
        _digital = State(initialValue: pages.untouchedData != nil)
    }

    /// With nothing placed on the pages, a digital signature is the only thing to add.
    private var digitalOnly: Bool { pages.untouchedData != nil }

    var body: some View {
        NavigationStack {
            Form {
                if digitalOnly {
                    Section { Text("You haven’t placed anything on the pages, so this signature won’t be visible on them. PDF readers show it separately.").font(.callout) }
                } else {
                    Section {
                        Picker("Digital signature", selection: $digital.animation()) {
                            Text("No, just save it").tag(false)
                            Text("Yes, sign it digitally").tag(true)
                        }
                        .pickerStyle(.inline).labelsHidden()
                    } header: { Text("Does it also need a digital signature?") } footer: { Text("It shows who signed the file and whether it’s changed later.") }
                }
                if digital { SigningOptions(choice: $choice) }
                if pages.losesSignatures {
                    Section { Text("This PDF was already digitally signed. Because its pages have changed, the new copy won’t keep that signature. To keep it, digitally sign the original without placing anything on it.").font(.callout) }
                }
            }
            .navigationTitle(digitalOnly ? "Sign Digitally" : "Save Signed PDF").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(digital ? "Sign" : "Continue") { dismiss(); store.saveSigning(digital ? choice : nil) }.disabled(digital && choice.identity == nil)
                }
            }
        }
    }
}

/// Certificate, reason and post-quantum options.
private struct SigningOptions: View {
    @Binding var choice: SigningChoice
    @ObservedObject private var store = IdentityStore.shared
    @State private var creating = false
    @State private var picking = false
    @State private var opening: CertificateFile?
    @State private var deleting: SigningIdentity?
    @State private var problem: String?

    private struct CertificateFile: Identifiable { let id = UUID(); let data: Data }
    private var current: SigningIdentity? { store.identities.first { $0.id == choice.identity } }

    var body: some View {
        Section {
            if !store.identities.isEmpty {
                Picker("Sign as", selection: $choice.identity) { ForEach(store.identities) { Text($0.label).tag(Optional($0.id)) } }
            }
            Button("Create a Certificate") { creating = true }.disabled(!IdentityStore.canCreate)
            Button("Use a .p12 File") { picking = true }
            if let current, current.source == .own { Button("Delete This Certificate", role: .destructive) { deleting = current } }
            if let problem { Text(problem).foregroundStyle(.red) }
        } header: { Text("Your certificate") } footer: {
            Text(current?.explanation ?? "You need a certificate to sign with. You can create one in a few seconds.")
        }
        .onAppear { store.reload(); if current == nil { choice.identity = store.identities.first?.id } }
        .onChange(of: choice.identity) { if !SigningChoice.kinds(for: current).contains(choice.kind) { choice.kind = .hybrid } }
        .sheet(isPresented: $creating) { CreateCertificateSheet { choice.identity = $0; problem = nil } }
        .sheet(item: $opening) { f in CertificatePasswordSheet(data: f.data) { choice.identity = $0; problem = nil } }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.pkcs12]) { result in
            guard case .success(let url) = result else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do { opening = CertificateFile(data: try Data(contentsOf: url)) } catch { problem = error.localizedDescription }
        }
        .alert("Delete this certificate?", isPresented: isSet($deleting), presenting: deleting) { d in
            Button("Delete", role: .destructive) {
                do { try store.delete(d) } catch { problem = error.localizedDescription }
                choice.identity = store.identities.first?.id
            }
            Button("Cancel", role: .cancel) {}
        } message: { d in Text("You won’t be able to sign as “\(d.info.name)” with it again, and this can’t be undone. Files you’ve already signed stay valid.") }

        if !store.identities.isEmpty {
            Section { TextField("Reason (optional), such as “I approve this”", text: $choice.reason) }
            Section {
                Picker("Security", selection: $choice.kind) { ForEach(SigningChoice.kinds(for: current), id: \.self) { Text($0.title).tag($0) } }
                    .pickerStyle(.inline).labelsHidden().disabled(!IdentityStore.hasPostQuantum)
            } header: { Text("Security") } footer: { Text(choice.kind.explanation) }
        }
    }
}

private struct CreateCertificateSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var email = ""
    @State private var problem: String?
    let created: (String) -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name).textContentType(.name)
                    TextField("Email (optional)", text: $email).textContentType(.emailAddress).keyboardType(.emailAddress).textInputAutocapitalization(.never)
                } footer: {
                    Text("Your name and email are visible to anyone who gets a file you sign. The private key stays in this iPhone’s Secure Enclave and can’t be copied, so each device needs its own certificate.")
                }
                if let problem { Text(problem).foregroundStyle(.red) }
            }
            .navigationTitle("Create a Certificate").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") {
                        do {
                            created(try IdentityStore.shared.create(name: name.trimmingCharacters(in: .whitespaces), email: email.trimmingCharacters(in: .whitespaces)))
                            dismiss()
                        } catch { problem = error.localizedDescription }
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

private struct CertificatePasswordSheet: View {
    @Environment(\.dismiss) private var dismiss
    let data: Data
    let opened: (String) -> Void
    @State private var password = ""
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            Form {
                Section { SecureField("Password", text: $password) } footer: { Text("It’s available until LatchPDF closes. Nothing is saved.") }
                if let problem { Text(problem).foregroundStyle(.red) }
            }
            .navigationTitle("Open Certificate File").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Open") { do { opened(try IdentityStore.shared.open(data, password: password)); dismiss() } catch { problem = error.localizedDescription } }
                }
            }
        }
        .presentationDetents([.medium])
    }
}

/// Saved signatures, shown while signing.
struct SignaturePicker: View {
    @EnvironmentObject private var store: PhoneStore
    @ObservedObject private var signatures = SignatureStore.shared
    @Binding var creating: Bool
    @State private var deleting: SignatureImage?

    var body: some View {
        HStack(spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(signatures.all.enumerated()), id: \.element.id) { i, s in
                        Button { signatures.current = s } label: {
                            Image(decorative: s.image, scale: 1).resizable().scaledToFit().frame(width: 84, height: 30).padding(4)
                                .background(Color.white, in: RoundedRectangle(cornerRadius: 7))
                                .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(signatures.current == s ? Color.accentColor : .secondary.opacity(0.4), lineWidth: signatures.current == s ? 2 : 1) }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Signature \(i + 1)").accessibilityAddTraits(signatures.current == s ? .isSelected : [])
                        .contextMenu { Button("Delete Signature", systemImage: "trash", role: .destructive) { deleting = s } }
                    }
                }
            }
            Button("New") { creating = true }.accessibilityLabel("New signature")
        }
        .alert("Delete this signature?", isPresented: isSet($deleting), presenting: deleting) { s in
            Button("Delete", role: .destructive) { do { try signatures.remove(s) } catch { store.message = error.localizedDescription } }
            Button("Cancel", role: .cancel) {}
        } message: { _ in Text("It’s removed from LatchPDF for good. Pages you’ve already signed keep it.") }
    }
}

struct SignatureSheet: View {
    private enum Mode: Hashable { case draw, type, photo }

    @Environment(\.dismiss) private var dismiss
    @State private var mode: Mode = .draw
    @State private var color: RGB = .black
    @State private var strokes: [[CGPoint]] = []       // up is positive, as on a PDF page
    @State private var pad = CGSize(width: 1, height: 1)
    @State private var text = ""
    @State private var font = SignatureMaker.fonts.first ?? "Helvetica"
    @State private var picked: PhotosPickerItem?
    @State private var photo: CGImage?
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Picker("Method", selection: $mode) { Text("Draw").tag(Mode.draw); Text("Type").tag(Mode.type); Text("Photo").tag(Mode.photo) }.pickerStyle(.segmented)
                ZStack {
                    RoundedRectangle(cornerRadius: 12).fill(.white)
                    content
                    RoundedRectangle(cornerRadius: 12).strokeBorder(.secondary.opacity(0.4)).allowsHitTesting(false)
                }
                .frame(height: 200)
                controls
                if let problem { Text(problem).font(.callout).foregroundStyle(.red) }
                Text("Saved only on this iPhone.").font(.footnote).foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            .padding()
            .navigationTitle("New Signature").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(isEmpty) }
            }
        }
        .interactiveDismissDisabled(!isEmpty)
        .onChange(of: mode) { problem = nil }
        .onChange(of: picked) {
            guard let picked else { return }
            Task {
                photo = (try? await picked.loadTransferable(type: Data.self)).flatMap { $0 }.flatMap(SignatureMaker.imported)
                problem = photo == nil ? "Couldn’t find a signature in that photo. Try dark ink on plain white paper." : nil
            }
        }
    }

    @ViewBuilder private var content: some View {
        switch mode {
        case .draw:
            Canvas { context, size in
                context.withCGContext { c in
                    c.translateBy(x: 0, y: size.height); c.scaleBy(x: 1, y: -1)
                    for s in strokes { Markup(kind: .ink, rect: .zero, points: s, size: 3, color: color).draw(in: c) }
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .local).onChanged { g in
                let p = CGPoint(x: g.location.x, y: pad.height - g.location.y)
                if g.translation == .zero && g.location == g.startLocation { strokes.append([p]) }
                else if strokes.isEmpty { strokes = [[p]] } else { strokes[strokes.count - 1].append(p) }
            })
            .onGeometryChange(for: CGSize.self) { $0.size } action: { pad = $0 }
            .accessibilityLabel("Signature pad").accessibilityAddTraits(.allowsDirectInteraction)
            if strokes.isEmpty { Text("Sign here with your finger").foregroundStyle(.gray).allowsHitTesting(false) }
        case .type: if let image = SignatureMaker.typed(text, font: font, color: color) { preview(image) }
        case .photo: if let photo { preview(photo) }
        }
    }

    private func preview(_ image: CGImage) -> some View { Image(decorative: image, scale: 1).resizable().scaledToFit().padding(24) }

    @ViewBuilder private var controls: some View {
        let inks = InkColors(color: $color, choices: [("Black", .black), ("Blue", .blue)])
        switch mode {
        case .draw: HStack { inks; Spacer(); Button("Clear") { strokes = [] }.disabled(strokes.isEmpty) }
        case .type:
            TextField("Your name", text: $text).textFieldStyle(.roundedBorder).autocorrectionDisabled()
            HStack { inks; Spacer(); Picker("Style", selection: $font) { ForEach(SignatureMaker.fonts, id: \.self) { Text($0).tag($0) } } }
        case .photo:
            PhotosPicker("Choose a Photo", selection: $picked, matching: .images).buttonStyle(.bordered)
            Text("Use a photo of your signature on plain white paper.").font(.callout).foregroundStyle(.secondary)
        }
    }

    private var isEmpty: Bool {
        switch mode {
        case .draw: return strokes.isEmpty
        case .type: return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .photo: return photo == nil
        }
    }

    private func save() {
        let image: CGImage?
        switch mode {
        case .draw: image = SignatureMaker.drawn(strokes, width: 3, color: color, pad: pad)
        case .type: image = SignatureMaker.typed(text, font: font, color: color)
        case .photo: image = photo
        }
        guard let image else { problem = "There’s nothing to save yet."; return }
        do { try SignatureStore.shared.add(image); dismiss() } catch { problem = error.localizedDescription }
    }
}
