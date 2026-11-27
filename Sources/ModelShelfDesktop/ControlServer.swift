import Darwin
import Foundation
import ModelShelfControl
import ModelShelfCore

/// Listens on the control socket of one settings folder. Each connection
/// carries one request line and gets one reply line. Only processes of the
/// current user may connect: the socket file is 0600 and every peer's user id
/// is checked. The handler runs on the main queue and may answer later.
public final class ControlServer {
  public typealias Handler = (ControlRequest, @escaping (ControlReply) -> Void) -> Void
  public let path: String
  private let handler: Handler
  private var source: DispatchSourceRead?
  private let acceptQueue = DispatchQueue(label: "modelshelf.control.accept")
  private let connections = DispatchQueue(label: "modelshelf.control.connection", attributes: .concurrent)
  private let slots = DispatchSemaphore(value: 8)
  /// The socket file this server made, so stopping never removes a newer
  /// instance's socket.
  private var bound: (dev: dev_t, ino: ino_t)?
  /// How long a request may wait for its answer (requests wait at most
  /// about 20 seconds for the first scan).
  public var answerTimeout: Double = 60
  public init(state: String, handler: @escaping Handler) {
    path = ControlPaths.socket(state: state)
    self.handler = handler
  }
  public func start() throws {
    LineIO.ignoreBrokenPipes()
    var existing = stat()
    if lstat(path, &existing) == 0 {
      // Only a socket left behind by an earlier run is replaced; anything
      // else at that name (a file, a link) is not ours to remove.
      guard existing.st_mode & S_IFMT == S_IFSOCK else {
        throw ShelfError.message("控制接口的路径已被别的文件占用：\(path)")
      }
      if let fd = try LineIO.connect(path) {
        close(fd)
        throw ShelfError.message("另一个 ModelShelf 正在使用控制接口：\(path)")
      }
      unlink(path)
    }
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { throw ShelfError.posix("创建控制接口", errno) }
    var addr = try LineIO.address(path)
    let bound = withUnsafePointer(to: &addr) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
      }
    }
    guard bound == 0 else {
      let code = errno
      close(fd)
      throw ShelfError.posix("绑定控制接口 \(path)", code)
    }
    // Connecting needs write permission on the socket file.
    chmod(path, 0o600)
    var made = stat()
    if lstat(path, &made) == 0 { self.bound = (made.st_dev, made.st_ino) }
    guard listen(fd, 16) == 0, fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else {
      let code = errno
      close(fd)
      unlink(path)
      throw ShelfError.posix("监听控制接口", code)
    }
    let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: acceptQueue)
    source.setEventHandler { [weak self] in self?.acceptPending(fd) }
    source.setCancelHandler { close(fd) }
    self.source = source
    source.resume()
  }
  public func stop() {
    source?.cancel()
    source = nil
    // Remove the name only if it is still the socket this server made.
    var existing = stat()
    if let bound, lstat(path, &existing) == 0, existing.st_mode & S_IFMT == S_IFSOCK,
      existing.st_dev == bound.dev, existing.st_ino == bound.ino
    {
      unlink(path)
    }
    bound = nil
  }
  deinit { stop() }
  private func acceptPending(_ listener: Int32) {
    while true {
      let client = accept(listener, nil, nil)
      guard client >= 0 else {
        // Out of file descriptors: the connection stays pending and the
        // source would fire again at once; give it a moment.
        if errno == EMFILE || errno == ENFILE { usleep(100_000) }
        return
      }
      var uid: uid_t = 0, gid: gid_t = 0
      LineIO.noSignalOnClose(client)
      guard getpeereid(client, &uid, &gid) == 0, uid == getuid() else {
        close(client)
        continue
      }
      // Accepted sockets inherit O_NONBLOCK from the listener; requests are
      // read with a timeout instead.
      _ = fcntl(client, F_SETFL, 0)
      guard slots.wait(timeout: .now()) == .success else {
        respond(client, .failure(ControlCode.busy, "ModelShelf 正在处理太多请求，请稍后再试。"))
        close(client)
        continue
      }
      connections.async {
        self.serve(client)
        close(client)
        self.slots.signal()
      }
    }
  }
  private func serve(_ fd: Int32) {
    LineIO.setTimeout(fd, seconds: 5)
    let request: ControlRequest
    do {
      let line = try LineIO.readLine(fd, limit: 64 * 1024)
      // A client that only checked whether the app is there.
      guard !line.isEmpty else { return }
      request = try ControlJSON.decoder().decode(ControlRequest.self, from: line)
    } catch {
      respond(fd, .failure(ControlCode.badRequest, "请求无法解析：\(error.localizedDescription)"))
      return
    }
    guard request.v == controlProtocolVersion else {
      respond(fd, .failure(ControlCode.badRequest, "协议版本不一致：请求 \(request.v)，应用 \(controlProtocolVersion)。请更新 ModelShelf 或命令行工具。"))
      return
    }
    let lock = NSLock()
    var answer: ControlReply?
    let done = DispatchSemaphore(value: 0)
    let handler = self.handler
    DispatchQueue.main.async {
      handler(request) { reply in
        lock.lock()
        let first = answer == nil
        if first { answer = reply }
        lock.unlock()
        if first { done.signal() }
      }
    }
    let waited = done.wait(timeout: .now() + answerTimeout)
    lock.lock()
    let reply = answer
    lock.unlock()
    respond(fd, waited == .success ? reply! : .failure(ControlCode.internalError, "ModelShelf 没有及时回复。"))
  }
  private func respond(_ fd: Int32, _ reply: ControlReply) {
    guard var data = try? ControlJSON.encoder().encode(reply) else { return }
    data.append(0x0A)
    try? LineIO.writeAll(fd, data)
  }
}
