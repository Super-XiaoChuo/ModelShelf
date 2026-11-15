import CryptoKit
import Darwin
import Foundation
import XCTest

@testable import ModelShelfCore

// Only project-local APFS fixtures. Directory renames simulate an unavailable
// or replaced mount path; no SMB server, mounted share, system Trash or user
// model is accessed. Every successful recovery stops before publication, so
// source cleanup is never entered. Fixtures are retained for inspection.
final class InterruptedMemberRecoveryTests: XCTestCase {
  private var base = ""
  private var local: LibraryRoot!
  private var remote: LibraryRoot!
  private var store: JournalStore!
  private let first = "00-config.json"
  private let second = "10-weights.bin"
  private let third = "20-tokenizer.json"
  private let blockSize = 4 * 1024 * 1024

  override func setUpWithError() throws {
    base = FileManager.default.currentDirectoryPath
      + "/.test-data/resume-v015/a15-" + UUID().uuidString
    for name in ["source", "destination", "state"] {
      try FileManager.default.createDirectory(
        atPath: join(base, name), withIntermediateDirectories: true)
    }
    local = try LibraryRoot.capture(join(base, "source"))
    remote = try LibraryRoot.capture(join(base, "destination"))
    store = try JournalStore(path: join(base, "state"))
  }

  // Deliberately no teardown deletion: the bounded synthetic roots, original
  // contents, competing paths and journals remain available as evidence.
  private func makeJob() throws -> TransferJob {
    let fs = try local.openVerified()
    try fs.mkdir("Model/empty")
    try fs.write("Model/" + first, data: Data("{\"synthetic\":true}".utf8))
    var weights = Data(repeating: 0x41, count: blockSize)
    weights.append(Data(repeating: 0x97, count: 128 * 1024))
    try fs.write("Model/" + second, data: weights)
    try fs.write("Model/" + third, data: Data("{\"tokenizer\":\"synthetic\"}".utf8))
    let package = try XCTUnwrap(Scanner.scan(local).first { $0.name == "Model" })
    XCTAssertEqual(package.members.map(\.relative), [first, second, third])
    XCTAssertTrue(package.issues.isEmpty)
    let job = TransferJob(source: local, destination: remote, package: package)
    try store.saveJob(job)
    return job
  }

  private func hashes(_ root: String) throws -> [String: String] {
    let fs = try SafeRoot(path: root)
    var result: [String: String] = [:]
    func walk(_ relative: String) throws {
      for name in try fs.names(relative) {
        let path = join(relative, name)
        if try fs.stamp(path).directory {
          try walk(path)
        } else {
          // Independent of the production SafeRoot.hash implementation.
          let data = try Data(contentsOf: URL(fileURLWithPath: join(root, path)))
          result[path] = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        }
      }
    }
    try walk("")
    return result
  }

  private func partialPath(_ job: TransferJob) -> String {
    join(job.payload, second) + ".modelshelf-part-" + job.id
  }

  private func interruptSecondMember(
    _ job: TransferJob, action: (() throws -> Void)? = nil
  ) throws -> TransferJob {
    let engine = TransferEngine(store: store)
    var interrupted = false
    engine.hook = { event, current in
      if event == .beforePublish || event == .beforeCleanup {
        throw ShelfError.message("SYNTHETIC guard: this phase must never be reached")
      }
      if event == .copyChunk, current.hashes[self.first] != nil,
        current.hashes[self.second] == nil, !interrupted
      {
        interrupted = true
        XCTAssertEqual(
          current.completedBytes,
          job.package.members[0].stamp.size + UInt64(self.blockSize))
        if let action {
          // Let the next actual checkpoint observe the changed root identity.
          try action()
        } else {
          throw ShelfError.posix("SIMULATED disconnected during second member", ENOTCONN)
        }
      }
    }
    let stopped = engine.run(job)
    XCTAssertTrue(interrupted)
    XCTAssertEqual(stopped.state, .failed, stopped.error ?? "")
    XCTAssertNotNil(stopped.hashes[first])
    XCTAssertNil(stopped.hashes[second])
    XCTAssertEqual(stopped.currentMember, second)
    XCTAssertEqual(stopped.currentMemberBytes, UInt64(blockSize))
    XCTAssertFalse(stopped.published)
    XCTAssertTrue(stopped.cleaned.isEmpty)
    XCTAssertEqual(try XCTUnwrap(store.jobs().last).id, job.id)
    return stopped
  }

  private func recoverBeforePublish(
    _ job: TransferJob, expected: [String: String], expectedReused: [String]
  ) throws -> TransferJob {
    let engine = TransferEngine(store: store)
    var copying = [UInt64]()
    var firstReuseObserved = false
    var readyForPublication = false
    engine.progress = { current in
      if current.reused.contains(self.first) { firstReuseObserved = true }
    }
    engine.hook = { event, current in
      if event == .copyChunk { copying.append(current.completedBytes) }
      if event == .beforeCleanup {
        XCTFail("This fixture must never enter source cleanup")
        throw ShelfError.paused
      }
      if event == .beforePublish {
        // Production full target verification has finished. Retain both the
        // complete staging payload and the complete source without publishing.
        readyForPublication = true
        XCTAssertEqual(try self.hashes(join(self.remote.path, current.payload)), expected)
        XCTAssertEqual(try self.hashes(join(self.local.path, "Model")), expected)
        throw ShelfError.paused
      }
    }
    let recovered = engine.run(job)
    XCTAssertTrue(readyForPublication, recovered.error ?? "")
    XCTAssertEqual(recovered.state, .paused)
    XCTAssertFalse(recovered.published)
    XCTAssertTrue(recovered.cleaned.isEmpty)
    XCTAssertEqual(recovered.reused, expectedReused)
    XCTAssertEqual(firstReuseObserved, expectedReused.contains(first))
    let firstSize = job.package.members[0].stamp.size
    // A fresh 4MiB second-member block must be written even though a 4MiB
    // partial file existed. Merely appending the tail fails this observation.
    XCTAssertTrue(copying.contains(firstSize + UInt64(blockSize)))
    XCTAssertTrue(copying.contains(firstSize + job.package.members[1].stamp.size))
    XCTAssertEqual(recovered.completedBytes, recovered.package.size)
    XCTAssertNil(recovered.currentMember)
    XCTAssertNil(recovered.currentMemberBytes)
    let fs = try remote.openVerified()
    XCTAssertFalse(try fs.exists(recovered.targetName))
    XCTAssertFalse(try fs.exists(partialPath(recovered)))
    XCTAssertTrue(try fs.names(join(recovered.payload, "empty")).isEmpty)
    XCTAssertEqual(try hashes(join(local.path, "Model")), expected)
    XCTAssertEqual(try hashes(join(remote.path, recovered.payload)), expected)
    return recovered
  }

  func testA15_SimulatedDisconnectReusesRehashedFirstAndRestartsSecondFromZero() throws {
    let input = try makeJob()
    let expected = try hashes(join(local.path, "Model"))
    let stopped = try interruptSecondMember(input)
    let fs = try remote.openVerified()
    let firstIdentity = try fs.stamp(join(stopped.payload, first))
    XCTAssertEqual(try fs.stamp(partialPath(stopped)).size, UInt64(blockSize))
    XCTAssertEqual(try hashes(join(local.path, "Model")), expected)
    // Deliberately corrupt only generated partial bytes. Correct recovery must
    // discard that owned partial and stream the whole second member anew.
    try fs.write(partialPath(stopped), data: Data(repeating: 0xD3, count: blockSize), exclusive: false)
    var untrustedProgress = stopped
    untrustedProgress.currentMember = "untrusted-nonmember.bin"
    untrustedProgress.currentMemberBytes = UInt64.max
    untrustedProgress.completedBytes = UInt64.max
    try store.saveJob(untrustedProgress)
    // Persisted display counters cannot skip hashing or authorize a byte seek.
    let loaded = try XCTUnwrap(store.jobs().last)
    XCTAssertEqual(loaded.currentMemberBytes, UInt64.max)
    XCTAssertEqual(loaded.completedBytes, UInt64.max)
    let recovered = try recoverBeforePublish(loaded, expected: expected, expectedReused: [first])
    XCTAssertTrue(firstIdentity.sameIdentity(try fs.stamp(join(recovered.payload, first))))
  }

  func testA15_LegacyJournalWithoutDisplayProgressFieldsStillDecodes() throws {
    let before = try hashes(base)
    // Codec-only legacy fixture: no model files or journals are written.
    let package = ModelPackage(id: "synthetic-codec-package", rootID: local.id,
      spec: PackageSpec(name: "Synthetic codec-only package", paths: ["Model"], directory: true),
      kind: "ordinary", members: [], directories: [], issues: [])
    var input = TransferJob(source: local, destination: remote, package: package)
    input.state = .failed
    input.currentMember = second
    input.currentMemberBytes = UInt64(blockSize)
    input.completedBytes = 17
    input.hashes = [first: String(repeating: "a", count: 64)]
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    var fields = try XCTUnwrap(
      JSONSerialization.jsonObject(with: encoder.encode(input)) as? [String: Any])
    XCTAssertNotNil(fields.removeValue(forKey: "currentMember"))
    XCTAssertNotNil(fields.removeValue(forKey: "currentMemberBytes"))
    let legacy = try JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys])
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let decoded = try decoder.decode(TransferJob.self, from: legacy)
    XCTAssertEqual(decoded.id, input.id)
    XCTAssertEqual(decoded.source, input.source)
    XCTAssertEqual(decoded.destination, input.destination)
    XCTAssertEqual(decoded.hashes, input.hashes)
    XCTAssertEqual(decoded.completedBytes, input.completedBytes)
    XCTAssertEqual(decoded.state, .failed)
    XCTAssertNil(decoded.currentMember)
    XCTAssertNil(decoded.currentMemberBytes)
    XCTAssertNil(decoded.memberProgressDescription)
    XCTAssertEqual(try hashes(base), before)
  }

  func testA15_ModifiedCompletedTargetIsRehashedBeforeAnyReuse() throws {
    let input = try makeJob()
    let expected = try hashes(join(local.path, "Model"))
    let stopped = try interruptSecondMember(input)
    let fs = try remote.openVerified()
    // Equal-length corruption defeats a size-only reuse policy. Source bytes
    // remain untouched and must be copied again after the rehash mismatch.
    try fs.write(join(stopped.payload, first),
      data: Data(repeating: 0xD3, count: Int(input.package.members[0].stamp.size)), exclusive: false)
    _ = try recoverBeforePublish(stopped, expected: expected, expectedReused: [])
  }

  private func replacementDuringSecondMember(source: Bool) throws {
    let input = try makeJob()
    let expected = try hashes(join(local.path, "Model"))
    let selected = source ? local! : remote!
    let hidden = join(base, source ? "original-source-retained" : "original-destination-retained")
    var replacementBefore: [String: String] = [:]
    let stopped = try interruptSecondMember(input) {
      try FileManager.default.moveItem(atPath: selected.path, toPath: hidden)
      try FileManager.default.createDirectory(atPath: selected.path, withIntermediateDirectories: false)
      let replacement = try SafeRoot(path: selected.path)
      try replacement.write("sentinel.txt", data: Data("unrelated local replacement; must remain unchanged".utf8))
      replacementBefore = try self.hashes(selected.path)
    }
    XCTAssertTrue(stopped.error?.contains("身份已变化") == true, stopped.error ?? "")
    let actualDestination = source ? remote.path : hidden
    let actualSource = source ? hidden : local.path
    let dest = try SafeRoot(path: actualDestination)
    XCTAssertEqual(try dest.stamp(partialPath(stopped)).size, UInt64(blockSize),
      "Root invalidation must be detected before writing another second-member block")
    XCTAssertEqual(try hashes(join(actualSource, "Model")), expected)
    XCTAssertEqual(try hashes(selected.path), replacementBefore)
    let partialBefore = try hashes(actualDestination)
    let retry = TransferEngine(store: store).run(try XCTUnwrap(store.jobs().last))
    XCTAssertEqual(retry.state, .failed)
    XCTAssertFalse(retry.published)
    XCTAssertTrue(retry.cleaned.isEmpty)
    XCTAssertEqual(try hashes(selected.path), replacementBefore,
      "A normal local directory at the stale path must receive no resumed writes")
    XCTAssertEqual(try hashes(actualDestination), partialBefore)
    XCTAssertEqual(try hashes(join(actualSource, "Model")), expected)
    // Keep the unrelated directory, then restore only our original root inode.
    try FileManager.default.moveItem(atPath: selected.path, toPath: join(base, "replacement-retained"))
    try FileManager.default.moveItem(atPath: hidden, toPath: selected.path)
    _ = try recoverBeforePublish(retry, expected: expected, expectedReused: [first])
    XCTAssertEqual(try hashes(join(base, "replacement-retained")), replacementBefore)
  }

  func testA15_DestinationRootReplacementStopsCopyAndResumeBeforeWritingReplacement() throws {
    try replacementDuringSecondMember(source: false)
  }

  func testA15_SourceRootReplacementStopsCopyAndResumeBeforeWritingReplacement() throws {
    try replacementDuringSecondMember(source: true)
  }

  func testA15_SimulatedSMBMetadataCannotAuthorizeOrdinaryLocalDirectory() throws {
    let input = try makeJob()
    let expected = try hashes(join(local.path, "Model"))
    // Only cached expectations change; the live path and inode stay identical.
    // Each field must independently reject a wrong mount description before
    // any stage is created. This never tries connecting to the synthetic host.
    for variant in ["filesystem-type", "volume-source", "mount-point"] {
      var candidate = input
      switch variant {
      case "filesystem-type": candidate.destination.volume.type = "smbfs"
      case "volume-source": candidate.destination.volume.source = "//synthetic.invalid/fixture"
      default: candidate.destination.volume.mount = join(base, "unmounted-synthetic-share")
      }
      XCTAssertEqual(candidate.destination.stamp, remote.stamp)
      try store.saveJob(candidate)
      let stopped = TransferEngine(store: store).run(candidate)
      XCTAssertEqual(stopped.state, .failed, variant)
      XCTAssertTrue(stopped.error?.contains("身份已变化") == true, variant)
      XCTAssertTrue(try remote.openVerified().names().isEmpty, variant)
      XCTAssertEqual(try hashes(join(local.path, "Model")), expected, variant)
      XCTAssertEqual(stopped.completedBytes, 0, variant)
      XCTAssertFalse(stopped.published, variant)
      XCTAssertTrue(stopped.cleaned.isEmpty, variant)
    }
  }

  func testA15_SimulatedSharedIdentityChangeCannotRebindByMatchingPathAndInode() throws {
    var original = remote!
    original.volume.type = "smbfs"
    original.volume.source = "//synthetic.invalid/share-one"
    original.volume.mount = remote.path
    var changed = original
    changed.volume.source = "//synthetic.invalid/share-two"
    XCTAssertEqual(original.path, changed.path)
    XCTAssertEqual(original.stamp, changed.stamp)
    XCTAssertFalse(original.canRebind(to: changed))
    XCTAssertThrowsError(try original.openVerified())
    XCTAssertThrowsError(try changed.openVerified())
    XCTAssertTrue(try remote.openVerified().names().isEmpty)
  }
}
