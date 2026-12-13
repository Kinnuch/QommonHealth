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
        capture("Mac 档案列表及详情", app)
        app.buttons["reportTemplate"].click()
        XCTAssertTrue(app.buttons["恢复默认模板"].waitForExistence(timeout: 5))
        capture("Mac 报告模板", app)
        app.buttons["保存"].click()
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["Reviewed"].waitForExistence(timeout: 12))
        app.buttons["Reviewed"].click()
        XCTAssertTrue(app.buttons["editRecord"].exists)
    }

    private func capture(_ name: String, _ app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
