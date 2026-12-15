import AppKit
import XCTest

final class MacFlowTests: XCTestCase {
    func testCreateSelectEditAndReopenRecords() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["QOMMONHEALTH_TEST_ARCHIVE"] = UUID().uuidString
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let name = app.textFields["profileName"]
        XCTAssertTrue(name.waitForExistence(timeout: 15))
        name.click()
        name.typeText("Lin")
        let confirm = app.buttons["confirmBirthday"]
        if confirm.exists { confirm.click() }
        app.buttons["saveProfile"].click()
        let breast = app.buttons["department-breastSurgery"]
        XCTAssertTrue(breast.waitForExistence(timeout: 8))
        breast.click()
        for title in ["First visit", "Follow up"] {
            let add = app.buttons["newRecord"]
            XCTAssertTrue(add.waitForExistence(timeout: 8))
            add.click()
            let field = app.textFields["recordTitle"]
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            field.click()
            field.typeText(title)
            XCTAssertTrue(app.buttons["importImages"].exists)
            if title == "First visit" {
                addText("复查报告", text: "姓名：林安\n科室：乳腺科\n检查日期：2025-08-18\n检查内容：复查记录\n已核对原始文档。", in: app)
                addText("初诊报告", text: "姓名：林安\n科室：乳腺科\n检查日期：2024-11-02\n检查内容：超声检查\n记录范围：左侧、右侧。", in: app)
            }
            app.buttons["saveRecord"].click()
            XCTAssertTrue(app.buttons[title].waitForExistence(timeout: 5))
        }
        app.buttons["First visit"].click()
        let edit = app.buttons["editRecord"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        edit.click()
        let field = app.textFields["recordTitle"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "First visit")
        field.click()
        field.typeKey("a", modifierFlags: .command)
        field.typeText("Reviewed")
        app.buttons["saveRecord"].click()
        XCTAssertTrue(app.buttons["Reviewed"].waitForExistence(timeout: 6))
        app.buttons["Follow up"].click()
        app.buttons["Reviewed"].click()
        XCTAssertTrue(app.buttons["exportReport"].exists)
        capture("顺序视图", app)
        let editReport = app.buttons["editReport"]
        XCTAssertTrue(editReport.waitForExistence(timeout: 6))
        editReport.click()
        let editor = app.textViews.matching(identifier: "reportField-name").firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        editor.click()
        editor.typeKey("a", modifierFlags: .command)
        editor.typeText("Lin")
        editor.typeKey("a", modifierFlags: .command)
        app.buttons["reportBold"].click()
        app.buttons["reportHighlight"].click()
        let popover = app.popovers.firstMatch
        XCTAssertTrue(popover.waitForExistence(timeout: 5))
        let confirmColor = popover.buttons["colorPickerConfirm"]
        XCTAssertTrue(confirmColor.waitForExistence(timeout: 5))
        let wheelAttachment = XCTAttachment(screenshot: popover.screenshot())
        wheelAttachment.name = "高亮色盘"
        wheelAttachment.lifetime = .keepAlways
        add(wheelAttachment)
        popover.buttons["colorPreset-1"].click()
        confirmColor.click()
        let brushStatus = app.buttons["reportBrushStatus"]
        XCTAssertTrue(brushStatus.waitForExistence(timeout: 5))
        brushStatus.click()
        let closedBrush = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: brushStatus)
        wait(for: [closedBrush], timeout: 5)
        app.buttons["reportHighlight"].click()
        XCTAssertTrue(popover.waitForExistence(timeout: 5))
        popover.buttons["colorPreset-0"].click()
        confirmColor.click()
        XCTAssertTrue(brushStatus.waitForExistence(timeout: 5))
        let findings = app.textViews.matching(identifier: "reportField-findings").firstMatch
        XCTAssertTrue(findings.waitForExistence(timeout: 5))
        let startDrag = findings.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: 0.14))
        let endDrag = findings.coordinate(withNormalizedOffset: CGVector(dx: 0.42, dy: 0.14))
        startDrag.click(forDuration: 0.15, thenDragTo: endDrag)
        capture("富文本编辑", app)
        app.buttons["reportClearHighlight"].click()
        XCTAssertTrue(brushStatus.waitForExistence(timeout: 5))
        let clearStart = findings.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: 0.14))
        let clearEnd = findings.coordinate(withNormalizedOffset: CGVector(dx: 0.18, dy: 0.14))
        clearStart.click(forDuration: 0.15, thenDragTo: clearEnd)
        app.buttons["reportClearHighlight"].click()
        let exitedClear = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: brushStatus)
        wait(for: [exitedClear], timeout: 5)
        app.buttons["reportColor"].click()
        XCTAssertTrue(popover.waitForExistence(timeout: 5))
        popover.buttons["colorPreset-0"].click()
        confirmColor.click()
        XCTAssertTrue(brushStatus.waitForExistence(timeout: 5))
        let inkStart = findings.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: 0.34))
        let inkEnd = findings.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.34))
        inkStart.click(forDuration: 0.15, thenDragTo: inkEnd)
        brushStatus.click()
        app.buttons["saveReportEdits"].click()
        let table = app.radioButtons["表格"]
        XCTAssertTrue(table.waitForExistence(timeout: 5))
        table.click()
        let comparison = app.descendants(matching: .any).matching(identifier: "compareRecords").firstMatch
        XCTAssertTrue(comparison.waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts.matching(identifier: "reportValue-name").count, 2)
        let headers = app.staticTexts.matching(identifier: "columnTitle")
        XCTAssertEqual(headers.element(boundBy: 0).value as? String, "初诊报告")
        editReport.click()
        let heading = app.textFields.matching(identifier: "reportColumnTitle").firstMatch
        XCTAssertTrue(heading.waitForExistence(timeout: 5))
        heading.click()
        heading.typeKey("a", modifierFlags: .command)
        paste("首次检查", into: heading)
        app.buttons["saveReportEdits"].click()
        XCTAssertTrue(headers.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(headers.firstMatch.value as? String, "首次检查")
        capture("表格对比", app)
        let first = headers.element(boundBy: 0)
        let last = headers.element(boundBy: 1)
        first.click(forDuration: 0.6, thenDragTo: last)
        let moved = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "复查报告"), object: headers.firstMatch)
        wait(for: [moved], timeout: 6)
        edit.click()
        let blocks = app.staticTexts.matching(identifier: "blockHeading")
        XCTAssertTrue(blocks.firstMatch.waitForExistence(timeout: 6))
        XCTAssertEqual(blocks.firstMatch.value as? String, "复查报告.txt")
        app.buttons.matching(identifier: "moveBlockDown").firstMatch.click()
        XCTAssertEqual(blocks.firstMatch.value as? String, "首次检查")
        capture("导入块顺序", app)
        app.buttons["saveRecord"].click()
        XCTAssertTrue(headers.firstMatch.waitForExistence(timeout: 6))
        XCTAssertEqual(headers.firstMatch.value as? String, "首次检查")
        editReport.click()
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        XCTAssertEqual(editor.value as? String, "Lin")
        editor.click()
        editor.typeKey("a", modifierFlags: .command)
        editor.typeText("Discard")
        app.buttons["cancelReportEdits"].click()
        comparison.click()
        let other = app.menuItems.matching(NSPredicate(format: "label BEGINSWITH %@ OR title BEGINSWITH %@", "Follow up", "Follow up")).firstMatch
        XCTAssertTrue(other.waitForExistence(timeout: 5))
        other.click()
        let names = app.staticTexts.matching(identifier: "reportValue-name")
        let thirdColumn = XCTNSPredicateExpectation(predicate: NSPredicate(format: "count == 3"), object: names)
        wait(for: [thirdColumn], timeout: 5)
        capture("跨档案对比", app)
        app.radioButtons["顺序"].click()
        app.buttons["reportTemplate"].click()
        XCTAssertTrue(app.buttons["恢复默认模板"].waitForExistence(timeout: 5))
        capture("Mac 报告模板", app)
        app.buttons["保存"].click()
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["Reviewed"].waitForExistence(timeout: 12))
        app.buttons["Reviewed"].click()
        XCTAssertTrue(app.buttons["editRecord"].exists)
        app.buttons["editReport"].click()
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        XCTAssertEqual(editor.value as? String, "Lin")
        app.buttons["cancelReportEdits"].click()
    }

    private func addText(_ title: String, text: String, in app: XCUIApplication) {
        app.buttons["importText"].click()
        let name = app.textFields["textImportTitle"]
        XCTAssertTrue(name.waitForExistence(timeout: 6))
        let add = app.buttons["confirmTextImport"]
        XCTAssertFalse(add.isEnabled)
        name.click()
        paste(title, into: name)
        let body = app.textViews["textImportBody"]
        XCTAssertTrue(body.waitForExistence(timeout: 5))
        body.click()
        paste(text, into: body)
        XCTAssertTrue(add.isEnabled)
        add.click()
        let closed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: add)
        wait(for: [closed], timeout: 5)
    }

    private func paste(_ text: String, into field: XCUIElement) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        field.typeKey("v", modifierFlags: .command)
    }

    private func capture(_ name: String, _ app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

#if UPGRADE_PROBE
// Only run on ephemeral macOS CI hosts with a copy of a prior release.
final class InstalledUpgradeTests: XCTestCase {
    func testInstallFromSignedFeed() throws {
        continueAfterFailure = false
        let url = URL(fileURLWithPath: "/Users/Shared/QommonHealthUpgradeFixture/Installed.app")
        func version() -> Int {
            let plist = NSDictionary(contentsOf: url.appendingPathComponent("Contents/Info.plist"))
            return Int(plist?["CFBundleVersion"] as? String ?? "") ?? 0
        }
        let previous = version()
        XCTAssertGreaterThan(previous, 0)
        let app = XCUIApplication()
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
        let installed = try XCTUnwrap(NSRunningApplication.runningApplications(
            withBundleIdentifier: "io.github.kinnuch.QommonHealth").first)
        let originalPID = installed.processIdentifier
        XCTAssertEqual(installed.bundleURL?.resolvingSymlinksInPath().path, url.resolvingSymlinksInPath().path)
        print("Installed source", previous, "at", installed.bundleURL?.path ?? "unknown")
        let accept = app.buttons.matching(NSPredicate(format:
            "label IN %@ OR title IN %@", ["Install Update", "安装更新", "安裝更新"], ["Install Update", "安装更新", "安裝更新"])).firstMatch
        if !accept.waitForExistence(timeout: 12) {
            app.menuBars.menuBarItems["QommonHealth"].click()
            app.menuItems["检查更新…"].click()
        }
        if !accept.waitForExistence(timeout: 30) {
            XCTFail("Missing install prompt: " + app.debugDescription)
            return
        }
        accept.click()
        let restart = app.buttons["SUStatusInstallAndRelaunch"]
        if !restart.waitForExistence(timeout: 65) {
            XCTFail("Missing restart prompt: " + app.debugDescription)
            return
        }
        restart.click()
        let done = XCTNSPredicateExpectation(predicate: NSPredicate { _,_ in
            let instances = NSRunningApplication.runningApplications(withBundleIdentifier: "io.github.kinnuch.QommonHealth")
            return version() > previous && instances.contains { $0.processIdentifier != originalPID && $0.isFinishedLaunching }
        }, object: nil)
        wait(for: [done], timeout: 60)
        XCTAssertGreaterThan(version(), previous)
        print("Upgrade verified", previous, "to", version())
    }
}
#endif
