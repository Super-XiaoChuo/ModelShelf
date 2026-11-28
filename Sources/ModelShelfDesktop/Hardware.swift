import Darwin
import Foundation
import IOKit
import Metal
import ModelShelfControl

/// This Mac's chip, memory and GPU, read locally once.
public enum Hardware {
  public static let current: HardwareInfo = read()

  static func read() -> HardwareInfo {
    let os = ProcessInfo.processInfo.operatingSystemVersion
    return HardwareInfo(
      chip: string("machdep.cpu.brand_string") ?? "Apple Silicon",
      memoryBytes: ProcessInfo.processInfo.physicalMemory,
      performanceCores: number("hw.perflevel0.physicalcpu"),
      efficiencyCores: number("hw.perflevel1.physicalcpu"),
      gpuCores: gpuCoreCount(),
      gpuWorkingSetBytes: MTLCreateSystemDefaultDevice().map { $0.recommendedMaxWorkingSetSize },
      macOS: "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)")
  }
  private static func string(_ name: String) -> String? {
    var size = 0
    guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
    var buffer = [CChar](repeating: 0, count: size)
    guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
    let text = String(cString: buffer).trimmingCharacters(in: .whitespaces)
    return text.isEmpty ? nil : text
  }
  private static func number(_ name: String) -> Int? {
    var value: Int32 = 0
    var size = MemoryLayout<Int32>.size
    guard sysctlbyname(name, &value, &size, nil, 0) == 0, value > 0 else { return nil }
    return Int(value)
  }
  /// From the GPU's entry in the I/O registry (Apple Silicon only).
  private static func gpuCoreCount() -> Int? {
    var iterator: io_iterator_t = 0
    guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AGXAccelerator"), &iterator) == KERN_SUCCESS
    else { return nil }
    defer { IOObjectRelease(iterator) }
    var entry = IOIteratorNext(iterator)
    while entry != 0 {
      defer {
        IOObjectRelease(entry)
        entry = IOIteratorNext(iterator)
      }
      if let value = IORegistryEntryCreateCFProperty(entry, "gpu-core-count" as CFString, kCFAllocatorDefault, 0)?
        .takeRetainedValue() as? NSNumber, value.intValue > 0
      {
        return value.intValue
      }
    }
    return nil
  }
}
