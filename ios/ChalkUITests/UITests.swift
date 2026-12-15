import XCTest

/// Real taps and typing in the simulator.
final class EditorUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testTypingFormattingAndBlockMenu() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-screen", "lecture-notes"]
        app.launch()

        let summary = app.textViews.firstMatch
        XCTAssertTrue(summary.waitForExistence(timeout: 15))
        summary.tap()
        // the format bar shows while editing
        XCTAssertTrue(app.buttons["Bold"].waitForExistence(timeout: 5))
        app.typeText(" Typed here.")
        XCTAssertTrue((summary.value as? String ?? "").contains("Typed here."))

        // Return makes a new row; "/" opens the block menu
        app.typeText("\n/head")
        let h2 = app.buttons["Heading 2"]
        XCTAssertTrue(h2.waitForExistence(timeout: 5))
        h2.tap()
        app.typeText("New heading")
        dump(app, "after heading")
        XCTAssertTrue(app.textViews["New heading"].exists || app.textViews.containing(NSPredicate(format: "value == 'New heading'")).count > 0
                      || app.textViews.allElementsBoundByIndex.contains { ($0.value as? String) == "New heading" })

        // undo takes the typing back
        app.buttons["Undo"].tap()
        XCTAssertFalse(app.textViews.allElementsBoundByIndex.contains { ($0.value as? String) == "New heading" })

        // a folded topic opens
        let topic = app.buttons["Show"].firstMatch
        if topic.exists {
            let before = app.textViews.count
            topic.tap()
            XCTAssertGreaterThan(app.textViews.count, before)
        }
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
        print("DEBUG \(tag) textView: \(String(describing: v.value).prefix(120))")
    }
    for t in app.staticTexts.allElementsBoundByIndex.prefix(40) {
        print("DEBUG \(tag) text: \(t.label.prefix(120))")
    }
}
