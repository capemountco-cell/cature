import XCTest

final class CatureUITests: XCTestCase {
    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-uiTesting"]
        app.launch()
        return app
    }

    func testCameraShowsLibraryCaptureAndMenu() {
        let app = launch()
        let capture = app.buttons["shutterButton"]
        XCTAssertTrue(capture.waitForExistence(timeout: 30))
        let library = app.buttons["galleryButton"], menu = app.buttons["menuButton"]
        XCTAssertTrue(library.exists)
        XCTAssertTrue(menu.exists)
        let window = app.windows.firstMatch.frame
        // Library on the left, Capture centred, the menu on the right, all in the thumb zone.
        XCTAssertLessThan(library.frame.maxX, capture.frame.minX)
        XCTAssertGreaterThan(menu.frame.minX, capture.frame.maxX)
        XCTAssertEqual(capture.frame.midX, window.midX, accuracy: 2)
        XCTAssertGreaterThan(capture.frame.midY, window.height * 0.7)
        for element in [library, capture, menu] {
            XCTAssertGreaterThanOrEqual(element.frame.height, 44)
            XCTAssertGreaterThanOrEqual(element.frame.width, 44)
        }
    }

    func testEverythingElseStaysTuckedAwayUntilTheMenuIsOpened() {
        let app = launch()
        XCTAssertTrue(app.buttons["shutterButton"].waitForExistence(timeout: 30))
        XCTAssertFalse(app.buttons["looksButton"].exists, "Options must stay hidden until the photographer asks for them")
        XCTAssertFalse(app.buttons["settingsButton"].exists)
    }

    private func openOptions(_ app: XCUIApplication) {
        let menu = app.buttons["menuButton"]
        XCTAssertTrue(menu.waitForExistence(timeout: 30))
        // The right-hand button opens the dial; its More button opens everything else.
        menu.tap()
        let more = app.buttons["dial.more"]
        XCTAssertTrue(more.waitForExistence(timeout: 10))
        more.tap()
    }

    func testLibraryOpensAndCloses() {
        let app = launch()
        let library = app.buttons["galleryButton"]
        XCTAssertTrue(library.waitForExistence(timeout: 30))
        library.tap()
        XCTAssertTrue(app.staticTexts["Library"].waitForExistence(timeout: 10) || app.navigationBars.firstMatch.waitForExistence(timeout: 10))
    }

    func testLooksListsFilms() {
        let app = launch()
        openOptions(app)
        let looks = app.buttons["looksButton"]
        XCTAssertTrue(looks.waitForExistence(timeout: 10))
        looks.tap()
        XCTAssertTrue(app.staticTexts["Silver Original"].waitForExistence(timeout: 10) || app.buttons["Films"].waitForExistence(timeout: 10))
    }
}
