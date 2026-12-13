#if os(macOS)
import Combine
import Foundation
import Sparkle

/// One shared controller per application, including when the user opens another window.
@MainActor
final class MacUpdater: ObservableObject {
    private let controller = SPUStandardUpdaterController(
        startingUpdater: false, updaterDelegate: nil, userDriverDelegate: nil
    )
    private var started = false
    @Published private(set) var canCheckForUpdates = false
    @Published var automaticallyChecksForUpdates: Bool {
        didSet {
            guard oldValue != automaticallyChecksForUpdates else { return }
            controller.updater.automaticallyChecksForUpdates = automaticallyChecksForUpdates
        }
    }

    init() {
        automaticallyChecksForUpdates = controller.updater.automaticallyChecksForUpdates
        controller.updater.publisher(for: \.canCheckForUpdates)
            .assign(to: &$canCheckForUpdates)
    }

    func start() {
        // Hosted tests create their own noninteractive update probe.
        guard !started, ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil,
              NSClassFromString("XCTestCase") == nil else { return }
        started = true
        controller.startUpdater()
        let updater = controller.updater
        if updater.automaticallyChecksForUpdates && !updater.sessionInProgress {
            updater.checkForUpdatesInBackground()
        }
    }

    func checkForUpdates() {
        guard started, controller.updater.canCheckForUpdates else { return }
        // Sparkle presents update notes, download progress, errors and the relaunch choice.
        controller.checkForUpdates(nil)
    }
}
#endif
