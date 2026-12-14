#if os(macOS)
import AppKit
import Combine
import Sparkle

/// Only switch hosts for transport errors. Both appcasts and their enclosures
/// must still pass Sparkle's built-in checks against the same embedded key.
enum MacUpdateRoute {
    static let releasePage = "https://github.com/Kinnuch/QommonHealth/releases/latest"
    static let fallback = releasePage + "/download/appcast.xml"

    static func installationProblem(at url: URL, readOnly: Bool) -> String? {
        if url.pathComponents.contains("AppTranslocation") || readOnly {
            return "当前应用位于只读磁盘映像或系统临时目录。请退出 QommonHealth，在访达中把它拖入「应用程序」，再从那里打开并检查更新。"
        }
        return nil
    }

    static func chain(_ error: Error) -> [NSError] {
        var result = [error as NSError]
        while result.count < 8, let cause = result.last?.userInfo[NSUnderlyingErrorKey] as? NSError {
            result.append(cause)
        }
        return result
    }

    static func shouldRetry(_ error: Error, usingFallback: Bool) -> Bool {
        guard !usingFallback else { return false }
        let errors = chain(error)
        // Sparkle 2.10 wraps feed/package network failures in SUDownloadError.
        guard errors.allSatisfy({ $0.domain != SUSparkleErrorDomain || $0.code == 2001 }),
              !errors.contains(where: { $0.domain == NSURLErrorDomain && $0.code == NSURLErrorCancelled })
        else { return false }
        return errors.contains { value in
            guard value.domain == NSURLErrorDomain else { return false }
            switch value.code {
            case NSURLErrorTimedOut, NSURLErrorCannotFindHost, NSURLErrorCannotConnectToHost,
                 NSURLErrorDNSLookupFailed, NSURLErrorNetworkConnectionLost,
                 NSURLErrorBadServerResponse, NSURLErrorResourceUnavailable:
                return true
            default: return false
            }
        }
    }

    static func describe(_ error: Error, source: String) -> String? {
        let errors = chain(error)
        if errors.contains(where: { $0.domain == NSURLErrorDomain && $0.code == NSURLErrorCancelled }) {
            return nil
        }
        let first = error as NSError
        let message: String
        switch (first.domain, first.code) {
        case (SUSparkleErrorDomain, 1001), (SUSparkleErrorDomain, 4007), (SUSparkleErrorDomain, 4008):
            return nil // No newer version, user cancelled, or authorization was deferred.
        case (SUSparkleErrorDomain, 1003), (SUSparkleErrorDomain, 1005):
            message = "请把应用拖入「应用程序」，退出当前副本，再从「应用程序」打开。"
        case (SUSparkleErrorDomain, 3001), (SUSparkleErrorDomain, 3002):
            message = "更新签名或完整性校验失败，已停止安装。"
        case (SUSparkleErrorDomain, 4012):
            message = "当前安装目录无法写入，请检查应用的安装位置和用户权限。"
        default:
            message = first.localizedDescription
        }
        let codes = errors.map { "\($0.domain) \($0.code)" }.joined(separator: " → ")
        return "\(message)\n\n\(source) · \(codes)"
    }
}

@MainActor
final class MacUpdater: NSObject, ObservableObject, SPUUpdaterDelegate {
    private lazy var controller = SPUStandardUpdaterController(
        startingUpdater: false, updaterDelegate: self, userDriverDelegate: nil
    )
    private var started = false
    private var usingFallback = false
    private var userInitiated = false
    @Published private(set) var diagnostic: String?
    @Published private(set) var canCheckForUpdates = false
    @Published var automaticallyChecksForUpdates = true {
        didSet {
            guard oldValue != automaticallyChecksForUpdates else { return }
            controller.updater.automaticallyChecksForUpdates = automaticallyChecksForUpdates
        }
    }

    override init() {
        super.init()
        automaticallyChecksForUpdates = controller.updater.automaticallyChecksForUpdates
        controller.updater.publisher(for: \.canCheckForUpdates)
            .assign(to: &$canCheckForUpdates)
    }

    func start() {
        guard !started, ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil,
              NSClassFromString("XCTestCase") == nil else { return }
        let url = Bundle.main.bundleURL
        // A sandboxed process cannot test the installer's access to /Applications.
        // Check the volume here and let Installer.xpc request authorization if needed.
        let readOnly = (try? url.resourceValues(forKeys: [.volumeIsReadOnlyKey]))?.volumeIsReadOnly == true
        if let problem = MacUpdateRoute.installationProblem(at: url, readOnly: readOnly) {
            diagnostic = problem
            canCheckForUpdates = true
            return
        }
        do {
            try controller.updater.start()
            started = true
            if automaticallyChecksForUpdates && !controller.updater.sessionInProgress {
                controller.updater.checkForUpdatesInBackground()
            }
        } catch {
            diagnostic = MacUpdateRoute.describe(error, source: "启动更新服务")
            canCheckForUpdates = true
        }
    }

    func checkForUpdates() {
        guard started else { showDiagnostics(); return }
        guard controller.updater.canCheckForUpdates else { return }
        userInitiated = true
        controller.checkForUpdates(nil)
    }

    func openDownloadPage() {
        if let url = URL(string: MacUpdateRoute.releasePage) {
            NSWorkspace.shared.open(url)
        }
    }

    func showDiagnostics() {
        let alert = NSAlert()
        alert.messageText = "检查更新"
        alert.informativeText = diagnostic ?? "当前没有记录到更新错误。"
        alert.addButton(withTitle: "好")
        alert.addButton(withTitle: "手动下载最新版…")
        if alert.runModal() == .alertSecondButtonReturn { openDownloadPage() }
    }

    func feedURLString(for updater: SPUUpdater) -> String? {
        usingFallback ? MacUpdateRoute.fallback : nil
    }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: Error?) {
        let manual = userInitiated
        userInitiated = false
        let wasFallback = usingFallback
        usingFallback = false
        guard let error else {
            diagnostic = nil
            return
        }
        diagnostic = MacUpdateRoute.describe(error, source: wasFallback ? "GitHub Release 备用源" : "GitHub 主源")
        guard MacUpdateRoute.shouldRetry(error, usingFallback: wasFallback) else { return }

        // Sparkle finishes scheduling the current session after this delegate returns.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.started, !updater.sessionInProgress,
                  manual || self.automaticallyChecksForUpdates else { return }
            self.usingFallback = true
            self.userInitiated = manual
            if manual {
                self.controller.checkForUpdates(nil)
            } else {
                updater.checkForUpdatesInBackground()
            }
        }
    }
}
#endif
