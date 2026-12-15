import Darwin
import XCTest

@testable import ModelShelfCore

final class InUseTests: XCTestCase {
  private func makeFile() throws -> (String, FileKey) {
    let path = NSTemporaryDirectory() + "modelshelf-inuse-\(UUID().uuidString).bin"
    try Data(repeating: 7, count: 32 * 1024).write(to: URL(fileURLWithPath: path))
    var s = stat()
    XCTAssertEqual(stat(path, &s), 0)
    return (path, FileKey(device: UInt64(UInt32(bitPattern: s.st_dev)), inode: UInt64(s.st_ino)))
  }
  func testOpenDescriptorIsReported() throws {
    let (path, key) = try makeFile()
    defer { unlink(path) }
    XCTAssertTrue(InUseScanner.scan([key], includeSelf: true).isEmpty)
    let fd = open(path, O_RDONLY)
    XCTAssertGreaterThanOrEqual(fd, 0)
    XCTAssertFalse(InUseScanner.scan([key], includeSelf: true)[key, default: []].isEmpty)
    // The app's own handles never count.
    XCTAssertTrue(InUseScanner.scan([key]).isEmpty)
    close(fd)
    XCTAssertTrue(InUseScanner.scan([key], includeSelf: true).isEmpty)
  }
  func testMappingWithoutDescriptorIsReported() throws {
    let (path, key) = try makeFile()
    defer { unlink(path) }
    let fd = open(path, O_RDONLY)
    let map = mmap(nil, 32 * 1024, PROT_READ, MAP_PRIVATE, fd, 0)
    XCTAssertNotEqual(map, MAP_FAILED)
    close(fd)
    XCTAssertFalse(InUseScanner.scan([key], includeSelf: true)[key, default: []].isEmpty)
    munmap(map, 32 * 1024)
    XCTAssertTrue(InUseScanner.scan([key], includeSelf: true).isEmpty)
  }
  func testOtherProcessIsNamed() throws {
    let (path, key) = try makeFile()
    defer { unlink(path) }
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/tail")
    process.arguments = ["-f", path]
    process.standardOutput = FileHandle.nullDevice
    try process.run()
    defer { process.terminate() }
    var users = Set<String>()
    for _ in 0..<40 where users.isEmpty {
      usleep(50_000)
      users = InUseScanner.scan([key])[key, default: []]
    }
    XCTAssertEqual(users, ["tail"])
  }
  func testSimulatorSystemProgramsAreRecognised() {
    let runtime = "/Library/Developer/CoreSimulator/Profiles/Runtimes/iOS 26.4.simruntime/Contents/Resources/RuntimeRoot"
    XCTAssertTrue(InUseScanner.simulatorSystem(path: "/private/var/run/com.apple.security.cryptexd/mnt/iOS_23E244" + runtime + "/usr/libexec/logd"))
    XCTAssertTrue(InUseScanner.simulatorSystem(path: runtime + "/System/Library/CoreServices/SpringBoard.app/SpringBoard"))
    // An app installed in a simulator, the simulator's services on the Mac
    // and ordinary programs are checked in full.
    XCTAssertFalse(InUseScanner.simulatorSystem(path: "/Users/me/Library/Developer/CoreSimulator/Devices/0A1B2C3D-0000-4000-8000-000000000000/data/Containers/Bundle/Application/4E5F6A7B-0000-4000-8000-000000000000/Demo.app/Demo"))
    XCTAssertFalse(InUseScanner.simulatorSystem(path: "/Library/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A/Resources/SimRenderingServices.simdeviceio/Contents/XPCServices/SimRenderServer.xpc/Contents/MacOS/SimRenderServer"))
    XCTAssertFalse(InUseScanner.simulatorSystem(path: "/opt/homebrew/bin/python3.12"))
    XCTAssertFalse(InUseScanner.simulatorSystem(path: ""))
  }
  func testSkippedMappingsStillCountOpenDescriptors() throws {
    let (path, key) = try makeFile()
    defer { unlink(path) }
    var buffer = [CChar](repeating: 0, count: 4096)
    XCTAssertGreaterThan(proc_pidpath(getpid(), &buffer, UInt32(buffer.count)), 0)
    let own = String(cString: buffer)
    let skipped: (String) -> Bool = { $0 == own }
    let fd = open(path, O_RDONLY)
    let map = mmap(nil, 32 * 1024, PROT_READ, MAP_PRIVATE, fd, 0)
    XCTAssertNotEqual(map, MAP_FAILED)
    // The descriptor is seen although the mappings are not walked.
    XCTAssertFalse(InUseScanner.scanProcesses([key], includeSelf: true, mappingsSkipped: skipped)[key, default: []].isEmpty)
    close(fd)
    // Only the mapping is left: not seen for a skipped program, seen otherwise.
    XCTAssertTrue(InUseScanner.scanProcesses([key], includeSelf: true, mappingsSkipped: skipped).isEmpty)
    XCTAssertFalse(InUseScanner.scanProcesses([key], includeSelf: true)[key, default: []].isEmpty)
    munmap(map, 32 * 1024)
  }
  func testRememberedWalkSeesAMappingComeAndGo() throws {
    let (path, key) = try makeFile()
    defer { unlink(path) }
    let memo = MappingMemo()
    XCTAssertTrue(InUseScanner.scanProcesses([key], includeSelf: true, memo: memo).isEmpty)
    let fd = open(path, O_RDONLY)
    let map = mmap(nil, 32 * 1024, PROT_READ, MAP_PRIVATE, fd, 0)
    XCTAssertNotEqual(map, MAP_FAILED)
    close(fd)
    // The address space grew by the mapping: walked again, and found.
    XCTAssertFalse(InUseScanner.scanProcesses([key], includeSelf: true, memo: memo)[key, default: []].isEmpty)
    munmap(map, 32 * 1024)
    XCTAssertTrue(InUseScanner.scanProcesses([key], includeSelf: true, memo: memo).isEmpty)
  }
  func testUnchangedProgramIsNotWalkedAgain() throws {
    let (path, key) = try makeFile()
    defer { unlink(path) }
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/sleep")
    process.arguments = ["30"]
    try process.run()
    defer { process.terminate() }
    usleep(300_000)
    let pid = process.processIdentifier
    let memo = MappingMemo()
    _ = InUseScanner.scanProcesses([key], memo: memo)
    let first = try XCTUnwrap(memo.entries[pid]).walked
    usleep(20_000)
    _ = InUseScanner.scanProcesses([key], memo: memo)
    // Still the first walk: the sleeping program was not gone through again.
    XCTAssertEqual(memo.entries[pid]?.walked, first)
    // Past its lifetime it is walked anew.
    memo.lifetime = 0
    _ = InUseScanner.scanProcesses([key], memo: memo)
    let second = try XCTUnwrap(memo.entries[pid]).walked
    XCTAssertGreaterThan(second, first)
    // So it is when the scan asks about other files.
    memo.lifetime = 300
    usleep(20_000)
    _ = InUseScanner.scanProcesses([key, FileKey(device: key.device, inode: key.inode &+ 1)], memo: memo)
    XCTAssertGreaterThan(try XCTUnwrap(memo.entries[pid]).walked, second)
  }
  func testScanIsFast() throws {
    let (path, key) = try makeFile()
    defer { unlink(path) }
    let start = Date()
    _ = InUseScanner.scan([key])
    let seconds = Date().timeIntervalSince(start)
    print("in-use scan of all processes: \(String(format: "%.3f", seconds)) s")
    XCTAssertLessThan(seconds, 3)
    let memo = MappingMemo()
    _ = InUseScanner.scanProcesses([key], memo: memo)
    let again = Date()
    _ = InUseScanner.scanProcesses([key], memo: memo)
    print("the same with remembered walks: \(String(format: "%.3f", Date().timeIntervalSince(again))) s")
  }
}

final class SystemStatsTests: XCTestCase {
  func testSamplerReportsPlausibleValues() {
    let sampler = SystemSampler()
    _ = sampler.sample()
    var x = 0.0
    for i in 0..<3_000_000 { x += Double(i).squareRoot() }
    XCTAssertGreaterThan(x, 0)
    let s = sampler.sample()
    print("stats: cpu \(s.cpu) cores \(s.cores.count) mem \(s.memoryUsed >> 20)/\(s.memoryTotal >> 20) MiB pressure \(s.pressure) swap \(s.swapUsed >> 20) net \(Int(s.netIn))/\(Int(s.netOut)) gpu \(String(describing: s.gpu)) up \(Int(s.uptime))")
    XCTAssertGreaterThan(s.cores.count, 0)
    XCTAssertTrue((0...1).contains(s.cpu))
    XCTAssertGreaterThan(s.memoryUsed, 0)
    XCTAssertLessThan(s.memoryUsed, s.memoryTotal)
    XCTAssertGreaterThan(s.uptime, 0)
    XCTAssertNotNil(volumeSpace("/"))
    XCTAssertNotNil(InUseScanner.footprint(pid: getpid()))
  }
}

final class LoadedModelTests: XCTestCase {
  func testFileCacheSeesAReadFileAndEvictionClearsIt() throws {
    let path = FileManager.default.currentDirectoryPath + "/.test-data/unit/cache-" + UUID().uuidString
    try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    try Data(repeating: 7, count: 8 << 20).write(to: URL(fileURLWithPath: path))
    defer { try? FileManager.default.removeItem(atPath: path) }
    let fd = open(path, O_RDONLY)
    fsync(fd)
    close(fd)
    FileCache.evict(path)
    let cold = try XCTUnwrap(FileCache.resident(path))
    XCTAssertEqual(cold.size, 8 << 20)
    XCTAssertLessThan(cold.cached, 1 << 20)
    _ = try Data(contentsOf: URL(fileURLWithPath: path), options: .uncached).count
    _ = FileManager.default.contents(atPath: path)
    let warm = try XCTUnwrap(FileCache.resident(path))
    XCTAssertGreaterThan(warm.cached, 7 << 20)
    XCTAssertNil(FileCache.resident(path + "-missing"))
  }
  func testRuntimeNamingAndRanking() {
    XCTAssertEqual(RuntimeScanner.displayName(path: "/Users/a/tools/Vidgen Studio.app/Contents/Resources/python/bin/python3", fallback: "python3"), "Vidgen Studio")
    XCTAssertEqual(RuntimeScanner.displayName(path: "/opt/homebrew/bin/python3.12", fallback: "python3.12"), "python3.12")
    let near = ModelRuntime(pid: 1, name: "near", path: "/Users/a/proj/runtime/app/python", footprint: 2 << 30)
    let big = ModelRuntime(pid: 2, name: "big", path: "/opt/x/python", footprint: 30 << 30)
    XCTAssertEqual(RuntimeScanner.ranked([big, near], for: "/Users/a/proj/runtime/models/m.safetensors").map(\.name), ["near", "big"])
    XCTAssertEqual(RuntimeScanner.ranked([near, big], for: "/Volumes/x/m.safetensors").map(\.name), ["big", "near"])
    // A program named after the model family is the likeliest holder.
    let kin = ModelRuntime(pid: 3, name: "Vidgen Studio", path: "/Apps/Vidgen Studio.app/Contents/python", footprint: 1 << 30)
    XCTAssertEqual(RuntimeScanner.ranked([big, near, kin], for: "/Users/a/proj/runtime/models/vidgen-2.5").first?.name, "Vidgen Studio")
    XCTAssertEqual(RuntimeScanner.ranked([kin, big], for: "/Volumes/x/8bit-model").first?.name, "big")
    // A program busy with another family is not blamed for leftover cache.
    XCTAssertFalse(RuntimeScanner.plausible(kin, own: ["vidgen-2.5"], for: "pix-edit-2511"))
    XCTAssertTrue(RuntimeScanner.plausible(big, own: ["pix-edit-2511"], for: "Pix-Edit-Lightning.safetensors"))
    XCTAssertTrue(RuntimeScanner.plausible(big, own: [], for: "pix-edit-2511"))
    XCTAssertTrue(RuntimeScanner.plausible(kin, own: ["other"], for: "vidgen-2.5"))
  }
}

final class GPUUserTests: XCTestCase {
  func testProcessLabels() {
    XCTAssertEqual(SystemSampler.label(path: "/Users/a/t/Vidgen Studio.app/Contents/Resources/python/bin/python3", fallback: "python3"), "Vidgen Studio")
    XCTAssertEqual(SystemSampler.label(path: "/Users/a/proj/.venvs/imgflow/bin/python", fallback: "python"), "imgflow")
    XCTAssertEqual(SystemSampler.label(path: "/opt/homebrew/bin/python3.12", fallback: "python3.12"), "python3.12")
    XCTAssertEqual(SystemSampler.label(path: "/System/Library/WindowServer", fallback: "WindowServer"), "WindowServer")
    XCTAssertNotNil(SystemSampler.launchPath(pid: getpid()))
  }
  func testGPUTimesAreReadable() {
    // The window server always has a client on a Mac with a display session;
    // on a headless test machine the list may be empty, which is also valid.
    for (pid, entry) in SystemSampler.gpuTimes() {
      XCTAssertGreaterThan(pid, 0)
      XCTAssertFalse(entry.name.isEmpty)
    }
  }
}
