import XCTest

@testable import ModelShelfCore

/// The shown speed follows the last few seconds, so a slow start does not
/// hold it down for the rest of a long move.
final class RecentRateTests: XCTestCase {
  func testSpeedRecoversAfterASlowStart() {
    var rate = RecentRate(window: 10, now: 0)
    var total: UInt64 = 0, shown = 0.0
    // One minute at 15 MB/s, then half a minute at 200 MB/s.
    for tenth in 1...900 {
      total += UInt64(tenth <= 600 ? 1_500_000 : 20_000_000)
      shown = rate.add(total: total, now: Double(tenth) / 10)
      if tenth == 600 { XCTAssertEqual(shown / 1e6, 15, accuracy: 0.5) }
    }
    XCTAssertEqual(shown / 1e6, 200, accuracy: 1)
    // The average since the start would still show about 77 MB/s.
    XCTAssertLessThan(Double(total) / 90 / 1e6, 80)
  }

  func testFirstSecondsUseEverythingSoFar() {
    var rate = RecentRate(window: 10, now: 0)
    _ = rate.add(total: 50_000_000, now: 1)
    XCTAssertEqual(rate.add(total: 300_000_000, now: 2) / 1e6, 150, accuracy: 0.01)
  }

  func testAPauseInsideTheWindowLowersTheSpeed() {
    var rate = RecentRate(window: 10, now: 0)
    var total: UInt64 = 0
    for second in 1...20 {
      total += 200_000_000
      _ = rate.add(total: total, now: Double(second))
    }
    // Five seconds with nothing written (a file being flushed), then one chunk.
    let shown = rate.add(total: total + 4_000_000, now: 25)
    XCTAssertLessThan(shown / 1e6, 120)
  }
}
