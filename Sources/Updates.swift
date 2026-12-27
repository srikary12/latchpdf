import SwiftUI

// The website's download updates itself with Sparkle (sparkle-project.org). It's left out of App Store copies, which
// Apple updates, and copies built with `make install`. Sparkle's separate downloader goes online, so this app doesn't
// need permission to. See docs/RELEASING.md.
#if SPARKLE
import Sparkle

@MainActor
final class Updates: ObservableObject {
    static let shared = Updates()
    private let controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
    @Published private(set) var ready = false
    @Published private var automatic = false

    /// Sparkle also asks about this the second time the app opens.
    var checksAutomatically: Bool {
        get { automatic }
        set { controller.updater.automaticallyChecksForUpdates = newValue }
    }

    private init() {
        controller.updater.publisher(for: \.canCheckForUpdates).assign(to: &$ready)
        controller.updater.publisher(for: \.automaticallyChecksForUpdates).assign(to: &$automatic)
    }

    func check() { controller.checkForUpdates(nil) }
}

struct UpdateCommands: Commands {
    @ObservedObject private var updates = Updates.shared

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            Button("Check for Updates…") { updates.check() }.disabled(!updates.ready)
            Toggle("Check for Updates Automatically", isOn: $updates.checksAutomatically)
        }
    }
}
#else
struct UpdateCommands: Commands {
    var body: some Commands { EmptyCommands() }
}
#endif
