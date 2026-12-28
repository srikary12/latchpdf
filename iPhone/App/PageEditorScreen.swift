import SwiftUI

/// Text being written or changed.
struct TextDraft: Identifiable {
    let id = UUID()
    var existing: Markup?
    var point = CGPoint.zero        // where the page was tapped, in page coordinates
}

/// One page with tools for adding to it. Used by both Edit and Sign.
struct PageWorkspace: View {
    @EnvironmentObject private var store: PhoneStore
    let page: PageItem
    let tools: [PageTool]
    let commit: ([Markup]) -> Void
    @Binding var tool: PageTool
    @State private var color: RGB = .black
    @State private var textSize: CGFloat = 14
    @State private var penWidth: CGFloat = 2
    @State private var selected: UUID?
    @State private var writing: TextDraft?
    @State private var creatingSignature = false
    @ObservedObject private var signatures = SignatureStore.shared
    @Environment(\.verticalSizeClass) private var height

    private var chosen: Markup? { page.markups.first { $0.id == selected } }

    var body: some View {
        VStack(spacing: 0) {
            LivePage(page: page, tool: tool, color: color, penWidth: penWidth, fillsWidth: true, selected: $selected, tapped: tap,
                     editText: { writing = TextDraft(existing: $0) }, commit: commit)
            Divider()
            if height == .compact {      // sideways: one row, so the page gets the room
                HStack(spacing: 12) {
                    HStack(spacing: 2) { ForEach(tools) { t in toolButton(t) } }.fixedSize()
                    options.frame(maxWidth: .infinity)
                }
                .padding(.horizontal, 6).padding(.vertical, 2)
            } else {
                options.frame(minHeight: 48).padding(.horizontal, 12)
                Divider()
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 2) { ForEach(tools) { t in toolButton(t) } }.padding(.horizontal, 6).padding(.vertical, 6)
                }
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            }
        }
        .toolbar(height == .compact ? .hidden : .automatic, for: .tabBar)
        .background(Color(.systemBackground))
        .sheet(item: $writing) { d in
            TextSheet(draft: d, size: d.existing?.size ?? textSize, color: d.existing?.color ?? color) { text, size, c in
                textSize = size; color = c
                write(text, size, c, d)
            }
        }
        .sheet(isPresented: $creatingSignature) { SignatureSheet() }
        .onChange(of: store.arrivals) { writing = nil; creatingSignature = false }
    }

    private func toolButton(_ t: PageTool) -> some View {
        Button {
            tool = t
            selected = nil
            if t == .sign && signatures.all.isEmpty { creatingSignature = true }
        } label: {
            VStack(spacing: 3) {
                Image(systemName: t.icon).font(.system(size: 19)).frame(height: 24)
                Text(t.title).font(.caption2)
            }
            .frame(minWidth: 52, minHeight: 46)
            .foregroundStyle(tool == t ? Color.accentColor : .primary)
            .background(tool == t ? Color.accentColor.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(tool == t ? .isSelected : [])
    }

    @ViewBuilder private var options: some View {
        if let m = chosen {
            HStack(spacing: 20) {
                Text(name(m)).font(.callout).foregroundStyle(.secondary)
                Spacer()
                if m.kind == .text { Button("Edit") { writing = TextDraft(existing: m) } }
                Button("Delete", role: .destructive) { commit(page.markups.filter { $0.id != m.id }); selected = nil }
            }
        } else if tool == .sign {
            SignaturePicker(creating: $creatingSignature)
        } else if tool == .draw {
            HStack(spacing: 10) { InkColors(color: $color); Slider(value: $penWidth, in: 0.5...10).accessibilityLabel("Pen width") }
        } else {
            Text(tool.hint).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: .infinity)
        }
    }

    private func name(_ m: Markup) -> String {
        switch m.kind {
        case .text: return "Text"; case .highlight: return "Highlight"; case .ink: return "Drawing"
        case .signature: return "Signature"; case .redact: return "Redaction"; case .erase: return "Erased area"
        }
    }

    private func tap(_ p: CGPoint) {
        if tool == .text { writing = TextDraft(point: p); return }
        guard let s = signatures.current else { creatingSignature = true; return }
        let m = page.placing(s, at: p.applying(page.pageToDisplay))
        commit(page.markups + [m])
        tool = .select      // so it can be moved and resized straight away
        selected = m.id
    }

    private func write(_ text: String, _ size: CGFloat, _ color: RGB, _ d: TextDraft) {
        let empty = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        var all = page.markups
        if let old = d.existing, let i = all.firstIndex(where: { $0.id == old.id }) {
            if empty { all.remove(at: i) } else { all[i] = page.retyped(old, text, size: size, color: color) }
        } else if !empty {
            let m = page.placing(text, size: size, color: color, at: d.point.applying(page.pageToDisplay))
            all.append(m)
            tool = .select
            selected = m.id
        }
        commit(all)
    }
}

struct InkColors: View {
    @Binding var color: RGB
    var choices: [(String, RGB)] = [("Black", .black), ("Blue", .blue), ("Red", .red), ("Green", .green)]

    var body: some View {
        HStack(spacing: 2) {
            ForEach(choices, id: \.0) { name, c in
                Button { color = c } label: {
                    Circle().fill(Color(cgColor: c.cgColor)).frame(width: 24, height: 24)
                        .overlay { Circle().strokeBorder(.secondary.opacity(0.5), lineWidth: 0.5) }
                        .padding(4).overlay { if color == c { Circle().strokeBorder(Color.accentColor, lineWidth: 2.5) } }
                        .frame(width: 40, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel(name).accessibilityAddTraits(color == c ? .isSelected : [])
            }
        }
    }
}

private struct TextSheet: View {
    @Environment(\.dismiss) private var dismiss
    let draft: TextDraft
    @State var size: CGFloat
    @State var color: RGB
    let done: (String, CGFloat, RGB) -> Void
    @State private var text = ""
    @FocusState private var typing: Bool

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                TextEditor(text: $text).focused($typing).font(.body).autocorrectionDisabled()
                    .padding(6).background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10)).scrollContentBackground(.hidden)
                    .accessibilityLabel("Text to add")
                HStack {
                    InkColors(color: $color)
                    Spacer()
                    Stepper("\(Int(size)) pt", value: $size, in: 6...96).monospacedDigit().fixedSize()
                }
            }
            .padding()
            .navigationTitle(draft.existing == nil ? "Add Text" : "Change Text").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { done(text, size, color); dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
        .onAppear { text = draft.existing?.text ?? ""; typing = true }
    }
}
