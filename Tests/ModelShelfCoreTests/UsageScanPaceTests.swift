import XCTest

@testable import ModelShelfDesktop

final class UsageScanPaceTests: XCTestCase {
  func testRoutineChecksLeaveTwentyTimesTheirOwnLength() {
    // A quick check: the cooldown decides.
    XCTAssertEqual(Coordinator.usageWait(cooldown: 240, lastTook: 0.3), 240)
    XCTAssertEqual(Coordinator.usageWait(cooldown: 8, lastTook: 0.3), 8)
    // A slow one (many programs running): its own length decides.
    XCTAssertEqual(Coordinator.usageWait(cooldown: 240, lastTook: 180), 3600)
    XCTAssertEqual(Coordinator.usageWait(cooldown: 8, lastTook: 2.5), 50)
    // Asked for by the user, or after a move was refused: at once.
    XCTAssertEqual(Coordinator.usageWait(cooldown: 0, lastTook: 180), 0)
  }
}
