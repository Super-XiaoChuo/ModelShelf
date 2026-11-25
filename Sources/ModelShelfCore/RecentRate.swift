import Foundation

/// Bytes per second over the last few seconds of a copy. An average since the
/// start let a slow first minute hold the shown speed and the time left down
/// for the rest of a long move, long after the link was back to full speed.
struct RecentRate {
  let window: Double
  private var samples: [(time: Double, bytes: UInt64)]
  init(window: Double = 10, now: Double = ProcessInfo.processInfo.systemUptime) {
    self.window = window
    samples = [(now, 0)]
  }
  /// total: bytes copied since the start. Returns the current rate.
  mutating func add(total: UInt64, now: Double = ProcessInfo.processInfo.systemUptime) -> Double {
    samples.append((now, total))
    // Keep the newest sample that is at least a window old as the baseline.
    while samples.count > 2, now - samples[1].time >= window { samples.removeFirst() }
    let first = samples[0]
    return Double(total - first.bytes) / max(0.001, now - first.time)
  }
}
