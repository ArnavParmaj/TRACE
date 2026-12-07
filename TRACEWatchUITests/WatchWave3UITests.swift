import XCTest

/// Wave 3 on the watch, against the debug sample (`-sampleSnapshot`): no phone, so nothing is ever saved
/// and every entry stays in the outbox, which is what these read back.
final class WatchWave3UITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func launch(_ extra: String...) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-sampleSnapshot"] + extra
        app.launch()
        return app
    }

    private func any(_ app: XCUIApplication, _ label: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    private func labelled(_ app: XCUIApplication, beginning prefix: String) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", prefix))
    }

    private func scrollTo(_ e: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<6 where !e.isHittable { app.swipeUp() }
    }

    /// Home's footer: one entry waiting or failed (no phone in the simulator), never two.
    private func expectOneEntry(_ app: XCUIApplication) {
        let one = labelled(app, beginning: "1 WAITING").firstMatch.waitForExistence(timeout: 6)
            || labelled(app, beginning: "1 FAILED").firstMatch.exists
        XCTAssertTrue(one, "home should show exactly one entry on its way")
        XCTAssertFalse(labelled(app, beginning: "2 ").firstMatch.exists)
    }

    // MARK: money

    func testAShortHoldDoesNotDeleteAndAFullHoldDeletesOnce() {
        let app = launch("-openExpense", "0")
        let del = any(app, "Delete expense")
        XCTAssertTrue(del.waitForExistence(timeout: 5))
        scrollTo(del, in: app)
        del.press(forDuration: 0.5)
        XCTAssertFalse(any(app, "DELETED").waitForExistence(timeout: 1.5))
        XCTAssertTrue(del.exists)
        del.press(forDuration: 2.2)
        XCTAssertTrue(any(app, "DELETED").waitForExistence(timeout: 3))
        expectOneEntry(app)   // the result goes home on its own
        any(app, "MONEY").tap()
        XCTAssertTrue(any(app, "THIS WEEK").waitForExistence(timeout: 3))
        XCTAssertFalse(labelled(app, beginning: "₹180").firstMatch.exists, "a deleted expense leaves the list at once")
    }

    func testADoubleTapOnACategorySendsOneEdit() {
        let app = launch("-openEditCategory", "0")
        let parts = labelled(app, beginning: "PARTS").firstMatch
        XCTAssertTrue(parts.waitForExistence(timeout: 5))
        parts.doubleTap()
        XCTAssertTrue(any(app, "EDITED").waitForExistence(timeout: 3))
        expectOneEntry(app)
    }

    func testTheCurrentCategorySendsNothing() {
        let app = launch("-openEditCategory", "0")
        let food = labelled(app, beginning: "FOOD").firstMatch
        XCTAssertTrue(food.waitForExistence(timeout: 5))
        food.tap()
        XCTAssertFalse(any(app, "EDITED").waitForExistence(timeout: 1.5))
    }

    func testSaveWaitsForAChangedAmountAndSendsOnce() {
        let app = launch("-openEditAmount", "1")   // ₹4,100.50: the dial shows ₹4,100, which must not be saved as is
        let save = labelled(app, beginning: "SAVE").firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        XCTAssertFalse(save.isEnabled)
        XCUIDevice.shared.rotateDigitalCrown(delta: 0.5)
        XCTAssertTrue(save.waitForEnabled(timeout: 3))
        save.doubleTap()
        XCTAssertTrue(any(app, "EDITED").waitForExistence(timeout: 3))
        expectOneEntry(app)
    }

    func testAnExpenseWithAChangeOnItsWayOffersNothing() {
        let app = launch("-sampleEditQueued", "-openExpense", "0")
        XCTAssertTrue(any(app, "EDIT").waitForExistence(timeout: 5))
        XCTAssertFalse(labelled(app, beginning: "EDIT AMOUNT").firstMatch.exists)
        XCTAssertFalse(any(app, "Delete expense").exists)
    }

    func testAFuelFillKeepsItsCategory() {
        let app = launch("-openExpense", "1")
        XCTAssertTrue(labelled(app, beginning: "EDIT AMOUNT").firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(any(app, "FUEL FILL · CATEGORY ON PHONE").exists)
        XCTAssertFalse(labelled(app, beginning: "CATEGORY").firstMatch.exists)
    }

    func testChangedOnPhoneShowsOnce() {
        let app = launch("-sampleChanged", "-openMoney")
        let changed = labelled(app, beginning: "An edit was not saved").firstMatch
        XCTAssertTrue(changed.waitForExistence(timeout: 5))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.1)).tap()   // the back button, top left
        let money = any(app, "MONEY")
        XCTAssertTrue(money.waitForExistence(timeout: 3))
        scrollTo(money, in: app)
        money.tap()
        XCTAssertTrue(any(app, "THIS WEEK").waitForExistence(timeout: 3))
        XCTAssertFalse(labelled(app, beginning: "An edit was not saved").firstMatch.exists)
    }

    func testMoneyEmptyStates() {
        XCTAssertTrue(any(launch("-sampleNoLedger", "-openMoney"), "OPEN TRACE ON PHONE").waitForExistence(timeout: 5))
        XCTAssertTrue(any(launch("-sampleLedgerEmpty", "-openMoney"), "NO EXPENSES YET").waitForExistence(timeout: 5))
    }

    // MARK: rides

    func testACachedRideShowsItsRouteAndAnUncachedOneSaysPhoneNeeded() {
        var app = launch("-openRide", "0")
        XCTAssertTrue(any(app, "Route").waitForExistence(timeout: 5))
        app = launch("-openRide", "3")
        XCTAssertTrue(any(app, "PHONE NEEDED").waitForExistence(timeout: 10))
        let again = labelled(app, beginning: "TRY AGAIN").firstMatch
        scrollTo(again, in: app)
        again.doubleTap()
        XCTAssertTrue(any(app, "PHONE NEEDED").waitForExistence(timeout: 10))
    }

    func testRidesEmptyStatesAndList() {
        XCTAssertTrue(any(launch("-sampleNoRides", "-openRides"), "OPEN TRACE ON PHONE").waitForExistence(timeout: 5))
        XCTAssertTrue(any(launch("-sampleRidesEmpty", "-openRides"), "NO RIDES YET").waitForExistence(timeout: 5))
        let app = launch("-openRides")
        let first = labelled(app, beginning: "LONAVALA CHAI RUN").firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        first.tap()
        XCTAssertTrue(any(app, "42.3 KM").waitForExistence(timeout: 3))
    }
}

private extension XCUIElement {
    func waitForEnabled(timeout: TimeInterval) -> Bool {
        let p = NSPredicate(format: "isEnabled == true")
        return XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: p, object: self)], timeout: timeout) == .completed
    }
}
