import Foundation
import XCTest

@testable import ModelShelfControl
@testable import ModelShelfCore
@testable import ModelShelfDesktop

/// The control interface end to end: a real socket, the service, the
/// coordinator and real moves between two local folders.
final class ControlIntegrationTests: XCTestCase {
  private var base = ""
  private var state = ""
  private var model: Coordinator!
  private var service: ControlService!
  private var server: ControlServer!
  /// What the approval panel answers in these tests.
  private var answer: Bool? = true
  private var asked = [MoveApproval]()

  override func setUpWithError() throws {
    base = FileManager.default.currentDirectoryPath + "/.test-data/control/" + UUID().uuidString.prefix(8)
    state = base + "/state"
    let files = FileManager.default
    try files.createDirectory(atPath: base + "/mac/image/sdxl", withIntermediateDirectories: true)
    try files.createDirectory(atPath: base + "/nas/video/ltx", withIntermediateDirectories: true)
    try Data(repeating: 1, count: 4096).write(to: URL(fileURLWithPath: base + "/mac/image/sdxl/model.safetensors"))
    try Data(repeating: 2, count: 8192).write(to: URL(fileURLWithPath: base + "/nas/video/ltx/model.safetensors"))
    try Data("{}".utf8).write(to: URL(fileURLWithPath: base + "/nas/video/ltx/config.json"))
    let store = try JournalStore(path: state)
    model = try Coordinator(store: store)
    model.config.local = try LibraryRoot.capture(base + "/mac")
    model.config.remote = try LibraryRoot.capture(base + "/nas")
    try store.saveConfig(model.config)
    service = ControlService(model: model, version: "test", state: state) { [unowned self] approval, reply in
      self.asked.append(approval)
      reply(self.answer)
    }
    service.spaceFloor = { _ in 0 }
    model.onLibraryChange = { [weak service] in service?.libraryChanged() }
    server = ControlServer(state: state) { [unowned self] request, reply in self.service.handle(request, reply: reply) }
    try server.start()
    model.refresh()
    spin { self.model.scanned(0) && self.model.scanned(1) && self.model.online[0] && self.model.online[1] }
  }

  override func tearDown() {
    server?.stop()
    server = nil
  }

  /// Runs the main queue until the condition holds.
  private func spin(timeout: Double = 20, _ condition: () -> Bool) {
    let deadline = Date().addingTimeInterval(timeout)
    while !condition() && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
  }
  /// Sends a request from another thread, as the command would.
  private func call(_ request: ControlRequest) throws -> ControlReply {
    var result: Result<ControlReply, Error>?
    var request = request
    request.client = request.client ?? "Test"
    DispatchQueue.global().async {
      let r = Result { try ControlClient.send(request, state: self.state, timeout: 30) }
      DispatchQueue.main.async { result = r }
    }
    spin(timeout: 40) { result != nil }
    return try XCTUnwrap(result).get()
  }
  private func waitForJob(_ id: String) throws -> JobInfo {
    var job: JobInfo?
    spin(timeout: 30) {
      job = try? self.call(ControlRequest(op: "job", id: id)).job
      return job?.finished == true
    }
    return try XCTUnwrap(job)
  }

  func testStatusAndAccessLevels() throws {
    let status = try call(ControlRequest(op: "status"))
    XCTAssertTrue(status.ok)
    XCTAssertEqual(status.status?.access, "fetch")
    XCTAssertEqual(status.status?.mac?.models, 1)
    XCTAssertEqual(status.status?.nas?.models, 1)
    XCTAssertEqual(status.status?.ready, true)

    model.config.aiAccess = "off"
    XCTAssertEqual(try call(ControlRequest(op: "list")).code, ControlCode.disabled)
    XCTAssertTrue(try call(ControlRequest(op: "status")).ok, "Status always answers")
    model.config.aiAccess = "read"
    XCTAssertTrue(try call(ControlRequest(op: "list")).ok)
    XCTAssertEqual(try call(ControlRequest(op: "ensure", paths: ["video/ltx"])).code, ControlCode.forbidden)
    model.config.aiAccess = "fetch"
    XCTAssertEqual(try call(ControlRequest(op: "move", query: "sdxl", to: "nas")).code, ControlCode.forbidden)
    XCTAssertEqual(try call(ControlRequest(op: "dance")).code, ControlCode.badRequest)
  }

  func testClientsThatHangUpDoNotHurt() throws {
    // Checking that the app is there (connect, close) and leaving mid-way
    // once ended the app with SIGPIPE.
    for _ in 0..<5 {
      let fd = try XCTUnwrap(try LineIO.connect(ControlPaths.socket(state: state)))
      close(fd)
    }
    let fd = try XCTUnwrap(try LineIO.connect(ControlPaths.socket(state: state)))
    try LineIO.writeAll(fd, Data("{\"v\":1,\"op\":\"status\"}\n".utf8))
    close(fd)
    spin(timeout: 1) { false }
    XCTAssertTrue(try call(ControlRequest(op: "status")).ok)
  }

  func testWrongProtocolVersionIsRefused() throws {
    var request = ControlRequest(op: "status")
    request.v = 99
    XCTAssertEqual(try call(request).code, ControlCode.badRequest)
  }

  func testEnsureBringsAModelBackToItsPlace() throws {
    let mac = model.root(0)!.path
    let wanted = mac + "/video/ltx/model.safetensors"
    let reply = try call(ControlRequest(op: "ensure", paths: [wanted, mac + "/image/sdxl"]))
    XCTAssertTrue(reply.ok, reply.error ?? "")
    XCTAssertEqual(reply.results?.map(\.status), ["started", "local"])
    let started = try XCTUnwrap(reply.results?.first?.job)
    XCTAssertEqual(started.requestedBy, "Test")
    XCTAssertEqual(started.to, "mac")
    let done = try waitForJob(started.id)
    XCTAssertTrue(done.succeeded && done.placed && !done.needsUser)
    XCTAssertTrue(FileManager.default.fileExists(atPath: wanted))
    XCTAssertEqual(model.jobs.first?.requestedBy, "Test")
    // Asking again: it is on the Mac now, even before the lists are read again.
    let again = try call(ControlRequest(op: "ensure", paths: [wanted]))
    XCTAssertEqual(again.results?.first?.status, "local")
    // The hook index follows.
    spin {
      guard let data = FileManager.default.contents(atPath: ControlPaths.index(state: self.state)),
        let index = try? ControlJSON.decoder().decode(AIIndex.self, from: data)
      else { return false }
      return index.mac?.models.contains { $0.target == "video/ltx" } == true
    }
    let attributes = try FileManager.default.attributesOfItem(atPath: ControlPaths.index(state: state))
    XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
  }

  func testNotFoundNotManagedAndWhere() throws {
    XCTAssertEqual(try call(ControlRequest(op: "ensure", paths: ["/tmp/not-a-library-\(UUID().uuidString)"])).code, ControlCode.notManaged)
    XCTAssertEqual(try call(ControlRequest(op: "where", query: "no-such-model")).code, ControlCode.notFound)
    let found = try call(ControlRequest(op: "where", query: "LTX"))
    XCTAssertEqual(found.models?.map(\.side), ["nas"])
    XCTAssertEqual(found.models?.first?.relativePath, "video/ltx")
    let relative = try call(ControlRequest(op: "where", query: "ltx/config.json", cwd: model.root(0)!.path + "/video"))
    XCTAssertEqual(relative.models?.first?.name, "ltx")
  }

  func testSpaceFloorStopsLargeFetches() throws {
    service.spaceFloor = { _ in UInt64.max / 4 }
    let reply = try call(ControlRequest(op: "ensure", paths: ["video/ltx"]))
    XCTAssertEqual(reply.code, ControlCode.noSpace)
    XCTAssertTrue(model.jobs.isEmpty)
  }

  func testMovingToTheNASNeedsTheUser() throws {
    model.config.aiAccess = "all"
    answer = false
    let pending = try call(ControlRequest(op: "move", query: "sdxl", to: "nas"))
    XCTAssertTrue(pending.ok)
    let id = try XCTUnwrap(pending.request?.id)
    var request: ApprovalInfo?
    spin { request = try? self.call(ControlRequest(op: "request", id: id)).request; return request?.state != "pending" }
    XCTAssertEqual(request?.state, "denied")
    XCTAssertTrue(FileManager.default.fileExists(atPath: base + "/mac/image/sdxl/model.safetensors"))

    answer = nil
    let lapsed = try XCTUnwrap(try call(ControlRequest(op: "move", query: "sdxl", to: "nas")).request?.id)
    spin { request = try? self.call(ControlRequest(op: "request", id: lapsed)).request; return request?.state != "pending" }
    XCTAssertEqual(request?.state, "expired")

    answer = true
    let allowed = try XCTUnwrap(try call(ControlRequest(op: "move", query: "image/sdxl", to: "nas")).request?.id)
    spin { request = try? self.call(ControlRequest(op: "request", id: allowed)).request; return request?.state != "pending" }
    XCTAssertEqual(request?.state, "allowed")
    let job = try waitForJob(try XCTUnwrap(request?.job?.id))
    XCTAssertTrue(job.succeeded)
    XCTAssertEqual(asked.last?.model, "sdxl")
    XCTAssertTrue(FileManager.default.fileExists(atPath: base + "/nas/image/sdxl/model.safetensors"))
    XCTAssertFalse(FileManager.default.fileExists(atPath: base + "/mac/image/sdxl"))
  }

  func testConflictAtTheDestinationIsReportedFirst() throws {
    model.config.aiAccess = "all"
    try FileManager.default.createDirectory(atPath: base + "/nas/image/sdxl", withIntermediateDirectories: true)
    XCTAssertEqual(try call(ControlRequest(op: "move", query: "sdxl", to: "nas")).code, ControlCode.conflict)
    XCTAssertTrue(asked.isEmpty, "Nothing to ask the user about")
  }

  func testAPathThatIsNotThereIsNotReportedAsThere() throws {
    // The model is on the Mac, but not the file asked for.
    let reply = try call(ControlRequest(op: "ensure", paths: [model.root(0)!.path + "/image/sdxl/missing.bin"]))
    XCTAssertEqual(reply.code, ControlCode.pathMissing)
    XCTAssertTrue(model.jobs.isEmpty)
  }

  func testAModelLeavingForTheNASIsNotOnTheMac() throws {
    let gate = DispatchSemaphore(value: 0)
    model.work.async { gate.wait() }
    defer { gate.signal() }
    let package = try XCTUnwrap(model.localPackages.first)
    _ = try model.requestMove(package, from: 0)
    let reply = try call(ControlRequest(op: "ensure", paths: [model.root(0)!.path + "/image/sdxl"]))
    XCTAssertEqual(reply.results?.first?.status, "failed")
    XCTAssertEqual(reply.code, ControlCode.busy)
  }

  func testTheSameModelTwiceStartsOneTask() throws {
    let mac = model.root(0)!.path
    let reply = try call(ControlRequest(op: "ensure", paths: [mac + "/video/ltx/model.safetensors", mac + "/video/ltx/config.json"]))
    XCTAssertEqual(reply.results?.map(\.status), ["started", "moving"])
    XCTAssertEqual(reply.results?.first?.job?.id, reply.results?.last?.job?.id)
    _ = try waitForJob(try XCTUnwrap(reply.results?.first?.job?.id))
  }

  func testAIToolsCannotCancelTheUsersTasks() throws {
    let gate = DispatchSemaphore(value: 0)
    model.work.async { gate.wait() }
    defer { gate.signal() }
    let package = try XCTUnwrap(model.remotePackages.first)
    let job = try model.requestMove(package, from: 1)
    XCTAssertEqual(try call(ControlRequest(op: "cancel", id: job.id)).code, ControlCode.forbidden)
    XCTAssertEqual(try call(ControlRequest(op: "ensure", paths: ["video/ltx"])).results?.first?.status, "moving")
  }

  /// Upgrade advice and model sources, with Hugging Face answered by a table.
  private func attachUpdates(_ pages: [String: Any]) -> UpdateService {
    let updates = UpdateService(model: model, version: "test")
    updates.makeClient = {
      HFClient { url in
        let key = url.path + (url.query.map { "?" + $0 } ?? "")
        guard let page = pages[key] else { return (404, Data("{}".utf8)) }
        return (200, try JSONSerialization.data(withJSONObject: page))
      }
    }
    service.updates = updates
    return updates
  }

  func testAdviceIsLocalUntilChecksAreOn() throws {
    _ = attachUpdates([:])
    let reply = try call(ControlRequest(op: "advice"))
    XCTAssertTrue(reply.ok)
    let info = try XCTUnwrap(reply.advice)
    XCTAssertGreaterThan(info.hardware.memoryBytes, 0)
    XCTAssertEqual(Set(info.models.map(\.relativePath)), ["image/sdxl", "video/ltx"])
    XCTAssertTrue(info.models.allSatisfy { $0.source == nil })
    // Asking for a fresh check while checks are off is refused, with what is known.
    let refresh = try call(ControlRequest(op: "advice", refresh: true))
    XCTAssertEqual(refresh.code, ControlCode.updatesOff)
    XCTAssertNotNil(refresh.advice)
    XCTAssertEqual(try call(ControlRequest(op: "advice", query: "sdxl")).advice?.models.map(\.relativePath), ["image/sdxl"])
  }

  func testSettingASource() throws {
    let repo = "org/sdxl"
    let updates = attachUpdates([
      "/api/models/\(repo)?blobs=true": [
        "id": repo, "sha": String(repeating: "1", count: 40),
        "siblings": [["rfilename": "model.safetensors", "size": 4096, "lfs": ["sha256": String(repeating: "c", count: 64), "size": 4096]]],
      ]
    ])
    XCTAssertEqual(try call(ControlRequest(op: "set_source", query: "sdxl", repo: "not a repo")).code, ControlCode.badRequest)
    XCTAssertEqual(try call(ControlRequest(op: "set_source", query: "nothing-like-it", repo: repo)).code, ControlCode.notFound)
    XCTAssertEqual(try call(ControlRequest(op: "set_source", query: "sdxl", repo: "org/missing")).code, ControlCode.notFound)
    let reply = try call(ControlRequest(op: "set_source", query: "sdxl", repo: "https://huggingface.co/\(repo)"))
    XCTAssertTrue(reply.ok, reply.error ?? "")
    XCTAssertEqual(reply.source?.repo, repo)
    XCTAssertEqual(reply.source?.how, "manual")
    XCTAssertEqual(reply.source?.verified, true, "The weight has the same size")
    let mac = try XCTUnwrap(model.localPackages.first { $0.target == "image/sdxl" })
    XCTAssertEqual(updates.source(for: mac)?.repo, repo)
  }
}
