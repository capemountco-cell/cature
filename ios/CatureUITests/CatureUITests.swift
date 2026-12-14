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
        // The pill is slim, but the whole band across the bottom of the screen takes the photograph.
        XCTAssertGreaterThan(capture.frame.width, app.windows.firstMatch.frame.width * 0.9)
        XCTAssertGreaterThanOrEqual(capture.frame.height, 150)
        XCTAssertGreaterThan(capture.frame.midY, app.windows.firstMatch.frame.height * 0.7)
    }

    func testCameraOpensWithNothingButCapture() {
        let app = launch()
        XCTAssertTrue(app.buttons["shutterButton"].waitForExistence(timeout: 30))
        XCTAssertFalse(app.buttons["galleryButton"].exists, "Options must stay hidden until the photographer asks for them")
        XCTAssertFalse(app.buttons["looksButton"].exists)
    }

    /// Swiping up from the capture band reveals the options panel.
    private func openOptions(_ app: XCUIApplication) {
        let capture = app.buttons["shutterButton"]
        XCTAssertTrue(capture.waitForExistence(timeout: 30))
        // A deliberate upward drag from the middle of the band (the corner opens the dial instead).
        let start = capture.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
        let end = capture.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: -0.4))
        start.press(forDuration: 0.05, thenDragTo: end)
    }

    func testLibraryOpensAndCloses() {
        let app = launch()
        openOptions(app)
        let library = app.buttons["galleryButton"]
        XCTAssertTrue(library.waitForExistence(timeout: 10))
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
