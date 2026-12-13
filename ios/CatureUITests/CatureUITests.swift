import XCTest

final class CatureUITests: XCTestCase {
    func testLaunches() {
        let app = XCUIApplication()
        app.launchArguments += ["-uiTesting", "1"]
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 30))
    }
}
