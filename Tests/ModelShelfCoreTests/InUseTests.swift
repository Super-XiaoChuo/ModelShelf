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
  func testScanIsFast() throws {
    let (path, key) = try makeFile()
    defer { unlink(path) }
    let start = Date()
    _ = InUseScanner.scan([key])
    let seconds = Date().timeIntervalSince(start)
    print("in-use scan of all processes: \(String(format: "%.3f", seconds)) s")
    XCTAssertLessThan(seconds, 3)
  }
}
