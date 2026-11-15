import CryptoKit
import Darwin
import Foundation

/// Reads a regular file ahead of its consumer into a small pool of buffers,
/// so one chunk can be hashed and written while the next ones are already
/// being read. Two readers fetch consecutive chunks at the same time: on a
/// mounted SMB share that measured about 30% faster than one sequential
/// reader. Chunks are delivered strictly in file order.
final class ReadAhead {
  static let chunkSize = 4 * 1024 * 1024
  private let fd: Int32, chunk: Int, operation: String
  private var all = [UnsafeMutableRawPointer](), free = [UnsafeMutableRawPointer]()
  private var ready = [Int: (UnsafeMutableRawPointer, Int)]()
  private var nextClaim = 0, nextDeliver = 0, endIndex = Int.max
  private var failure: Int32 = 0, stopped = false, active = 0
  private let cond = NSCondition()

  init(
    fd: Int32, operation: String, chunk: Int = ReadAhead.chunkSize, depth: Int = 4,
    readers: Int = 2
  ) {
    self.fd = fd
    self.chunk = chunk
    self.operation = operation
    for _ in 0..<depth {
      all.append(UnsafeMutableRawPointer.allocate(byteCount: chunk, alignment: 16384))
    }
    free = all
    active = readers
    for _ in 0..<readers {
      let thread = Thread { [self] in self.loop() }
      thread.qualityOfService = .userInitiated
      thread.start()
    }
  }
  private func loop() {
    cond.lock()
    while true {
      while free.isEmpty && !stopped && nextClaim < endIndex { cond.wait() }
      if stopped || nextClaim >= endIndex { break }
      let index = nextClaim
      nextClaim += 1
      let buffer = free.removeLast()
      cond.unlock()
      // Fill the chunk: a short read is only the end of the file when the
      // next read at that offset returns nothing.
      var n = 0, code: Int32 = 0
      while n < chunk {
        let got = pread(fd, buffer.advanced(by: n), chunk - n, off_t(index) * off_t(chunk) + off_t(n))
        if got < 0 {
          if errno == EINTR { continue }
          code = errno
          n = -1
          break
        }
        if got == 0 { break }
        n += got
      }
      cond.lock()
      if n > 0 {
        ready[index] = (buffer, n)
        // A short chunk is the last one.
        if n < chunk { endIndex = min(endIndex, index + 1) }
      } else {
        free.append(buffer)
        if n < 0, index < endIndex { failure = code }
        endIndex = min(endIndex, index)
      }
      cond.broadcast()
    }
    active -= 1
    cond.broadcast()
    cond.unlock()
  }
  /// The next chunk in file order, or nil at end of file. Give the buffer
  /// back with `recycle` once it is no longer referenced.
  func next() throws -> (UnsafeMutableRawPointer, Int)? {
    cond.lock()
    defer { cond.unlock() }
    while ready[nextDeliver] == nil && nextDeliver < endIndex { cond.wait() }
    if let item = ready.removeValue(forKey: nextDeliver) {
      // Beyond a short chunk nothing may follow; a later chunk that still
      // returned data means the file changed while it was read.
      if item.1 < chunk, ready.keys.contains(where: { $0 > nextDeliver }) {
        throw ShelfError.message("\(operation)：读取期间文件长度变化")
      }
      nextDeliver += 1
      return item
    }
    if failure != 0 { throw ShelfError.posix(operation, failure) }
    return nil
  }
  func recycle(_ buffer: UnsafeMutableRawPointer) {
    cond.lock()
    free.append(buffer)
    cond.broadcast()
    cond.unlock()
  }
  /// Stops the readers and waits for them, so the descriptor can be closed.
  /// Every buffer handed out by `next` must no longer be in use.
  func close() {
    cond.lock()
    stopped = true
    cond.broadcast()
    while active > 0 { cond.wait() }
    cond.unlock()
    all.forEach { $0.deallocate() }
    all = []
  }
}

/// SHA-256 state shared with a serial queue so hashing a chunk can overlap
/// with writing the same chunk.
final class HashStream {
  private var hasher = SHA256()
  private let queue = DispatchQueue(label: "modelshelf.hash", qos: .userInitiated)
  private let group = DispatchGroup()
  /// Starts hashing; the bytes must stay valid until `wait()` returns.
  func update(_ bytes: UnsafeRawBufferPointer) {
    group.enter()
    queue.async {
      self.hasher.update(bufferPointer: bytes)
      self.group.leave()
    }
  }
  func wait() { group.wait() }
  func finish() -> String {
    group.wait()
    return hasher.finalize().map { String(format: "%02x", $0) }.joined()
  }
}
