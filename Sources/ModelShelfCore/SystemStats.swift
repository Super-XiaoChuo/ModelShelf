import Darwin
import Foundation
import IOKit

/// One reading of this Mac's load.
/// A program's share of GPU time over the last sampling interval.
public struct GPUUser: Equatable {
  public let pid: Int32, name: String, share: Double
}
public struct SystemSnapshot {
  /// Programs using the GPU since the previous sample, busiest first.
  /// Filled only while `SystemSampler.detail` is on.
  public var gpuUsers = [GPUUser]()
  /// 0...1 over all cores, and per core.
  public var cpu = 0.0, cores = [Double]()
  public var memoryTotal: UInt64 = 0
  /// App memory, wired and compressed add up to what Activity Monitor calls "memory used".
  public var memoryApp: UInt64 = 0, memoryWired: UInt64 = 0, memoryCompressed: UInt64 = 0
  public var memoryUsed: UInt64 { memoryApp + memoryWired + memoryCompressed }
  /// 1 normal, 2 warning, 4 critical (the kernel's own levels); 0 unknown.
  public var pressure = 0
  public var swapUsed: UInt64 = 0
  /// Bytes per second over the wired and Wi-Fi interfaces.
  public var netIn = 0.0, netOut = 0.0
  /// 0...1, or nil when the graphics driver does not report it.
  public var gpu: Double?
  public var uptime: TimeInterval = 0
  public init() {}
}
/// Free and total bytes of the volume holding a path, or nil if it cannot be read.
public func volumeSpace(_ path: String) -> (free: UInt64, total: UInt64)? {
  var s = statfs()
  guard statfs(path, &s) == 0 else { return nil }
  return (UInt64(s.f_bavail) * UInt64(s.f_bsize), UInt64(s.f_blocks) * UInt64(s.f_bsize))
}
/// Reads load figures. Rates (CPU, network) are measured between two calls
/// of `sample()`, so the first call reports zero for them.
public final class SystemSampler {
  private var lastTicks = [[UInt32]](), lastNet: (inBytes: UInt32, outBytes: UInt32)?, lastTime = Date()
  public init() {}
  public func sample() -> SystemSnapshot {
    var snapshot = SystemSnapshot()
    let now = Date()
    let elapsed = max(0.05, now.timeIntervalSince(lastTime))
    lastTime = now
    // CPU ticks per core: user, system, idle, nice.
    var coreCount: natural_t = 0
    var info: processor_info_array_t?
    var infoCount: mach_msg_type_number_t = 0
    if host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &coreCount, &info, &infoCount)
      == KERN_SUCCESS, let info
    {
      var ticks = [[UInt32]]()
      for core in 0..<Int(coreCount) {
        ticks.append((0..<4).map { UInt32(bitPattern: info[core * 4 + $0]) })
      }
      vm_deallocate(
        mach_task_self_, vm_address_t(bitPattern: info),
        vm_size_t(Int(infoCount) * MemoryLayout<integer_t>.size))
      if lastTicks.count == ticks.count {
        var busyAll = 0.0, totalAll = 0.0
        for (old, new) in zip(lastTicks, ticks) {
          let delta = zip(old, new).map { Double($1 &- $0) }
          let total = delta.reduce(0, +)
          let busy = total - delta[Int(CPU_STATE_IDLE)]
          snapshot.cores.append(total > 0 ? busy / total : 0)
          busyAll += busy
          totalAll += total
        }
        snapshot.cpu = totalAll > 0 ? busyAll / totalAll : 0
      } else {
        snapshot.cores = [Double](repeating: 0, count: ticks.count)
      }
      lastTicks = ticks
    }
    // Memory.
    snapshot.memoryTotal = ProcessInfo.processInfo.physicalMemory
    var vm = vm_statistics64()
    var vmCount = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
    let result = withUnsafeMutablePointer(to: &vm) {
      $0.withMemoryRebound(to: integer_t.self, capacity: Int(vmCount)) {
        host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &vmCount)
      }
    }
    if result == KERN_SUCCESS {
      let page = UInt64(vm_kernel_page_size)
      snapshot.memoryApp = UInt64(vm.internal_page_count) &- UInt64(vm.purgeable_count)
      if snapshot.memoryApp > UInt64(vm.internal_page_count) { snapshot.memoryApp = 0 }
      snapshot.memoryApp *= page
      snapshot.memoryWired = UInt64(vm.wire_count) * page
      snapshot.memoryCompressed = UInt64(vm.compressor_page_count) * page
    }
    var level: Int32 = 0
    var levelSize = MemoryLayout<Int32>.size
    if sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &levelSize, nil, 0) == 0 {
      snapshot.pressure = Int(level)
    }
    var swap = xsw_usage()
    var swapSize = MemoryLayout<xsw_usage>.size
    if sysctlbyname("vm.swapusage", &swap, &swapSize, nil, 0) == 0 { snapshot.swapUsed = swap.xsu_used }
    // Network: byte counters of en* interfaces. They are 32-bit and wrap,
    // which the wrapping subtraction absorbs.
    var addresses: UnsafeMutablePointer<ifaddrs>?
    if getifaddrs(&addresses) == 0 {
      var inBytes: UInt32 = 0, outBytes: UInt32 = 0
      var cursor = addresses
      while let entry = cursor {
        defer { cursor = entry.pointee.ifa_next }
        guard let address = entry.pointee.ifa_addr, address.pointee.sa_family == UInt8(AF_LINK),
          String(cString: entry.pointee.ifa_name).hasPrefix("en"), let raw = entry.pointee.ifa_data
        else { continue }
        let data = raw.assumingMemoryBound(to: if_data.self).pointee
        inBytes = inBytes &+ data.ifi_ibytes
        outBytes = outBytes &+ data.ifi_obytes
      }
      freeifaddrs(addresses)
      if let last = lastNet {
        snapshot.netIn = Double(inBytes &- last.inBytes) / elapsed
        snapshot.netOut = Double(outBytes &- last.outBytes) / elapsed
      }
      lastNet = (inBytes, outBytes)
    }
    snapshot.gpu = SystemSampler.gpuUtilization()
    if detail {
      let times = SystemSampler.gpuTimes()
      if let last = lastGPU {
        let elapsed = now.timeIntervalSince(last.at) * 1e9
        snapshot.gpuUsers = times.compactMap { pid, entry -> GPUUser? in
          guard let before = last.times[pid], entry.nanos > before.nanos, elapsed > 0 else { return nil }
          let share = min(1, Double(entry.nanos - before.nanos) / elapsed)
          return share >= 0.02 ? GPUUser(pid: pid, name: SystemSampler.label(pid: pid, fallback: entry.name), share: share) : nil
        }.sorted { $0.share > $1.share }
      }
      lastGPU = (now, times)
    } else {
      lastGPU = nil
    }
    var boot = timeval()
    var bootSize = MemoryLayout<timeval>.size
    if sysctlbyname("kern.boottime", &boot, &bootSize, nil, 0) == 0, boot.tv_sec > 0 {
      snapshot.uptime = now.timeIntervalSince1970 - Double(boot.tv_sec)
    }
    return snapshot
  }
  /// Turn on to also measure which programs use the GPU.
  public var detail = false
  private var lastGPU: (at: Date, times: [Int32: (name: String, nanos: UInt64)])?
  /// GPU time each program has accumulated, from the accelerator's client
  /// entries in the I/O registry. Readable without privileges.
  static func gpuTimes() -> [Int32: (name: String, nanos: UInt64)] {
    var result = [Int32: (name: String, nanos: UInt64)]()
    var iterator: io_iterator_t = 0
    guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator) == KERN_SUCCESS
    else { return result }
    defer { IOObjectRelease(iterator) }
    while case let service = IOIteratorNext(iterator), service != 0 {
      defer { IOObjectRelease(service) }
      var children: io_iterator_t = 0
      guard IORegistryEntryGetChildIterator(service, kIOServicePlane, &children) == KERN_SUCCESS else { continue }
      defer { IOObjectRelease(children) }
      while case let client = IOIteratorNext(children), client != 0 {
        defer { IOObjectRelease(client) }
        guard
          let creator = IORegistryEntryCreateCFProperty(client, "IOUserClientCreator" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? String,
          creator.hasPrefix("pid "), let comma = creator.firstIndex(of: ","),
          let pid = Int32(creator[creator.index(creator.startIndex, offsetBy: 4)..<comma]),
          let usage = IORegistryEntryCreateCFProperty(client, "AppUsage" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? [[String: Any]]
        else { continue }
        let nanos = usage.reduce(UInt64(0)) { $0 + (($1["accumulatedGPUTime"] as? NSNumber)?.uint64Value ?? 0) }
        let name = creator[creator.index(after: comma)...].trimmingCharacters(in: .whitespaces)
        result[pid] = (name, (result[pid]?.nanos ?? 0) + nanos)
      }
    }
    return result
  }
  /// A readable name: the app a process belongs to, or for a Python
  /// interpreter the environment it runs from.
  static func label(pid: Int32, fallback: String) -> String {
    var buffer = [CChar](repeating: 0, count: 4096)
    proc_pidpath(pid, &buffer, UInt32(buffer.count))
    let path = String(cString: buffer)
    // A virtual environment's interpreter is a link to the shared one; the
    // path the program was started with still names the environment.
    if (path as NSString).lastPathComponent.lowercased().hasPrefix("python"), let started = launchPath(pid: pid) {
      let named = label(path: started, fallback: "")
      if !named.isEmpty { return named }
    }
    return label(path: path, fallback: fallback)
  }
  /// The path a process was launched with (its first argument).
  static func launchPath(pid: Int32) -> String? {
    var mib = [CTL_KERN, KERN_PROCARGS2, pid]
    var size = 0
    guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return nil }
    var data = [UInt8](repeating: 0, count: size)
    guard sysctl(&mib, 3, &data, &size, nil, 0) == 0 else { return nil }
    // Layout: argc, the executable path, padding zeros, then argv[0]…
    var index = MemoryLayout<Int32>.size
    while index < size, data[index] != 0 { index += 1 }
    while index < size, data[index] == 0 { index += 1 }
    let start = index
    while index < size, data[index] != 0 { index += 1 }
    return start < index ? String(decoding: data[start..<index], as: UTF8.self) : nil
  }
  static func label(path: String, fallback: String) -> String {
    let parts = path.split(separator: "/").map(String.init)
    if let app = parts.first(where: { $0.hasSuffix(".app") }) { return String(app.dropLast(4)) }
    if parts.count >= 3, parts[parts.count - 1].lowercased().hasPrefix("python"), parts[parts.count - 2] == "bin" {
      let home = parts[parts.count - 3]
      if !["usr", "local", "opt", "homebrew", "Current"].contains(home), home.first?.isNumber != true { return home }
    }
    return fallback
  }
  /// The busiest graphics accelerator's "Device Utilization %", as 0...1.
  static func gpuUtilization() -> Double? {
    var iterator: io_iterator_t = 0
    guard
      IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator)
        == KERN_SUCCESS
    else { return nil }
    defer { IOObjectRelease(iterator) }
    var best: Double?
    while case let service = IOIteratorNext(iterator), service != 0 {
      defer { IOObjectRelease(service) }
      guard
        let stats = IORegistryEntryCreateCFProperty(
          service, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)?
          .takeRetainedValue() as? [String: Any],
        let value = stats["Device Utilization %"] as? NSNumber
      else { continue }
      best = max(best ?? 0, value.doubleValue / 100)
    }
    return best
  }
}
