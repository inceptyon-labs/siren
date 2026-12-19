import XCTest

/// Drives Siren's player scrubber in the simulator. Siren must already be installed; run.sh does both.
/// Environment (pass with a TEST_RUNNER_ prefix to xcodebuild): SIREN_SERVER, SIREN_KEY, SIREN_ITEM,
/// optional SIREN_BUNDLE.
final class ScrubTests: XCTestCase {
  private var app: XCUIApplication!

  /// Siren animates while it plays, so XCUITest's wait for the app to idle before each event runs
  /// to its 60 s timeout. This replaces XCUIApplicationProcess's wait with a no-op.
  private static let skipIdleWaits: Void = {
    guard let process = objc_getClass("XCUIApplicationProcess") as? AnyClass else { return }
    var count: UInt32 = 0
    guard let methods = class_copyMethodList(process, &count) else { return }
    defer { free(methods) }
    for method in UnsafeBufferPointer(start: methods, count: Int(count)) {
      let name = NSStringFromSelector(method_getName(method))
      guard name.hasPrefix("waitForQuiescence") else { continue }
      print("SCRUB skipping \(name) \(String(cString: method_getTypeEncoding(method)!))")
      let noop: @convention(block) (AnyObject) -> Void = { _ in }
      method_setImplementation(method, imp_implementationWithBlock(noop))
    }
  }()

  override func setUpWithError() throws {
    continueAfterFailure = true
    if ProcessInfo.processInfo.environment["SCRUB_KEEP_IDLE_WAITS"] == nil { _ = Self.skipIdleWaits }
    let env = ProcessInfo.processInfo.environment
    app = XCUIApplication(bundleIdentifier: env["SIREN_BUNDLE"] ?? "com.inceptyon.siren")
    app.launchArguments = [
      "-SirenScreenshotServer", try XCTUnwrap(env["SIREN_SERVER"]),
      "-SirenScreenshotKey", try XCTUnwrap(env["SIREN_KEY"]),
      "-SirenScreenshotPlayer", try XCTUnwrap(env["SIREN_ITEM"]),
    ]
    app.launch()
  }

  override func tearDownWithError() throws {
    button("Pause")?.tap()
    app.terminate()
  }

  func testScrub() throws {
    let slider = app.sliders.firstMatch
    XCTAssertTrue(slider.waitForExistence(timeout: 60), "player's scrubber never appeared")
    sleep(2)
    try XCTUnwrap(button("Play"), "no Play button under the scrubber").tap()
    let started = Date()
    while button("Pause") == nil, Date().timeIntervalSince(started) < 30 { usleep(500_000) }
    XCTAssertNotNil(button("Pause"), "playback never started")
    sleep(3)

    let a = sample("playing")
    sleep(3)
    let b = sample("playing +3s")
    XCTAssertGreaterThan(b.elapsed, a.elapsed, "times should advance before any drag")

    try drag(slider, to: b.position > 0.5 ? 0.2 : 0.8, label: "drag 1")
    try XCTUnwrap(button("Forward 30 seconds")).tap()
    sleep(1)
    let c = sample("after skip +30")
    sleep(3)
    let d = sample("after skip +3s")
    XCTAssertGreaterThan(d.elapsed, c.elapsed, "times should advance after a skip")

    try drag(slider, to: d.position > 0.5 ? 0.2 : 0.8, label: "drag 2")
  }

  /// Holds the thumb still for 3 s before letting go, then drags again.
  func testHeldDrag() throws {
    let slider = app.sliders.firstMatch
    XCTAssertTrue(slider.waitForExistence(timeout: 60), "player's scrubber never appeared")
    sleep(2)
    try XCTUnwrap(button("Play"), "no Play button under the scrubber").tap()
    sleep(5)
    let start = sample("playing")
    try drag(slider, to: start.position > 0.5 ? 0.2 : 0.8, hold: 3.5, label: "held drag")
    try drag(slider, to: 0.5, label: "drag after held")
    try drag(slider, to: start.position > 0.5 ? 0.2 : 0.8, label: "second drag after held")
  }

  /// Drags the thumb toward `target` (0...1), then checks that playback went where the thumb was
  /// dropped and that the times keep moving. `seekWithin` is how long the seek may take.
  private func drag(
    _ slider: XCUIElement,
    to target: Double,
    hold: TimeInterval = 0.3,
    seekWithin: TimeInterval = 1.5,
    label: String
  ) throws {
    let before = sample("\(label): before")
    let from = slider.coordinate(withNormalizedOffset: CGVector(dx: before.position, dy: 0.5))
    let to = slider.coordinate(withNormalizedOffset: CGVector(dx: target, dy: 0.5))
    from.press(forDuration: 0.3, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: hold)
    let released = Date()

    var timeline: [(at: TimeInterval, sample: Sample)] = []
    while Date().timeIntervalSince(released) < 7 {
      let at = Date().timeIntervalSince(released)
      timeline.append((at, sample(String(format: "\(label): +%.1fs", at))))
      usleep(timeline.count < 5 ? 100_000 : 900_000)
    }
    let last = try XCTUnwrap(timeline.last).sample
    XCTAssertGreaterThan(abs(last.position - before.position), 0.2, "\(label): the thumb should have moved")
    XCTAssertEqual(
      last.fraction,
      last.position,
      accuracy: 0.03,
      "\(label): playback should be where the thumb was dropped"
    )
    let seeked = timeline.first { abs($0.sample.fraction - $0.sample.position) < 0.03 }
    XCTAssertNotNil(seeked, "\(label): playback never seeked")
    if let seeked {
      print(String(format: "SCRUB \(label): seek seen %.1f s after release", seeked.at))
      XCTAssertLessThan(seeked.at, seekWithin, "\(label): the seek came late")
      XCTAssertGreaterThan(last.elapsed, seeked.sample.elapsed, "\(label): the times should keep moving after the seek")
    }
  }

  /// The player's own button with this label: the one below the scrubber, not the mini player's.
  private func button(_ label: String) -> XCUIElement? {
    let top = app.sliders.firstMatch.frame.maxY
    return app.buttons.matching(NSPredicate(format: "label == %@", label)).allElementsBoundByIndex
      .first { $0.exists && $0.frame.minY > top }
  }

  private struct Sample {
    var position: Double  // the slider's own value
    var elapsed: Double  // seconds, from the elapsed label
    var remaining: Double  // seconds, from the remaining label
    var fraction: Double { elapsed + remaining > 0 ? elapsed / (elapsed + remaining) : 0 }
  }

  private func sample(_ note: String) -> Sample {
    let slider = app.sliders.firstMatch
    let value = (slider.value as? String) ?? ""
    let position =
      (Double(value.replacingOccurrences(of: "%", with: "").trimmingCharacters(in: .whitespaces)) ?? -100) / 100
    func text(_ pattern: String) -> String {
      let match = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", pattern)).firstMatch
      return match.exists ? match.label : ""
    }
    let elapsed = seconds(text(#"^\d+:\d\d(:\d\d)?$"#))
    let remaining = seconds(text(#"^[−-]\d+:\d\d(:\d\d)?$"#))
    let s = Sample(position: position, elapsed: elapsed, remaining: remaining)
    print(
      String(
        format: "SCRUB %@ | slider %@ | elapsed %.0f s | remaining %.0f s | elapsed/chapter %.3f",
        note,
        value,
        elapsed,
        remaining,
        s.fraction
      )
    )
    return s
  }

  private func seconds(_ clock: String) -> Double {
    clock.trimmingCharacters(in: CharacterSet(charactersIn: "−-")).split(separator: ":").reduce(0) {
      $0 * 60 + (Double($1) ?? 0)
    }
  }
}
