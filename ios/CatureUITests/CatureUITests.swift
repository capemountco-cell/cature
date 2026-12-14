import XCTest

final class CatureUITests: XCTestCase {
    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-uiTesting"]
        app.launch()
        return app
    }

    func testCameraScreenShowsTheLargeCaptureControl() {
        let app = launch()
        let capture = app.buttons["shutterButton"]
        XCTAssertTrue(capture.waitForExistence(timeout: 30))
        // The capture control is a wide slab in the thumb zone, not a small round shutter.
        XCTAssertGreaterThan(capture.frame.width, app.windows.firstMatch.frame.width * 0.8)
        XCTAssertGreaterThanOrEqual(capture.frame.height, 90)
        XCTAssertGreaterThan(capture.frame.midY, app.windows.firstMatch.frame.height * 0.6)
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
        let looks = app.buttons["looksButton"]
        XCTAssertTrue(looks.waitForExistence(timeout: 30))
        looks.tap()
        XCTAssertTrue(app.staticTexts["Silver Original"].waitForExistence(timeout: 10) || app.buttons["Films"].waitForExistence(timeout: 10))
    }
}
