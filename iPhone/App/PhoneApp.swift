import SwiftUI

@main
struct LatchPDFPhoneApp: App {
    @StateObject private var store = PhoneStore.shared

    init() { TemporaryFiles.clear() }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .onOpenURL { url in Task { await store.receive(url) } }
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var store: PhoneStore

    var body: some View {
        TabView(selection: $store.tool) {
            Tab("Unlock", systemImage: "lock.open", value: PhoneStore.Tool.unlock) { UnlockScreen() }
            Tab("Edit", systemImage: "doc.on.doc", value: PhoneStore.Tool.edit) { EditScreen() }
            Tab("Compress", systemImage: "arrow.down.right.and.arrow.up.left", value: PhoneStore.Tool.compress) { CompressScreen() }
            Tab("Sign", systemImage: "signature", value: PhoneStore.Tool.sign) { SignScreen() }
            Tab("Verify", systemImage: "checkmark.seal", value: PhoneStore.Tool.verify) { VerifyScreen() }
        }
        .overlay { if store.busy { BusyCover() } }
        .fileImporter(isPresented: $store.isPicking, allowedContentTypes: store.pickedTypes, allowsMultipleSelection: store.picksSeveral) { result in
            store.picked(result)
        }
        .sheet(item: $store.finished) { FinishedSheet(finished: $0) }
        .alert(store.question?.title ?? "", isPresented: isSet($store.question), presenting: store.question) { q in
            Button(q.action, role: q.destructive ? .destructive : nil) { store.closingSomething(); q.perform() }
            Button("Cancel", role: .cancel) { store.closingSomething() }
        } message: { Text($0.detail) }
        .alert("Something went wrong", isPresented: isSet($store.message)) { Button("OK") { store.closingSomething() } } message: { Text(store.message ?? "") }
        .confirmationDialog(store.arrived?.name ?? "", isPresented: isSet($store.arrived), titleVisibility: .visible, presenting: store.arrived) { file in
            ForEach(file.isPDF ? PhoneStore.Tool.allCases : [.edit], id: \.self) { t in Button(t.action) { store.closingSomething(); store.open([file], in: t) } }
            Button("Cancel", role: .cancel) {}
        } message: { _ in Text("What would you like to do with it?") }
    }
}

/// True while an optional has a value; setting it to false clears it.
func isSet<T>(_ value: Binding<T?>) -> Binding<Bool> { Binding(get: { value.wrappedValue != nil }, set: { if !$0 { value.wrappedValue = nil } }) }

private struct BusyCover: View {
    var body: some View {
        ZStack {
            Color.black.opacity(0.15).ignoresSafeArea()
            ProgressView().controlSize(.large).padding(28).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        }
        .accessibilityElement(children: .ignore).accessibilityLabel("Working")
    }
}

/// What a tool shows before a file is open.
struct EmptyTool: View {
    let icon: String
    let title: String
    let detail: String
    var action = "Choose a PDF"
    let choose: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: icon)
        } description: { Text(detail) } actions: {
            Button(action, action: choose).buttonStyle(.borderedProminent).controlSize(.large)
        }
    }
}
