import XCTest

/// Drags a bare Slider in each container of the host app and prints the order of its callbacks.
final class ProbeTests: XCTestCase {
  func testCallbackOrder() throws {
    let modes =
      (ProcessInfo.processInfo.environment["PROBE_MODES"]?.split(separator: ",").map(String.init)) ?? [
        "plain", "scroll", "scrollDisabled", "sheet", "sheetIndicator", "sheetScrollDisabled", "cover",
      ]
    for mode in modes {
      let app = XCUIApplication()
      app.launchArguments = ["-Mode", mode]
      app.launch()
      let slider = app.sliders.firstMatch
      XCTAssertTrue(slider.waitForExistence(timeout: 20), mode)
      sleep(1)
      let from = slider.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
      from.press(
        forDuration: 0.3,
        thenDragTo: slider.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)),
        withVelocity: .slow,
        thenHoldForDuration: 0.3
      )
      sleep(1)
      let first = app.staticTexts["log"].label
      slider.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5))
        .press(forDuration: 0.1, thenDragTo: slider.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)))
      sleep(1)
      let second = app.staticTexts["log"].label
      print("PROBE \(mode) | after drag 1: \(first) | after drag 2: \(second) | slider \(slider.value ?? "?")")
      app.terminate()
    }
  }
}
