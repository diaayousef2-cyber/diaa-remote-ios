import XCTest

/// What is changed here is really sent, and shown as the car then has it.
final class SettingsTests: DemoCase {
  /// The switch itself, at the end of its row: its words do not move it.
  private func flip(_ row: XCUIElement) {
    let own = row.switches.firstMatch
    if own.exists { own.tap() } else { row.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap() }
  }

  private func reach(_ element: XCUIElement) {
    _ = element.waitForExistence(timeout: 10)
    for _ in 0..<8 where !element.exists || !element.isHittable || element.frame.maxY > app.frame.height - 110 { app.swipeUp(velocity: .slow) }
    XCTAssertTrue(element.exists)
  }

  private func has(_ element: XCUIElement, _ value: String, _ words: String) {
    let good = expectation(for: NSPredicate(format: "value == %@", value), evaluatedWith: element)
    XCTAssertEqual(XCTWaiter.wait(for: [good], timeout: 6), .completed, words)
  }

  func testFormSaves() {
    open("logs")
    app.buttons["Settings"].firstMatch.tap()
    let row = app.switches["Holds that failed"], save = app.buttons["Save"]
    XCTAssertTrue(row.waitForExistence(timeout: 10))
    XCTAssertEqual(row.value as? String, "0")
    XCTAssertFalse(save.exists, "nothing to save yet")
    flip(row)
    XCTAssertTrue(save.waitForExistence(timeout: 3))
    picture("changed")
    app.buttons["Discard"].tap()
    has(row, "0", "discarded")
    XCTAssertTrue(save.waitForNonExistence(timeout: 3))
    flip(row)
    XCTAssertTrue(save.waitForExistence(timeout: 3))
    save.tap()
    XCTAssertTrue(app.staticTexts["Saved in the car"].waitForExistence(timeout: 5))
    XCTAssertTrue(save.waitForNonExistence(timeout: 3))
    picture("saved")
    app.buttons["Activity"].firstMatch.tap()
    app.buttons["Settings"].firstMatch.tap()
    has(row, "1", "kept")
  }

  func testFeatures() {
    open("features")
    let tile = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Outside speaker'")).firstMatch
    reach(tile)
    tile.tap()
    let quiet = app.switches.matching(NSPredicate(format: "label BEGINSWITH 'Quiet hours'")).firstMatch
    reach(quiet)
    has(quiet, "1", "at first")
    flip(quiet)
    has(quiet, "0", "switched off")
    sleep(1)
    has(quiet, "0", "and still off after the car's answer")
    picture("off")
  }

  func testLinkAsks() {
    open("features")
    let tile = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Phones and computers'")).firstMatch
    reach(tile)
    tile.tap()
    let wifi = app.switches.matching(NSPredicate(format: "label BEGINSWITH 'Wi-Fi receiver'")).firstMatch
    reach(wifi)
    flip(wifi)
    XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 4), "asked before the link can end")
    app.alerts.buttons["Cancel"].tap()
    has(wifi, "1", "unchanged")
  }

  func testAutomations() {
    open("automations")
    let rule = app.switches["Good morning"]
    reach(rule)
    has(rule, "1", "at first")
    flip(rule)
    has(rule, "0", "switched off")
    picture("off")
    let search = app.textFields.firstMatch
    for _ in 0..<6 where !search.isHittable { app.swipeDown() }
    search.tap()
    search.typeText("tyres")
    XCTAssertTrue(app.switches["Check the tyres"].waitForExistence(timeout: 5))
    XCTAssertTrue(app.switches["Quiet mode in the garage"].waitForNonExistence(timeout: 5))
    picture("found")
  }
}
