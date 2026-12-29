import XCTest

/// Fingers that hold, drag and slide.
final class GestureTests: DemoCase {
  private func drag(_ from: XCUICoordinate, _ to: XCUICoordinate) {
    from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .fast, thenHoldForDuration: 0.1)
  }

  /// Whatever a finger does on the car's picture, nothing else moves, folds or closes.
  func testPictureKeepsStill() {
    open("live", show: "full")
    let close = app.buttons["Close"]
    XCTAssertTrue(close.waitForExistence(timeout: 10))
    for way in [UIDeviceOrientation.portrait, .landscapeLeft] {
      XCUIDevice.shared.orientation = way
      sleep(2)
      // Under each other in portrait, beside each other in landscape.
      let y = app.frame.width > app.frame.height ? 0.5 : 0.16
      let middle = app.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: y)), before = close.frame
      for by in [CGVector(dx: 0, dy: 260), CGVector(dx: 0, dy: -200), CGVector(dx: 240, dy: 0), CGVector(dx: -240, dy: 0), CGVector(dx: 150, dy: 220)] {
        drag(middle, middle.withOffset(by))
        XCTAssertTrue(close.exists && close.isHittable, "gone after \(by)")
        XCTAssertEqual(close.frame, before, "moved by \(by)")
      }
      drag(app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: y)), app.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: y)))
      XCTAssertEqual(close.frame, before)
      sleep(9)
      XCTAssertEqual(close.frame, before, "folded by itself")
      picture("live \(way.rawValue)")
    }
    XCUIDevice.shared.orientation = .portrait
  }

  /// In reading order: beside each other on an iPad, under each other on an iPhone.
  private func before(_ a: XCUIElement, _ b: XCUIElement) -> Bool {
    let a = a.frame, b = b.frame
    return a.minY < b.minY - 5 || abs(a.minY - b.minY) <= 5 && a.minX < b.minX
  }

  func testWidgetsMove() {
    open("home", show: "edit")
    let first = app.otherElements["widget Car"], other = app.otherElements["widget Charging"]
    let element = first.waitForExistence(timeout: 10) ? first : app.buttons["widget Car"]
    let below = other.exists ? other : app.buttons["widget Charging"]
    XCTAssertTrue(element.exists && below.exists)
    XCTAssertTrue(before(element, below))
    // Moved at once the page scrolls, held a moment the widget comes along.
    app.swipeUp()
    app.swipeDown()
    sleep(1)
    XCTAssertTrue(before(element, below))
    let y = element.frame.minY
    element.press(forDuration: 0.5, thenDragTo: below, withVelocity: .slow, thenHoldForDuration: 0.6)
    sleep(1)
    picture("moved")
    XCTAssertTrue(before(below, element))
    XCTAssertLessThan(abs(below.frame.minY - y), 60)
    app.buttons["Undo"].tap()
    sleep(1)
    XCTAssertTrue(before(element, below))
    app.buttons["Remove Charging"].tap()
    sleep(1)
    XCTAssertFalse(below.exists)
    // To the end of the page: it goes on scrolling under the finger.
    let bottom = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.86))
    element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.5, thenDragTo: bottom, withVelocity: .default, thenHoldForDuration: 5)
    sleep(1)
    picture("at the end")
    app.buttons["Done"].tap()
    XCTAssertTrue(app.buttons["Edit Home"].firstMatch.waitForExistence(timeout: 5))
  }

  func testTripsSlide() {
    open("trips")
    XCTAssertTrue(app.buttons["Week"].waitForExistence(timeout: 15))
    let chart = app.otherElements["Distance chart"].firstMatch
    if !chart.isHittable { app.swipeUp(velocity: .slow) }
    XCTAssertTrue(chart.waitForExistence(timeout: 5))
    let from = chart.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)), to = chart.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.5))
    from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.2)
    XCTAssertTrue(app.buttons["Open"].waitForExistence(timeout: 3))
    picture("slid")
    app.buttons["Open"].tap()
    sleep(2)
    picture("opened a day")
    app.swipeDown()
    app.buttons["Dates"].tap()
    XCTAssertTrue(app.buttons["Last 30 days"].waitForExistence(timeout: 5))
    app.buttons["Last 30 days"].tap()
    app.buttons["Show these days"].tap()
    sleep(2)
    picture("last 30 days")
    app.buttons["All trips"].firstMatch.tap()
    sleep(1)
    for _ in 0..<6 { app.swipeUp(velocity: .fast) }
    XCTAssertEqual(app.state, .runningForeground)
    picture("list")
  }

  func testReplay() {
    open("trips", show: "trip:far")
    let play = app.buttons["Drive it again"]
    XCTAssertTrue(play.waitForExistence(timeout: 20))
    play.tap()
    sleep(4)
    picture("replay")
    app.buttons["Full screen map"].tap()
    XCTAssertTrue(app.buttons["Follow"].waitForExistence(timeout: 5))
    app.buttons["Follow"].tap()
    sleep(4)
    picture("follow")
    app.buttons["Close"].tap()
    XCTAssertTrue(app.buttons["Full screen map"].waitForExistence(timeout: 5))
  }
}

/// What iOS asks, and when, for a text another app copied.
final class ClipboardTests: DemoCase {
  private let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
  private var allow: XCUIElement { system.buttons["Allow Paste"] }

  private func copied(_ text: String, _ flag: String = "trace") -> Bool {
    app.terminate()
    UIPasteboard.general.string = text
    open("status", "trace", flag)
    sleep(2)
    picture("asked")
    return allow.waitForExistence(timeout: 4)
  }

  /// The one question is only for what looks like a place, and a yes opens it on the car.
  func testAsksOnlyForPlaces() {
    XCTAssertFalse(copied("Milk, bread and two lemons"), "asked for a plain text")
    XCTAssertTrue(copied("https://www.google.com/maps/place/Tower/@25.1972,55.2744,17z"), "did not notice a link")
    allow.tap()
    let said = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Opened in'")).firstMatch
    XCTAssertTrue(said.waitForExistence(timeout: 10))
    picture("opened")
    // Back within the same run: the same content is not sent again.
    XCUIDevice.shared.press(.home)
    app.activate()
    XCTAssertFalse(allow.waitForExistence(timeout: 5), "asked twice for the same")
  }

  /// What iOS sees in a text without reading it: ClipWatch relies on it.
  func testPatterns() async throws {
    let all: Set<PartialKeyPath<UIPasteboard.DetectedValues>> = [\.probableWebURL, \.probableWebSearch, \.number, \.links, \.postalAddresses, \.flightNumbers, \.phoneNumbers, \.moneyAmounts]
    let texts = [
      "https://maps.app.goo.gl/AbCdEf123", "See https://maps.app.goo.gl/AbCdEf123 for it", "maps.google.com/?q=1,2", "geo:25.1972,55.2744", "25.1972, 55.2744", "25.1972,55.2744", "25.1972 55.2744",
      "25.1972° N, 55.2744° E", "25°11'50\"N 55°16'28\"E", "-33.8568, 151.2153", "482913", "12.5", "+971 4 000 0000", "Milk, bread and two lemons", "3 lemons, 4 eggs",
    ]
    for text in texts {
      UIPasteboard.general.string = text
      let found = try await UIPasteboard.general.detectedPatterns(for: all)
      print("PATTERNS \(text) => \(found.map { "\($0)" }.sorted())")
    }
  }

  /// Coordinates are asked for; a code only once, and then no digits any more.
  func testDigits() {
    XCTAssertTrue(copied("25.1972, 55.2744", "digits"), "did not notice coordinates")
    allow.tap()
    sleep(2)
    XCTAssertTrue(copied("482913"))
    allow.tap()
    sleep(2)
    XCTAssertFalse(copied("482914"), "asked for digits again")
  }
}
