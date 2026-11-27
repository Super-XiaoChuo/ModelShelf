import Darwin
import Foundation
import ModelShelfControl

/// Exit codes of the `modelshelf` command.
public enum Exit {
  public static let ok: Int32 = 0
  /// Refused or failed for another reason (see the message).
  public static let failed: Int32 = 1
  /// ModelShelf could not be reached or started.
  public static let unreachable: Int32 = 3
  /// No such model, task or request, or not in a managed folder.
  public static let notFound: Int32 = 4
  /// The user has to act: access is off or too low, the user said no, the
  /// task waits for a decision, another location, a name conflict, no space.
  public static let needsUser: Int32 = 5
  /// Try again shortly: still reading the folders, another task, offline.
  public static let later: Int32 = 6
  /// Still moving when the wait ended; wait again.
  public static let stillRunning: Int32 = 7
  public static let usage: Int32 = 64
  /// Of two outcomes, the one the caller must deal with first.
  public static func worst(_ a: Int32, _ b: Int32) -> Int32 {
    let order: [Int32] = [usage, unreachable, needsUser, notFound, failed, later, stillRunning, ok]
    return (order.firstIndex(of: a) ?? 0) <= (order.firstIndex(of: b) ?? 0) ? a : b
  }
  public static func code(for code: String?) -> Int32 {
    switch code {
    case ControlCode.alreadyThere: return ok
    case ControlCode.notFound, ControlCode.notManaged, ControlCode.ambiguous, ControlCode.pathMissing: return notFound
    case ControlCode.disabled, ControlCode.forbidden, ControlCode.denied, ControlCode.needsUser,
      ControlCode.otherLocation, ControlCode.conflict, ControlCode.noSpace, ControlCode.inUse,
      ControlCode.notMovable:
      return needsUser
    case ControlCode.notReady, ControlCode.busy, ControlCode.offline: return later
    case ControlCode.pendingConfirmation: return stillRunning
    default: return failed
    }
  }
}

struct LaunchError: Error, LocalizedError {
  var errorDescription: String?
}

/// Sends requests to the app, starting it in the background once if it is
/// not running (never while waiting: a user who quits the app means it).
final class Connection {
  let state: String
  let client: String
  let cwd: String
  var mayLaunch: Bool
  private var launched = false
  /// Tools called at the same time start the app once.
  private static let launching = NSLock()
  init(state: String, client: String, cwd: String, mayLaunch: Bool) {
    self.state = state
    self.client = client
    self.cwd = cwd
    self.mayLaunch = mayLaunch
  }
  func send(_ request: ControlRequest, timeout: Double = 40) throws -> ControlReply {
    var request = request
    request.client = request.client ?? client
    request.cwd = request.cwd ?? cwd
    do {
      return try ControlClient.send(request, state: state, timeout: timeout)
    } catch ControlError.unreachable(let path) {
      guard mayLaunch, !launched else { throw ControlError.unreachable(path) }
      launched = true
      Self.launching.lock()
      defer { Self.launching.unlock() }
      if !ControlClient.reachable(state: state) {
        try Launcher.launch(state: state)
        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline, !ControlClient.reachable(state: state) { usleep(250_000) }
      }
      return try ControlClient.send(request, state: state, timeout: timeout)
    }
  }
}

enum Launcher {
  /// This program, links resolved.
  static func executable() -> String? {
    var size = UInt32(PATH_MAX)
    var buffer = [CChar](repeating: 0, count: Int(size))
    guard _NSGetExecutablePath(&buffer, &size) == 0 else { return nil }
    var resolved = [CChar](repeating: 0, count: Int(PATH_MAX))
    guard realpath(buffer, &resolved) != nil else { return String(cString: buffer) }
    return String(cString: resolved)
  }
  /// The app that holds this command; else the one that wrote the index;
  /// else the usual places.
  static func appBundle(state: String) -> String? {
    if let exe = executable(), let range = exe.range(of: ".app/Contents/Helpers/") {
      return String(exe[..<range.lowerBound]) + ".app"
    }
    if let data = FileManager.default.contents(atPath: ControlPaths.index(state: state)),
      let index = try? ControlJSON.decoder().decode(AIIndex.self, from: data), let app = index.app,
      FileManager.default.fileExists(atPath: app)
    {
      return app
    }
    for candidate in ["/Applications/ModelShelf.app", NSHomeDirectory() + "/Applications/ModelShelf.app"]
    where FileManager.default.fileExists(atPath: candidate) {
      return candidate
    }
    return nil
  }
  static func launch(state: String) throws {
    guard FileManager.default.fileExists(atPath: (state as NSString).appendingPathComponent("config.json")) else {
      throw LaunchError(errorDescription: T(
        "ModelShelf 还没有设置过（\(state) 里没有 config.json）。请用户先打开 ModelShelf 选择 Mac 和 NAS 的文件夹。",
        "ModelShelf has not been set up (no config.json in \(state)). Ask the user to open ModelShelf and choose the Mac and NAS folders first."))
    }
    guard let app = appBundle(state: state) else {
      throw LaunchError(errorDescription: T("没有找到 ModelShelf.app。", "ModelShelf.app was not found."))
    }
    var arguments = ["-g", "-a", app, "--args", "--background"]
    let standard = (state as NSString).standardizingPath
    if standard != (ControlPaths.defaultState as NSString).standardizingPath {
      // Another settings folder is another instance, even when the app is
      // already running with the usual one.
      arguments.insert("-n", at: 0)
      arguments += ["--state", standard]
    }
    let open = Process()
    open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    open.arguments = arguments
    // Nothing may reach stdout: in MCP mode it carries the protocol.
    open.standardOutput = FileHandle.nullDevice
    open.standardError = FileHandle.nullDevice
    open.standardInput = FileHandle.nullDevice
    try open.run()
    open.waitUntilExit()
    guard open.terminationStatus == 0 else {
      throw LaunchError(errorDescription: T("启动 ModelShelf 失败（\(app)）。", "Could not start ModelShelf (\(app))."))
    }
  }
}
