import AppKit

/// The two small sounds of a module leaving and entering its slot, with a tap
/// on the trackpad. Made here from a few decaying tones and noise, so the app
/// ships no audio files.
enum Clack {
  enum Kind { case eject, insert }
  private static var sounds = [Kind: NSSound]()
  static func play(_ kind: Kind, after delay: Double = 0) {
    DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
      NSHapticFeedbackManager.defaultPerformer.perform(
        kind == .insert ? .alignment : .generic, performanceTime: .now)
      guard Prefs.moveSound else { return }
      if sounds[kind] == nil { sounds[kind] = NSSound(data: wave(kind)) }
      guard let sound = sounds[kind] else { return }
      sound.stop()
      sound.volume = 0.45
      sound.play()
    }
  }
  private static func wave(_ kind: Kind) -> Data {
    let rate = 44_100.0
    let count = Int(rate * (kind == .insert ? 0.16 : 0.12))
    var seed: UInt32 = 0x2545_F491
    func noise() -> Double {
      seed = seed &* 1_664_525 &+ 1_013_904_223
      return Double(seed >> 8) / Double(1 << 23) - 1
    }
    /// One burst starting at `start`: noise for the snap, tones for the body.
    func burst(_ t: Double, _ start: Double, noiseDecay: Double, tones: [(hz: Double, decay: Double, gain: Double)], grit: Double)
      -> Double
    {
      let u = t - start
      guard u >= 0 else { return 0 }
      var value = noise() * exp(-u * noiseDecay) * grit
      for tone in tones { value += sin(2 * .pi * tone.hz * u) * exp(-u * tone.decay) * tone.gain }
      return value
    }
    var samples = [Int16]()
    samples.reserveCapacity(count)
    for i in 0..<count {
      let t = Double(i) / rate
      let value: Double
      switch kind {
      case .eject:
        // Two light ticks: the latch lets go, then the module is free.
        value =
          burst(t, 0, noiseDecay: 260, tones: [(3100, 210, 0.3)], grit: 0.45)
          + burst(t, 0.048, noiseDecay: 200, tones: [(2300, 170, 0.32), (640, 90, 0.2)], grit: 0.5)
      case .insert:
        // One firm clack with a low body: it is home.
        value = burst(
          t, 0, noiseDecay: 110, tones: [(150, 36, 0.8), (420, 70, 0.3), (2400, 190, 0.22)], grit: 0.55)
      }
      samples.append(Int16(max(-1, min(1, value * 0.7)) * 32_000))
    }
    var data = Data()
    func put<T: FixedWidthInteger>(_ value: T) {
      withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
    }
    let bytes = UInt32(samples.count * 2)
    data.append(contentsOf: Array("RIFF".utf8)); put(36 + bytes)
    data.append(contentsOf: Array("WAVEfmt ".utf8)); put(UInt32(16)); put(UInt16(1)); put(UInt16(1))
    put(UInt32(rate)); put(UInt32(rate) * 2); put(UInt16(2)); put(UInt16(16))
    data.append(contentsOf: Array("data".utf8)); put(bytes)
    for sample in samples { put(sample) }
    return data
  }
}
