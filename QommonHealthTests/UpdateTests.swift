#if os(macOS)
import Foundation
import Sparkle
import XCTest
@testable import QommonHealth

final class UpdateTests: XCTestCase {
    @MainActor
    func testSparkleDelegateSelectorsAreWired() async {
        let updater = MacUpdater()
        XCTAssertTrue(updater.responds(to: NSSelectorFromString("feedURLStringForUpdater:")))
        XCTAssertTrue(updater.responds(to: NSSelectorFromString("updater:didFinishUpdateCycleForUpdateCheck:error:")))
    }

    func testOnlyTransientTransportErrorsRetryOnce() {
        let timeout = NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut)
        let download = NSError(domain: SUSparkleErrorDomain, code: 2001,
                               userInfo: [NSUnderlyingErrorKey: timeout])
        XCTAssertTrue(MacUpdateRoute.shouldRetry(download, usingFallback: false))
        XCTAssertFalse(MacUpdateRoute.shouldRetry(download, usingFallback: true))
        for code in [1000, 1001, 1003, 1005, 3001, 3002, 4007, 4008, 4012] {
            let error = NSError(domain: SUSparkleErrorDomain, code: code,
                                userInfo: [NSUnderlyingErrorKey: timeout])
            XCTAssertFalse(MacUpdateRoute.shouldRetry(error, usingFallback: false))
        }
        for code in [NSURLErrorCancelled, NSURLErrorServerCertificateUntrusted, NSURLErrorSecureConnectionFailed] {
            let error = NSError(domain: NSURLErrorDomain, code: code)
            XCTAssertFalse(MacUpdateRoute.shouldRetry(error, usingFallback: false))
        }
        let cancelled = NSError(domain: NSURLErrorDomain, code: NSURLErrorCancelled)
        XCTAssertNil(MacUpdateRoute.describe(cancelled, source: "测试"))
        XCTAssertTrue(MacUpdateRoute.describe(download, source: "测试")?.contains("-1001") == true)
    }

    func testWritableInstallationAndTranslocatedCopies() {
        let app = URL(fileURLWithPath: "/Applications/QommonHealth.app")
        XCTAssertNil(MacUpdateRoute.installationProblem(at: app, readOnly: false))
        XCTAssertNotNil(MacUpdateRoute.installationProblem(at: app, readOnly: true))
        let temporary = URL(fileURLWithPath: "/private/var/folders/test/AppTranslocation/UUID/d/QommonHealth.app")
        XCTAssertNotNil(MacUpdateRoute.installationProblem(at: temporary, readOnly: false))
        XCTAssertEqual(MacUpdateRoute.fallback,
                       "https://github.com/Kinnuch/QommonHealth/releases/latest/download/appcast.xml")
    }

    func testSignedUpdateConfiguration() throws {
        let info = try XCTUnwrap(Bundle.main.infoDictionary)
        XCTAssertEqual(info["SUFeedURL"] as? String,
                       "https://raw.githubusercontent.com/Kinnuch/QommonHealth/main/updates/appcast.xml")
        let publicKey = try XCTUnwrap(info["SUPublicEDKey"] as? String)
        XCTAssertEqual(Data(base64Encoded: publicKey)?.count, 32)
        for field in ["SUEnableInstallerLauncherService", "SUEnableDownloaderService",
                      "SURequireSignedFeed", "SUVerifyUpdateBeforeExtraction", "SUEnableAutomaticChecks"] {
            XCTAssertEqual(info[field] as? Bool, true, field)
        }
        XCTAssertEqual(info["SUAutomaticallyUpdate"] as? Bool, false)
        XCTAssertEqual(info["SUAllowsAutomaticUpdates"] as? Bool, false)
    }

    func testSparkleComparesBuildNumbersNumerically() {
        let comparator = SUStandardVersionComparator.default
        XCTAssertEqual(comparator.compareVersion("2", toVersion: "10"), .orderedAscending)
        XCTAssertEqual(comparator.compareVersion("10", toVersion: "2"), .orderedDescending)
        XCTAssertEqual(comparator.compareVersion("2", toVersion: "2"), .orderedSame)
    }

    @MainActor
    func testLiveSignedFeedWithoutUpdateWindow() async throws {
        let finished = expectation(description: "Sparkle evaluated the signed Mac update feed")
        let observer = FeedProbe(finished)
        let controller = SPUStandardUpdaterController(startingUpdater: false,
                                                     updaterDelegate: observer, userDriverDelegate: nil)
        try controller.updater.start()
        controller.updater.checkForUpdateInformation()
        await fulfillment(of: [finished], timeout: 55)
        withExtendedLifetime(controller) {
            XCTAssertTrue(observer.loaded, "Sparkle did not accept an appcast")
            XCTAssertTrue(observer.processed, observer.failure ?? "Missing version decision")
        }
    }
}

@MainActor
private final class FeedProbe: NSObject, SPUUpdaterDelegate {
    let finished: XCTestExpectation
    var loaded = false
    var processed = false
    var failure: String?

    init(_ finished: XCTestExpectation) {
        self.finished = finished
    }

    func updater(_ updater: SPUUpdater, didFinishLoading appcast: SUAppcast) {
        loaded = true
    }

    func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        processed = true
        print("Sparkle found Mac build \(item.versionString)")
    }

    func updaterDidNotFindUpdate(_ updater: SPUUpdater, error: Error) {
        processed = true
        print("Sparkle checked the signed feed and found no newer compatible build")
    }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: Error?) {
        failure = error?.localizedDescription
        finished.fulfill()
    }
}
#endif
