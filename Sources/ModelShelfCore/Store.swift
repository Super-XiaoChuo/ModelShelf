import Darwin
import Foundation

public final class JournalStore {
  public let path: String
  private let lock = NSRecursiveLock()
  public var beforeSave: ((TransferJob) throws -> Void)?
  public init(path: String) throws {
    self.path = path
    try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(
      atPath: join(path, "jobs"), withIntermediateDirectories: true)
  }
  public func save<T: Encodable>(_ value: T, name: String) throws {
    lock.lock()
    defer { lock.unlock() }
    guard relativeSafe(name) else { throw ShelfError.message("应用记录路径无效") }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    encoder.dateEncodingStrategy = .iso8601
    let data = try encoder.encode(value)
    let root = try SafeRoot(path: path)
    let tmp = ".save-" + UUID().uuidString
    try root.write(tmp, data: data)
    // Atomic replacement is only for application-owned journals, never for a model target.
    let result = tmp.withCString { a in name.withCString { b in renameat(root.fd, a, root.fd, b) } }
    if result != 0 { throw ShelfError.posix("持久化 \(name)", errno) }
    // Job records are in jobs/, whose directory entry must also be durable.
    if !parentPath(name).isEmpty {
      let parent = try SafeRoot(path: join(path, parentPath(name)))
      if fsync(parent.fd) != 0 { throw ShelfError.posix("同步记录父目录", errno) }
    }
    if fsync(root.fd) != 0 { throw ShelfError.posix("同步任务目录", errno) }
  }
  public func read<T: Decodable>(_ type: T.Type, name: String) throws -> T {
    lock.lock()
    defer { lock.unlock() }
    let d = JSONDecoder()
    d.dateDecodingStrategy = .iso8601
    return try d.decode(type, from: SafeRoot(path: path).read(name, limit: 128 * 1024 * 1024))
  }
  public func saveJob(_ job: TransferJob) throws {
    try beforeSave?(job)
    try save(job, name: "jobs/\(job.id).json")
  }
  /// Removes the saved record of one task.
  public func deleteJob(id: String) throws {
    try SafeRoot(path: path).unlink("jobs/\(id).json")
  }
  public func jobs() throws -> [TransferJob] {
    let fs = try SafeRoot(path: path)
    return try fs.names("jobs").filter { $0.hasSuffix(".json") }.map {
      try read(TransferJob.self, name: "jobs/" + $0)
    }.sorted { $0.created < $1.created }
  }
  public func loadConfig() throws -> Configuration {
    let fs = try SafeRoot(path: path)
    return try fs.exists("config.json")
      ? read(Configuration.self, name: "config.json") : Configuration()
  }
  public func saveConfig(_ config: Configuration) throws { try save(config, name: "config.json") }
}
public final class TaskControl {
  private let lock = NSLock()
  private var value = ""
  public init() {}
  public func pause() {
    lock.lock()
    value = "pause"
    lock.unlock()
  }
  public func cancel() {
    lock.lock()
    value = "cancel"
    lock.unlock()
  }
  public func reset() {
    lock.lock()
    value = ""
    lock.unlock()
  }
  public var request: String {
    lock.lock()
    defer { lock.unlock() }
    return value
  }
  public func check() throws {
    switch request {
    case "pause": throw ShelfError.paused
    case "cancel": throw ShelfError.cancelled
    default: break
    }
  }
}
