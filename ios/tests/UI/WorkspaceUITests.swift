import XCTest
final class WorkspaceUITests: XCTestCase {
    @MainActor func testLandscapeAndImportedFileContents() {
        let app = XCUIApplication(); app.launchArguments = ["--ui-testing"]; app.launch()
        XCTAssertTrue(app.buttons["show-files"].waitForExistence(timeout: 30))
        app.buttons["show-files"].tap()
        let file = app.tables["imported-files"].cells.containing(.staticText, identifier: "横屏导入测试.md").firstMatch
        XCTAssertTrue(file.waitForExistence(timeout: 10)); file.tap()
        XCTAssertTrue(app.webViews.staticTexts["导入内容验收"].waitForExistence(timeout: 30))
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(app.frame.width > app.frame.height)
        XCUIDevice.shared.orientation = .landscapeRight
        XCTAssertTrue(app.frame.width > app.frame.height)
    }
}

extension WorkspaceUITests {
    @MainActor func testRibbonCanScrollHorizontallyOnIPad() {
        let app = XCUIApplication(); app.launch();
        let right = app.webViews.buttons["向右滚动工具栏"].firstMatch
        XCTAssertTrue(right.waitForExistence(timeout: 30)); XCTAssertTrue(right.isHittable)
        right.tap()
        let left = app.webViews.buttons["向左滚动工具栏"].firstMatch
        XCTAssertTrue(left.waitForExistence(timeout: 5)); XCTAssertTrue(left.isHittable)
        let row = app.webViews.descendants(matching: .any).matching(identifier: "编辑工具，可左右滑动").firstMatch
        XCTAssertTrue(row.exists)
        row.swipeRight()
        let screenshot = XCTAttachment(screenshot: app.screenshot()); screenshot.name = "iPad 横屏工具栏"; screenshot.lifetime = .keepAlways; add(screenshot)
    }
}
