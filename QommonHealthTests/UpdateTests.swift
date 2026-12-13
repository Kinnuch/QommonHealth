#if os(macOS)
import Foundation
import Sparkle
import XCTest
@testable import QommonHealth

final class UpdateTests: XCTestCase {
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
