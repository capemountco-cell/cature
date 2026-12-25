import XCTest

final class CatureUITests: XCTestCase {
    private func launch(advanced: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-uiTesting", "-advancedDial", advanced ? "YES" : "NO"]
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
        XCTAssertFalse(app.buttons["looksButton"].exists, "Everything else must stay hidden until the photographer opens the dial")
        XCTAssertFalse(app.buttons["settingsButton"].exists)
    }

    /// The right-hand button opens the dial; one of its four groups opens the second ring.
    private func openDial(_ app: XCUIApplication, group: String) {
        let menu = app.buttons["menuButton"]
        XCTAssertTrue(menu.waitForExistence(timeout: 30))
        menu.tap()
        let chip = app.buttons["dial.\(group)"]
        // Generous waits: on a slow CI simulator the dial's animation alone can take several seconds.
        XCTAssertTrue(chip.waitForExistence(timeout: 30))
        chip.tap()
    }

    func testStandardDialHasFourLargeTargetsAndMoreLeadsOn() {
        let app = launch()
        let menu = app.buttons["menuButton"]
        XCTAssertTrue(menu.waitForExistence(timeout: 30))
        menu.tap()
        for target in ["flash", "camera", "look", "more"] {
            let slice = app.buttons["dial.\(target)"]
            XCTAssertTrue(slice.waitForExistence(timeout: 10), "\(target) is missing from the standard dial")
            XCTAssertGreaterThanOrEqual(slice.frame.height, 60)
            XCTAssertGreaterThanOrEqual(slice.frame.width, 60)
        }
        XCTAssertFalse(app.buttons["dial.light"].exists, "Manual controls belong to the advanced dial")
        app.buttons["dial.more"].tap()
        XCTAssertTrue(app.buttons["settingsButton"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["dialAdvanced"].exists)
    }

    func testTouchingOutsideTheOpenDialOnlyClosesIt() {
        let app = launch()
        let menu = app.buttons["menuButton"], library = app.buttons["galleryButton"]
        XCTAssertTrue(menu.waitForExistence(timeout: 30))
        menu.tap()
        XCTAssertTrue(app.buttons["dial.flash"].waitForExistence(timeout: 10))
        // Where the library button sits: with the dial open it must not open the library.
        library.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let closed = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: app.buttons["dial.flash"])
        wait(for: [closed], timeout: 5)
        XCTAssertFalse(app.buttons["libraryImport"].exists, "The library must not open while the dial is open")
        // Once closed, the same button works again.
        library.tap()
        XCTAssertTrue(app.buttons["libraryImport"].waitForExistence(timeout: 10))
    }

    func testAdvancedDialOpensWithFourGroups() {
        let app = launch(advanced: true)
        let menu = app.buttons["menuButton"]
        XCTAssertTrue(menu.waitForExistence(timeout: 30))
        menu.tap()
        for group in ["light", "look", "tools", "go"] {
            let chip = app.buttons["dial.\(group)"]
            XCTAssertTrue(chip.waitForExistence(timeout: 10), "\(group) is missing from the dial")
            XCTAssertGreaterThanOrEqual(chip.frame.height, 44)
            XCTAssertGreaterThanOrEqual(chip.frame.width, 44)
        }
    }

    func testAdvancedDialCornerLeadsBackToStandard() {
        let app = launch(advanced: true)
        let menu = app.buttons["menuButton"]
        XCTAssertTrue(menu.waitForExistence(timeout: 30))
        menu.tap()
        let corner = app.buttons["dial.more"]
        XCTAssertTrue(corner.waitForExistence(timeout: 10), "The advanced dial needs the same corner as the standard one")
        XCTAssertGreaterThanOrEqual(corner.frame.width, 60)
        corner.tap()
        let standard = app.buttons["dialStandard"]
        XCTAssertTrue(standard.waitForExistence(timeout: 10))
        standard.tap()
        XCTAssertTrue(standard.isSelected)
    }

    func testGoHoldsAlbumsRollsAndSettings() {
        let app = launch(advanced: true)
        openDial(app, group: "go")
        XCTAssertTrue(app.buttons["settingsButton"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["albumsButton"].exists)
        XCTAssertTrue(app.buttons["rollsButton"].exists)
        // The groups stay on the dial, so moving to another is one tap.
        app.buttons["dial.tools"].tap()
        XCTAssertTrue(app.buttons["captureModeButton"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["settingsButton"].exists)
    }

    func testLibraryOpensAndCloses() {
        let app = launch()
        let library = app.buttons["galleryButton"]
        XCTAssertTrue(library.waitForExistence(timeout: 30))
        library.tap()
        XCTAssertTrue(app.buttons["libraryImport"].waitForExistence(timeout: 10), "The library should open with its Import button")
        // One swipe down closes it all the way: no half-open stop, straight back to the camera.
        app.swipeDown(velocity: .fast)
        let gone = NSPredicate(format: "exists == false")
        expectation(for: gone, evaluatedWith: app.buttons["libraryImport"])
        waitForExpectations(timeout: 10)
        XCTAssertTrue(library.waitForExistence(timeout: 5) && library.isHittable, "The camera should be back after one swipe")
    }

    func testLibraryHandleCloses() {
        let app = launch()
        let library = app.buttons["galleryButton"]
        XCTAssertTrue(library.waitForExistence(timeout: 30))
        library.tap()
        let close = app.buttons["libraryClose"]
        XCTAssertTrue(close.waitForExistence(timeout: 10))
        XCTAssertGreaterThanOrEqual(close.frame.height, 44, "The handle is a 44 pt target")
        close.tap()
        expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: app.buttons["libraryImport"])
        waitForExpectations(timeout: 10)
    }

    func testLooksListsFilms() {
        let app = launch(advanced: true)
        openDial(app, group: "look")
        let looks = app.buttons["looksButton"]
        XCTAssertTrue(looks.waitForExistence(timeout: 30))
        looks.tap()
        XCTAssertTrue(app.staticTexts["Silver Original"].waitForExistence(timeout: 30) || app.buttons["Films"].waitForExistence(timeout: 10))
    }

    func testPosesOpenFromMoreAndPutAFigureInTheViewfinder() {
        let app = launch()
        let menu = app.buttons["menuButton"]
        XCTAssertTrue(menu.waitForExistence(timeout: 30))
        menu.tap()
        let more = app.buttons["dial.more"]
        XCTAssertTrue(more.waitForExistence(timeout: 30))
        more.tap()
        let poses = app.buttons["posesButton"]
        XCTAssertTrue(poses.waitForExistence(timeout: 30))
        poses.tap()
        XCTAssertTrue(app.buttons["poseFilter.seated"].waitForExistence(timeout: 30))
        // PhotosPicker doesn't pass an identifier through, so find it by what it says.
        XCTAssertTrue(app.buttons["From a photo"].exists || app.staticTexts["From a photo"].exists)
        // Filter to seated poses, then pick the first one.
        app.buttons["poseFilter.seated"].tap()
        let pose = app.buttons["pose.chair-knees-together"]
        XCTAssertTrue(pose.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["pose.easy-lean"].exists, "Standing poses are filtered out")
        pose.tap()
        // Back on the camera, with the steps, the voice switch and Shoot when matched.
        let step = app.buttons["poseStep"]
        XCTAssertTrue(step.waitForExistence(timeout: 30))
        XCTAssertTrue((step.label as String).hasPrefix("Step 1 of 3"))
        step.tap()
        XCTAssertTrue((step.label as String).hasPrefix("Step 2 of 3"))
        for id in ["poseClose", "poseVoice", "poseAutoShoot", "poseName"] {
            let b = app.buttons[id]
            XCTAssertTrue(b.exists, id)
            XCTAssertGreaterThanOrEqual(b.frame.height, 44, id)
        }
        XCTAssertTrue(app.buttons["shutterButton"].isHittable, "Capture still works while posing")
        app.buttons["poseClose"].tap()
        XCTAssertFalse(app.buttons["poseStep"].waitForExistence(timeout: 2))
    }
}
