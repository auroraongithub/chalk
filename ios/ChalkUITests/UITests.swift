import XCTest

/// Real taps and typing in the simulator.
final class EditorUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testTypingFormattingAndBlockMenu() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-screen", "lecture-notes"]
        app.launch()

        let row = app.textViews.matching(NSPredicate(format: "value BEGINSWITH 'Normalization organizes'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 15))
        // tap past the end of the last line, so the cursor goes to the end
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.9)).tap()
        // the format bar shows while editing
        XCTAssertTrue(app.buttons["Bold"].waitForExistence(timeout: 5))
        app.typeText(" Typed here.")
        XCTAssertTrue((row.value as? String ?? "").hasSuffix("Typed here."), "typing went elsewhere: \(row.value ?? "")")

        // Return makes a new empty row with the cursor in it
        app.typeText("\n")
        let focusedEmpty = NSPredicate(format: "hasKeyboardFocus == true AND (value == '' OR value == nil)")
        let empty = app.textViews.matching(focusedEmpty).firstMatch
        if !empty.waitForExistence(timeout: 5) { dump(app, "return"); XCTFail("new row didn't get the cursor") }
        dump(app, "after return")

        // "/" opens the block menu; picking Heading 2 turns the row and keeps the cursor there
        app.typeText("/head")
        let h2 = app.buttons["Heading 2"]
        XCTAssertTrue(h2.waitForExistence(timeout: 5))
        h2.tap()
        dump(app, "after pick")
        app.typeText("New heading")
        dump(app, "after heading")
        let values = { app.textViews.allElementsBoundByIndex.map { $0.value as? String ?? "" } }
        XCTAssertTrue(values().contains("New heading"), "typed heading not in its own row")
        XCTAssertFalse(values().contains { $0.contains("/head") }, "slash query left behind")

        // undo takes the typing back
        app.buttons["Undo"].tap()
        XCTAssertFalse(values().contains("New heading"))

        // a folded topic opens
        let topic = app.buttons["Show"].firstMatch
        if topic.exists {
            let before = app.buttons.matching(identifier: "Hide").count
            topic.tap()
            // the opened topic's arrow now reads Hide (its lines may sit below the screen)
            let opened = expectation(for: NSPredicate(format: "count > %d", before),
                                     evaluatedWith: app.buttons.matching(identifier: "Hide"))
            wait(for: [opened], timeout: 3)
        }
    }
}

/// Holding an image opens its menu, and Delete takes it out of the notes.
final class ImageUITests: XCTestCase {
    func testHoldImageToDelete() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-screen", "notes-image"]
        app.launch()
        let image = app.images["ER diagram"]
        XCTAssertTrue(image.waitForExistence(timeout: 15))
        image.press(forDuration: 1.2)
        let delete = app.buttons["Delete"]
        XCTAssertTrue(delete.waitForExistence(timeout: 5), "no menu on hold")
        delete.tap()
        XCTAssertTrue(image.waitForNonExistence(timeout: 5), "image still there")
    }
}

/// Set Up Notes in Settings opens its screen and it stays open.
final class SettingsUITests: XCTestCase {
    func testSetUpNotesStaysOpen() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-screen", "settings"]
        app.launch()
        let setUp = app.buttons["Set Up Notes"]
        guard setUp.waitForExistence(timeout: 15) else { throw XCTSkip("notes already linked in this demo") }
        setUp.tap()
        let scan = app.buttons["Scan Code"]
        XCTAssertTrue(scan.waitForExistence(timeout: 5))
        sleep(3)
        XCTAssertTrue(scan.exists, "the setup screen closed by itself")
    }

    func testAppearanceSwitch() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-screen", "settings"]
        app.launch()
        // Theme is a pop-up menu: tap its row, pick Dark, then set it back
        let theme = app.staticTexts["Theme"]
        XCTAssertTrue(theme.waitForExistence(timeout: 15))
        // the label itself isn't hittable inside the menu row: tap where it is
        theme.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let dark = app.buttons["Dark"]
        XCTAssertTrue(dark.waitForExistence(timeout: 5))
        dark.tap()
        XCTAssertTrue(theme.waitForExistence(timeout: 5))
        theme.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        app.buttons["Automatic"].tap()
    }
}

/// The subject page has its own button for a new recording, with that subject picked.
final class SubjectUITests: XCTestCase {
    func testNewRecordingFromSubject() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-screen", "subject"]
        app.launch()
        let plus = app.buttons["New recording"]
        XCTAssertTrue(plus.waitForExistence(timeout: 15))
        plus.tap()
        XCTAssertTrue(app.navigationBars["New Recording"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.images["checkmark"].exists || app.buttons.containing(NSPredicate(format: "label CONTAINS 'IT 212'")).firstMatch.exists)
    }
}

/// The app itself syncing with a notes server (started by CI with a fake notes writer).
final class NotesSyncUITests: XCTestCase {
    func testNotesArriveFromTheServer() throws {
        guard let token = ProcessInfo.processInfo.environment["CHALK_TOKEN"], !token.isEmpty else {
            throw XCTSkip("no server")
        }
        let app = XCUIApplication()
        app.launchArguments = ["-e2e", "-screen", "lecture", "-server", "http://127.0.0.1:8795", "-token", token]
        app.launch()
        let notesTab = app.buttons["Notes"]
        XCTAssertTrue(notesTab.waitForExistence(timeout: 20))
        notesTab.tap()
        // pieces are sent, the class is ended, the server writes notes, the app polls and shows them
        let found = NSPredicate(format: "value CONTAINS 'Sync check'")
        let notes = app.textViews.containing(found).firstMatch
        let ok = notes.waitForExistence(timeout: 90) ||
            app.textViews.allElementsBoundByIndex.contains { ($0.value as? String ?? "").contains("Sync check") }
        if !ok { dump(app, "sync") }
        XCTAssertTrue(ok, "notes from the server never showed up")
    }
}

func dump(_ app: XCUIApplication, _ tag: String) {
    for v in app.textViews.allElementsBoundByIndex {
        let f = (v.value(forKey: "hasKeyboardFocus") as? Bool) == true ? " [focus]" : ""
        print("DEBUG \(tag) textView\(f): \(String(describing: v.value).prefix(60))")
    }
    for t in app.staticTexts.allElementsBoundByIndex.prefix(40) {
        print("DEBUG \(tag) text: \(t.label.prefix(120))")
    }
}
