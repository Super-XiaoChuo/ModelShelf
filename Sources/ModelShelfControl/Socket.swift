import CryptoKit
import Darwin
import Foundation

/// The language of messages from this module: the app sets it from its own
/// setting; the command reads the app's setting.
public enum ControlLanguage {
  public static var english = false
  /// The language chosen in ModelShelf, else the system language.
  public static func loadFromApp() {
    let chosen = UserDefaults(suiteName: ControlPaths.bundleID)?.string(forKey: "language")
    english = (chosen ?? ((Locale.preferredLanguages.first ?? "zh").hasPrefix("zh") ? "zh" : "en")) == "en"
  }
}
/// The text for the current language.
public func T(_ zh: @autoclosure () -> String, _ en: @autoclosure () -> String) -> String {
  ControlLanguage.english ? en() : zh()
}

public enum ControlError: Error, LocalizedError, Equatable {
  /// Nothing listens: the app is not running, or runs with another settings folder.
  case unreachable(String)
  /// The connection was refused by a sandbox (for example Claude Code's Bash sandbox).
  case blocked(String)
  /// Something that is not this user's process listens there.
  case wrongOwner(String)
  case io(String)
  case malformed(String)
  public var errorDescription: String? {
    switch self {
    case .unreachable(let path):
      return T("连不上 ModelShelf（\(path)）：应用没有在运行。", "Cannot reach ModelShelf (\(path)): the app is not running.")
    case .blocked(let path):
      return T(
        "沙箱不允许连接 ModelShelf（\(path)）。在 Claude Code 里请改用 ModelShelf 的 MCP 工具，或在 sandbox.network.allowUnixSockets 里加上这个路径。",
        "A sandbox does not allow connecting to ModelShelf (\(path)). In Claude Code use the ModelShelf MCP tools, or add this path to sandbox.network.allowUnixSockets.")
    case .wrongOwner(let path):
      return T("\(path) 不属于当前用户，没有连接。", "\(path) does not belong to the current user; not connecting.")
    case .io(let text): return T("和 ModelShelf 通信失败：\(text)", "Talking to ModelShelf failed: \(text)")
    case .malformed(let text): return T("ModelShelf 的回复无法解析：\(text)", "ModelShelf sent a reply that cannot be read: \(text)")
    }
  }
}

public enum ControlPaths {
  public static let bundleID = "local.modelshelf.app"
  public static var defaultState: String {
    NSHomeDirectory() + "/Library/Application Support/ModelShelf"
  }
  /// The per-user temporary folder from the system, not $TMPDIR: tools such
  /// as sandboxed shells may point $TMPDIR somewhere else.
  public static var userTemporary: String {
    var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
    if confstr(_CS_DARWIN_USER_TEMP_DIR, &buffer, buffer.count) > 0 {
      return String(cString: buffer)
    }
    return NSTemporaryDirectory()
  }
  /// `<state>/control.sock`, or a name in the per-user temporary folder when
  /// that path is too long for a Unix socket address (104 bytes).
  public static func socket(state: String) -> String {
    let standard = (state as NSString).standardizingPath
    let direct = (standard as NSString).appendingPathComponent("control.sock")
    if direct.utf8.count <= 100 { return direct }
    let digest = SHA256.hash(data: Data(standard.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    return (userTemporary as NSString).appendingPathComponent("modelshelf-\(digest).sock")
  }
  /// The small summary the app keeps for the Claude Code hook.
  public static func index(state: String) -> String {
    ((state as NSString).standardizingPath as NSString).appendingPathComponent("ai-index.json")
  }
}

/// Reading and writing one line of JSON on a socket.
public enum LineIO {
  /// A closed connection must not end the process: writes report EPIPE.
  public static func ignoreBrokenPipes() { signal(SIGPIPE, SIG_IGN) }
  public static func noSignalOnClose(_ fd: Int32) {
    var on: Int32 = 1
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
  }
  public static func writeAll(_ fd: Int32, _ data: Data) throws {
    try data.withUnsafeBytes { raw in
      guard let base = raw.baseAddress else { return }
      var offset = 0
      while offset < raw.count {
        // send() with SO_NOSIGPIPE set on every socket: a peer that went away
        // is an error here, never a signal that ends the process.
        let n = Darwin.send(fd, base.advanced(by: offset), raw.count - offset, 0)
        if n < 0 && errno == EINTR { continue }
        guard n > 0 else { throw ControlError.io(String(cString: strerror(errno))) }
        offset += n
      }
    }
  }
  /// Up to the first newline (not included) or the end of the stream.
  public static func readLine(_ fd: Int32, limit: Int) throws -> Data {
    var result = Data()
    var buffer = [UInt8](repeating: 0, count: 64 * 1024)
    while true {
      let n = Darwin.read(fd, &buffer, buffer.count)
      if n < 0 && errno == EINTR { continue }
      if n < 0 {
        throw ControlError.io(errno == EAGAIN || errno == EWOULDBLOCK ? T("等待回复超时", "timed out waiting for the reply") : String(cString: strerror(errno)))
      }
      if n == 0 { return result }
      if let newline = buffer[0..<n].firstIndex(of: 0x0A) {
        result.append(contentsOf: buffer[0..<newline])
        return result
      }
      result.append(contentsOf: buffer[0..<n])
      guard result.count <= limit else { throw ControlError.io(T("消息过长", "message too long")) }
    }
  }
  public static func setTimeout(_ fd: Int32, seconds: Double) {
    var tv = timeval(tv_sec: Int(seconds), tv_usec: Int32((seconds - Double(Int(seconds))) * 1_000_000))
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
  }
  public static func address(_ path: String) throws -> sockaddr_un {
    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    let bytes = Array(path.utf8)
    guard bytes.count < MemoryLayout.size(ofValue: addr.sun_path) else { throw ControlError.io(T("socket 路径过长：\(path)", "socket path too long: \(path)")) }
    withUnsafeMutableBytes(of: &addr.sun_path) { raw in
      raw.copyBytes(from: bytes)
      raw[bytes.count] = 0
    }
    addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
    return addr
  }
  /// A connected socket, or nil when nothing listens there. Throws `blocked`
  /// when a sandbox refuses the connection.
  public static func connect(_ path: String) throws -> Int32? {
    let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else {
      if errno == EPERM || errno == EACCES { throw ControlError.blocked(path) }
      throw ControlError.io(String(cString: strerror(errno)))
    }
    var addr = try address(path)
    let result = withUnsafePointer(to: &addr) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
      }
    }
    if result != 0 {
      let code = errno
      close(fd)
      // EACCES on an existing socket file of ours means a sandbox said no;
      // a missing file or a dead socket means nothing listens.
      if code == EPERM || (code == EACCES && FileManager.default.fileExists(atPath: path)) {
        throw ControlError.blocked(path)
      }
      return nil
    }
    noSignalOnClose(fd)
    return fd
  }
}

public enum ControlClient {
  /// Sends one request and waits for the reply.
  public static func send(_ request: ControlRequest, state: String, timeout: Double = 30) throws -> ControlReply {
    let path = ControlPaths.socket(state: state)
    guard let fd = try LineIO.connect(path) else { throw ControlError.unreachable(path) }
    defer { close(fd) }
    // Only talk to the app of this user.
    var uid: uid_t = 0, gid: gid_t = 0
    guard getpeereid(fd, &uid, &gid) == 0, uid == getuid() else { throw ControlError.wrongOwner(path) }
    LineIO.setTimeout(fd, seconds: timeout)
    var data = try ControlJSON.encoder().encode(request)
    data.append(0x0A)
    try LineIO.writeAll(fd, data)
    let line = try LineIO.readLine(fd, limit: 64 * 1024 * 1024)
    guard !line.isEmpty else { throw ControlError.io(T("ModelShelf 没有回复", "ModelShelf did not reply")) }
    do { return try ControlJSON.decoder().decode(ControlReply.self, from: line) } catch {
      throw ControlError.malformed(String(describing: error))
    }
  }
  /// Whether the app answers on this settings folder right now.
  public static func reachable(state: String) -> Bool {
    guard let fd = try? LineIO.connect(ControlPaths.socket(state: state)) else { return false }
    close(fd)
    return true
  }
}
