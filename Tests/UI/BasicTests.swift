import XCTest

/// The app with the demo car, touched as a finger does.
@MainActor class DemoCase: XCTestCase {
  let app = XCUIApplication(bundleIdentifier: "com.diaa.tool.remote.ipad")

  override func setUp() { continueAfterFailure = false }

  /// Arguments as in Tests/screens-iPhone.txt: page, show, and flags without their dash.
  func open(_ page: String, show: String = "", _ flags: String...) {
    app.launchEnvironment["DIAA_DEMO_DIR"] = ProcessInfo.processInfo.environment["DIAA_DEMO_DIR"]
    app.launchArguments = ["-demo", "-page", page] + (show.isEmpty ? [] : ["-show", show]) + flags.map { "-" + $0 }
    app.launch()
    XCTAssertTrue(app.staticTexts.firstMatch.waitForExistence(timeout: 30), "Nothing on \(page)")
  }

  func picture(_ name: String) {
    let picture = XCTAttachment(screenshot: app.screenshot(), quality: .medium)
    picture.name = name
    picture.lifetime = .keepAlways
    add(picture)
  }
}

final class BasicTests: DemoCase {
  func testPagesScroll() {
    for page in ["home", "status", "trips"] {
      open(page)
      app.swipeUp()
      app.swipeDown()
      XCTAssertEqual(app.state, .runningForeground)
      picture(page)
    }
  }
}
