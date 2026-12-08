import XCTest

final class ArchiveFlowTests: XCTestCase {
    func testCreateProfileSaveRecordsFilterAndReopen() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["QOMMONHEALTH_TEST_ARCHIVE"] = UUID().uuidString
        app.launchArguments = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()

        let name = app.textFields["姓名"]
        XCTAssertTrue(name.waitForExistence(timeout: 12))
        keepScreenshot("01-首次建档", of: app)
        XCTAssertFalse(app.buttons["建立档案"].isEnabled)
        name.tap()
        name.typeText("Lin")
        app.buttons["profileBirthday"].tap()
        app.buttons["确定"].tap()
        app.buttons["建立档案"].tap()

        addRecord("Annual visit", department: "全科医学科", in: app)
        addRecord("Heart check", department: "心血管内科", in: app)
        keepScreenshot("02-最近档案", of: app)
        app.buttons["按科室筛选"].tap()
        app.buttons["心血管内科"].tap()
        let heart = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Heart check")).firstMatch
        let annual = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Annual visit")).firstMatch
        XCTAssertTrue(heart.waitForExistence(timeout: 5))
        XCTAssertFalse(annual.exists)
        heart.tap()
        XCTAssertTrue(app.buttons["导出文字记录"].waitForExistence(timeout: 5))
        app.buttons["关闭"].tap()

        app.terminate()
        app.launch()
        XCTAssertTrue(annual.waitForExistence(timeout: 8))
        XCTAssertTrue(heart.exists)
    }

    private func addRecord(_ title: String, department: String, in app: XCUIApplication) {
        let add = app.buttons["新建档案"]
        XCTAssertTrue(add.waitForExistence(timeout: 6))
        add.tap()
        let save = app.buttons["保存"]
        XCTAssertFalse(save.isEnabled)
        let titleField = app.descendants(matching: .any).matching(identifier: "recordTitleInput").firstMatch
        titleField.tap()
        titleField.typeText(title)
        XCTAssertFalse(save.isEnabled)
        app.buttons["recordDepartment"].tap()
        app.buttons[department].tap()
        save.tap()
        XCTAssertTrue(add.waitForExistence(timeout: 6))
    }

    private func keepScreenshot(_ name: String, of app: XCUIApplication) {
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = name
        image.lifetime = .keepAlways
        add(image)
    }
}
