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
        .onChange(of: store.arrivals) { finishing = false }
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
    @State private var asking = CertificatePrompts.Asking()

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
                if digital { SigningOptions(choice: $choice, asking: $asking) }
                if pages.losesSignatures {
                    Section { Text("This PDF was already digitally signed. Because its pages have changed, the new copy won’t keep that signature. To keep it, digitally sign the original without placing anything on it.").font(.callout) }
                }
            }
            .modifier(CertificatePrompts(choice: $choice, asking: $asking))
            .navigationTitle(digitalOnly ? "Sign Digitally" : "Save Signed PDF").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(digital ? "Sign" : "Continue") { dismiss(); store.closingSomething(); store.saveSigning(digital ? choice : nil) }.disabled(digital && choice.identity == nil)
                }
            }
        }
    }
}

/// Everything that can pop up while choosing a certificate. It belongs to the whole form: attached to one section, iOS
/// attaches it to every row, and opening one closes the form.
private struct CertificatePrompts: ViewModifier {
    struct CertificateFile: Identifiable { let id = UUID(); let data: Data }
    struct Asking {
        var creating = false
        var picking = false
        var opening: CertificateFile?
        var deleting: SigningIdentity?
        var problem: String?
    }

    @Binding var choice: SigningChoice
    @Binding var asking: Asking
    @ObservedObject private var store = IdentityStore.shared

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $asking.creating) { CreateCertificateSheet { choice.identity = $0; asking.problem = nil } }
            .sheet(item: $asking.opening) { f in CertificatePasswordSheet(data: f.data) { choice.identity = $0; asking.problem = nil } }
            .fileImporter(isPresented: $asking.picking, allowedContentTypes: [.pkcs12]) { result in
                guard case .success(let url) = result else { return }
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                do { asking.opening = CertificateFile(data: try Data(contentsOf: url)) } catch { asking.problem = error.localizedDescription }
            }
            .alert("Delete this certificate?", isPresented: isSet($asking.deleting), presenting: asking.deleting) { d in
                Button("Delete", role: .destructive) {
                    do { try store.delete(d) } catch { asking.problem = error.localizedDescription }
                    choice.identity = store.identities.first?.id
                }
                Button("Cancel", role: .cancel) {}
            } message: { d in Text("You won’t be able to sign as “\(d.info.name)” with it again, and this can’t be undone. Files you’ve already signed stay valid.") }
    }
}

/// Certificate, reason and post-quantum options.
private struct SigningOptions: View {
    @Binding var choice: SigningChoice
    @Binding var asking: CertificatePrompts.Asking
    @ObservedObject private var store = IdentityStore.shared

    private var current: SigningIdentity? { store.identities.first { $0.id == choice.identity } }

    var body: some View {
        Section {
            if !store.identities.isEmpty {
                Picker("Sign as", selection: $choice.identity) { ForEach(store.identities) { Text($0.label).tag(Optional($0.id)) } }
            }
            Button("Create a Certificate") { asking.creating = true }.disabled(!IdentityStore.canCreate)
            Button("Use a .p12 File") { asking.picking = true }
            if let current, current.source == .own { Button("Delete This Certificate", role: .destructive) { asking.deleting = current } }
            if let problem = asking.problem { Text(problem).foregroundStyle(.red) }
        } header: { Text("Your certificate") } footer: {
            Text(current?.explanation ?? "You need a certificate to sign with. You can create one in a few seconds.")
        }
        .onAppear { store.reload(); if current == nil { choice.identity = store.identities.first?.id } }
        .onChange(of: choice.identity) { if !SigningChoice.kinds(for: current).contains(choice.kind) { choice.kind = .hybrid } }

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
                Section { SecureField("Password", text: $password).accessibilityLabel("Password").submitLabel(.go).onSubmit(open) } footer: {
                    if let problem { Text(problem).foregroundStyle(.red) } else { Text("It’s available until LatchPDF closes. Nothing is saved.") }
                }
            }
            .navigationTitle("Open Certificate File").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Open", action: open) }
            }
        }
        .presentationDetents([.medium])
    }

    private func open() {
        do { opened(try IdentityStore.shared.open(data, password: password)); dismiss() } catch { problem = error.localizedDescription; password = "" }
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
            if !signatures.all.isEmpty { ScrollView(.horizontal, showsIndicators: false) {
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
            } }
            if signatures.all.isEmpty { Text("Create a signature, then tap the page to place it.").font(.footnote).foregroundStyle(.secondary); Spacer() }
            Button(signatures.all.isEmpty ? "Create" : "New") { creating = true }.accessibilityLabel("New signature")
        }
        .alert("Delete this signature?", isPresented: isSet($deleting), presenting: deleting) { s in
            Button("Delete", role: .destructive) { do { try signatures.remove(s) } catch { store.tell(error.localizedDescription) } }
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
            SignaturePad(strokes: $strokes, color: color)
            .onGeometryChange(for: CGSize.self) { $0.size } action: { pad = $0 }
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

/// Where a signature is drawn. Strokes have up as positive, as on a PDF page.
private struct SignaturePad: UIViewRepresentable {
    @Binding var strokes: [[CGPoint]]
    let color: RGB

    func makeUIView(context: Context) -> Pad { Pad() }
    func updateUIView(_ v: Pad, context: Context) {
        v.strokes = strokes; v.color = color
        v.drew = { strokes.append($0) }
        v.setNeedsDisplay()
    }

    final class Pad: UIView {
        var strokes: [[CGPoint]] = []
        var color: RGB = .black
        var drew: ([CGPoint]) -> Void = { _ in }
        private let pen = Pen()

        init() {
            super.init(frame: .zero)
            isOpaque = false; backgroundColor = .clear; contentMode = .redraw
            isAccessibilityElement = true; accessibilityLabel = "Signature pad"; accessibilityTraits = .allowsDirectInteraction
            pen.addTarget(self, action: #selector(moved))
            addGestureRecognizer(pen)
        }
        required init?(coder: NSCoder) { fatalError("not used") }

        private var current: [CGPoint] { pen.path.points.map { CGPoint(x: $0.x, y: bounds.height - $0.y) } }

        @objc private func moved() {
            if pen.state == .ended || pen.state == .cancelled { let done = current; strokes.append(done); drew(done) }
            setNeedsDisplay()
        }

        override func draw(_ rect: CGRect) {
            guard let c = UIGraphicsGetCurrentContext() else { return }
            c.translateBy(x: 0, y: bounds.height); c.scaleBy(x: 1, y: -1)
            let live = pen.state == .began || pen.state == .changed ? [current] : []
            for s in strokes + live { Markup(kind: .ink, rect: .zero, points: s, size: 3, color: color).draw(in: c) }
        }
    }

    /// Starts as soon as the finger lands, so a downward stroke doesn't drag the sheet instead.
    private final class Pen: UIGestureRecognizer {
        private(set) var path = FingerPath()
        private weak var finger: UITouch?

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            guard finger == nil, let t = touches.first else { touches.forEach { ignore($0, for: event) }; return }
            finger = t; path.begin(t, in: view); state = .began
        }
        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) { path.follow(touches, event, in: view); state = .changed }
        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { state = .ended }
        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { state = .cancelled }
        override func reset() { super.reset(); finger = nil }
    }
}
