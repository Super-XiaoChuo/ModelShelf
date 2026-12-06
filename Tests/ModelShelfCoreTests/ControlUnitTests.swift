import Foundation
import XCTest

@testable import ModelShelfCLIKit
@testable import ModelShelfControl
@testable import ModelShelfCore
@testable import ModelShelfDesktop

/// The pieces of the AI tool interface that need no running app.
final class ControlUnitTests: XCTestCase {
  func testAccessLevelsAreOrdered() {
    XCTAssertEqual(AIAccess.standard, .fetch)
    XCTAssertTrue(AIAccess.all.allows(.fetch))
    XCTAssertTrue(AIAccess.fetch.allows(.read))
    XCTAssertFalse(AIAccess.fetch.allows(.all))
    XCTAssertFalse(AIAccess.read.allows(.fetch))
    XCTAssertFalse(AIAccess.off.allows(.read))
  }

  /// Before the first check no model is said to have an unknown source.
  func testAdviceTextBeforeTheFirstCheck() {
    let was = ControlLanguage.english
    ControlLanguage.english = false
    defer { ControlLanguage.english = was }
    func model(_ name: String) -> ModelAdvice {
      ModelAdvice(
        name: name, side: "mac", relativePath: name, path: "/x/" + name, sizeBytes: 1, weightsBytes: 1,
        source: nil, findings: [], advice: nil, usage: UsageSummary())
    }
    var info = AdviceInfo(
      hardware: HardwareInfo(chip: "M", memoryBytes: 1 << 30, macOS: "1"), macFreeBytes: nil, nasFreeBytes: nil,
      usageSince: nil, lastCheck: nil, checking: false, updateChecks: "off", models: [model("a"), model("b")])
    var text = Format.advice(info).joined(separator: "\n")
    XCTAssertTrue(text.contains("还没有检查过升级"))
    XCTAssertTrue(text.contains("不会自己去查"))
    XCTAssertFalse(text.contains("没认出来源"))
    info.updateChecks = "weekly"
    XCTAssertTrue(Format.advice(info).joined(separator: "\n").contains("modelshelf advice --refresh"))
    // The first check is running: only the model already looked at is listed.
    info.checking = true
    info.models[0].checked = Date()
    text = Format.advice(info).joined(separator: "\n")
    XCTAssertFalse(text.contains("还没有检查过升级"))
    XCTAssertTrue(text.contains("没认出来源：a"))
    XCTAssertFalse(text.contains("b\n") || text.hasSuffix("、b"))
    // After a check every model without a source is listed.
    info.checking = false
    info.lastCheck = Date()
    info.models[0].checked = nil
    XCTAssertTrue(Format.advice(info).joined(separator: "\n").contains("没认出来源：a、b"))
  }

  func testSocketPathFallsBackForLongFolders() {
    XCTAssertEqual(ControlPaths.socket(state: "/tmp/s"), "/tmp/s/control.sock")
    let long = "/tmp/" + String(repeating: "x", count: 120)
    let path = ControlPaths.socket(state: long)
    XCTAssertTrue(path.hasPrefix(ControlPaths.userTemporary))
    XCTAssertTrue((path as NSString).lastPathComponent.hasPrefix("modelshelf-"))
    XCTAssertLessThan(path.utf8.count, 104)
    XCTAssertEqual(path, ControlPaths.socket(state: long + "/"), "The same folder gives the same socket")
  }

  func testPathKeyIgnoresCaseAndAccentForms() {
    let composed = "/Volumes/Models/Modèles", decomposed = "/volumes/models/Mode\u{300}les"
    XCTAssertEqual(PathKey.relative(decomposed + "/video/LTX/a.bin", under: composed), "video/LTX/a.bin")
    XCTAssertNil(PathKey.relative(composed, under: composed))
    XCTAssertNil(PathKey.relative("/Volumes/Models/Modèles2/x", under: composed))
    XCTAssertTrue(PathKey.covers("video/ltx", "Video/LTX/model.safetensors"))
    XCTAssertFalse(PathKey.covers("video/ltx", "video/ltx2"))
    XCTAssertEqual(PathKey.remainder("video/ltx/a/b", below: "video/ltx"), "a/b")
    // The way library folders are stored: links resolved, "/private" dropped.
    let name = "none-\(UUID().uuidString)"
    XCTAssertEqual(PathKey.canonical("/System/Volumes/Data/private/tmp/" + name), PathKey.canonical("/tmp/" + name))
  }

  func testExitCodes() {
    XCTAssertEqual(Exit.code(for: ControlCode.notFound), Exit.notFound)
    XCTAssertEqual(Exit.code(for: ControlCode.forbidden), Exit.needsUser)
    XCTAssertEqual(Exit.code(for: ControlCode.notReady), Exit.later)
    XCTAssertEqual(Exit.code(for: ControlCode.internalError), Exit.failed)
    XCTAssertNotEqual(Exit.usage, 2, "Exit 2 would block a Claude Code hook")
    XCTAssertEqual(Exit.code(for: ControlCode.alreadyThere), Exit.ok, "Already where it should go is done")
    XCTAssertEqual(Exit.code(for: ControlCode.pathMissing), Exit.notFound)
    // A model that cannot be found is not hidden by one that is busy.
    XCTAssertEqual(Exit.worst(Exit.later, Exit.notFound), Exit.notFound)
    XCTAssertEqual(Exit.worst(Exit.stillRunning, Exit.ok), Exit.stillRunning)
    XCTAssertEqual(Exit.worst(Exit.needsUser, Exit.failed), Exit.needsUser)
  }

  func testOptions() throws {
    let o = try Options.parse(["ensure", "--wait", "a b", "--timeout", "5", "--state", "~/x", "--json"])
    XCTAssertEqual(o.words, ["ensure", "a b"])
    XCTAssertTrue(o.wait && o.json)
    XCTAssertEqual(o.timeout, 5)
    XCTAssertEqual(o.state, NSHomeDirectory() + "/x")
    XCTAssertThrowsError(try Options.parse(["move", "--to", "cloud"]))
    XCTAssertThrowsError(try Options.parse(["--bogus"]))
    XCTAssertEqual(try Options.parse(["--version"]).words, ["--version"])
  }

  // MARK: Finding models

  /// Not a directory spec: a folder package with no files would count as an
  /// empty leftover folder and be skipped.
  private func package(_ paths: [String], name: String, root: String = "r") -> ModelPackage {
    ModelPackage(
      id: UUID().uuidString, rootID: root, spec: PackageSpec(name: name, paths: paths, directory: false),
      kind: "test", members: [], directories: [], issues: [])
  }

  func testLocatorFindsByPathNameAndOrigin() throws {
    let base = FileManager.default.currentDirectoryPath + "/.test-data/control-unit/" + UUID().uuidString
    for side in ["mac", "nas"] { try FileManager.default.createDirectory(atPath: base + "/" + side, withIntermediateDirectories: true) }
    let mac = try LibraryRoot.capture(base + "/mac"), nas = try LibraryRoot.capture(base + "/nas")
    let ltx = package(["video/ltx"], name: "ltx", root: nas.id)
    // A shard group that arrived on the NAS as a folder of its name.
    let shards = package(["loras/m.safetensors"], name: "m.safetensors", root: nas.id)
    let origin = MoveOrigin(
      sourceRoot: mac.id, sourcePaths: ["loras/m-00001-of-00002.safetensors", "loras/m-00002-of-00002.safetensors"],
      destinationRoot: nas.id, target: "loras/m.safetensors")
    let finder = ModelLocator(
      shelves: [.init(side: 0, root: mac, packages: [], current: true), .init(side: 1, root: nas, packages: [ltx, shards], current: true)],
      origins: [origin])
    XCTAssertEqual(finder.find(mac.path + "/video/ltx/model.safetensors").map(\.package.name), ["ltx"])
    XCTAssertEqual(finder.find("/System/Volumes/Data" + mac.path + "/VIDEO/ltx").map(\.package.name), ["ltx"])
    XCTAssertEqual(finder.find("video/ltx").map(\.package.name), ["ltx"])
    XCTAssertEqual(finder.find("LTX").map(\.package.name), ["ltx"])
    XCTAssertEqual(finder.find(name: "lt").count, 0, "Short partial names do not match")
    XCTAssertEqual(finder.find(mac.path + "/loras/m-00002-of-00002.safetensors").map(\.package.name), ["m.safetensors"])
    XCTAssertEqual(finder.find("ltx/model.bin", cwd: mac.path + "/video").map(\.package.name), ["ltx"])
    if case .unmanaged = finder.classify("/tmp/elsewhere") {} else { XCTFail("Outside the libraries") }
    if case .unmanaged = finder.classify(mac.path) {} else { XCTFail("The library itself is not a model") }
    // In a project folder outside the libraries, its own paths stay its own.
    let project = base + "/project"
    try FileManager.default.createDirectory(atPath: project + "/data", withIntermediateDirectories: true)
    FileManager.default.createFile(atPath: project + "/data/x.bin", contents: Data())
    if case .unmanaged = finder.classify("./ltx", cwd: project) {} else { XCTFail("./ is the caller's folder") }
    if case .unmanaged = finder.classify("data/x.bin", cwd: project) {} else { XCTFail("An existing file of the project") }
    XCTAssertEqual(finder.classify("video/ltx", cwd: project), .path(absolute: nil, relative: "video/ltx"))
    XCTAssertEqual(finder.classify("ltx", cwd: project), .name("ltx"))
  }

  // MARK: Hook

  func testShellWords() {
    XCTAssertEqual(Hook.words(#"python run.py --model "/a b/c" 'x y' z\ w && echo $HOME/q"#),
      ["python", "run.py", "--model", "/a b/c", "x y", "z w", ";", "echo", "$HOME/q"])
    XCTAssertEqual(Hook.words("a|b;c\nd"), ["a", ";", "b", ";", "c", ";", "d"])
    XCTAssertEqual(Hook.words(#"echo "say \"hi\"""#), ["echo", #"say "hi""#])
  }

  func testDownloadsAreRecognised() {
    let found = Hook.downloads(in: Hook.words("hf download Qwen/Qwen3-8B --local-dir ./models/qwen && huggingface-cli download org/Other ; git clone https://huggingface.co/org/Repo.git dest; modelscope download --model a/b; ollama pull llama3"), cwd: "/tmp")
    XCTAssertEqual(found.map(\.name), ["Qwen3-8B", "Other", "Repo", "b"])
    XCTAssertEqual(found[0].localDir, PathKey.canonical("/tmp/models/qwen"))
    XCTAssertEqual(found[2].localDir, PathKey.canonical("/tmp/dest"))
  }

  private struct HookFixture {
    var base: String, mac: String, nas: String, index: AIIndex
  }
  private func hookFixture(access: String = "fetch", folder: String = "") throws -> HookFixture {
    let base = FileManager.default.currentDirectoryPath + "/.test-data/hook/" + UUID().uuidString + folder
    let mac = PathKey.canonical(base + "/Mac Models"), nas = PathKey.canonical(base + "/nas")
    try FileManager.default.createDirectory(atPath: mac + "/image/local-one", withIntermediateDirectories: true)
    try FileManager.default.createDirectory(atPath: nas + "/video/ltx", withIntermediateDirectories: true)
    let index = AIIndex(
      app: nil, cli: nil, access: access,
      mac: .init(id: "m", name: "Mac", path: mac, current: true, models: [.init(name: "local-one", target: "image/local-one", paths: ["image/local-one"], size: 1)]),
      nas: [
        .init(id: "n", name: "SSD", path: nas, current: true, models: [.init(name: "ltx", target: "video/ltx", paths: ["video/ltx"], size: 5_000_000_000)]),
        .init(id: "o", name: "Old", path: base + "/old", current: false, models: [.init(name: "flux", target: "image/flux", paths: ["image/flux"], size: 1)]),
      ],
      origins: [], moving: [])
    return HookFixture(base: base, mac: mac, nas: nas, index: index)
  }
  private func bash(_ command: String, session: String, cwd: String = "/tmp") -> [String: Any] {
    ["tool_name": "Bash", "tool_input": ["command": command], "session_id": session, "cwd": cwd, "hook_event_name": "PreToolUse"]
  }
  private func specific(_ output: [String: Any]?) -> [String: Any]? { output?["hookSpecificOutput"] as? [String: Any] }

  func testHookStopsOnceForAModelOnTheNAS() throws {
    let f = try hookFixture()
    let session = UUID().uuidString
    let command = "python gen.py --ckpt=\"\(f.mac)/video/ltx/model.safetensors\""
    let first = specific(Hook.preBash(bash(command, session: session), index: f.index))
    XCTAssertEqual(first?["permissionDecision"] as? String, "deny")
    XCTAssertTrue((first?["permissionDecisionReason"] as? String ?? "").contains("modelshelf ensure"))
    let second = specific(Hook.preBash(bash(command, session: session), index: f.index))
    XCTAssertNil(second?["permissionDecision"], "Only the first time stops the command")
    XCTAssertNotNil(second?["additionalContext"])
    // The fix itself runs, and so does a command about a model on the Mac.
    XCTAssertNil(Hook.preBash(bash("modelshelf ensure '\(f.mac)/video/ltx' --wait && python gen.py", session: UUID().uuidString), index: f.index))
    XCTAssertNil(Hook.preBash(bash("ls '\(f.mac)/image/local-one'", session: UUID().uuidString), index: f.index))
    XCTAssertNil(Hook.preBash(bash("ls /tmp/nothing", session: UUID().uuidString), index: f.index))
    // Paths inside code and relative to the folder of the command.
    let embedded = specific(Hook.preBash(bash("python -c \"load('\(f.mac)/video/ltx/a.bin')\"", session: UUID().uuidString), index: f.index))
    XCTAssertEqual(embedded?["permissionDecision"] as? String, "deny")
    let relative = specific(Hook.preBash(bash("python gen.py ltx/model.safetensors", session: UUID().uuidString, cwd: f.mac + "/video"), index: f.index))
    XCTAssertEqual(relative?["permissionDecision"] as? String, "deny")
  }

  /// Only running `modelshelf` lets a command through, not the word in a path.
  func testHookTellsItsOwnCommandFromAFolderName() throws {
    for own in [
      "modelshelf ensure '/m/video/ltx' --wait && python gen.py", "cd /m; modelshelf jobs",
      "/Applications/ModelShelf.app/Contents/Helpers/modelshelf where x", "\"${CLAUDE_PLUGIN_ROOT}/bin/modelshelf\" hook pre-bash",
    ] {
      XCTAssertTrue(Hook.runsModelShelf(own), own)
    }
    for other in ["python gen.py --ckpt='/u/modelshelf-models/ltx/a.bin'", "ls /data/modelshelf/video", "cat '/u/ModelShelf Demo/x'"] {
      XCTAssertFalse(Hook.runsModelShelf(other), other)
    }
    let f = try hookFixture(folder: "/modelshelf-library")
    let output = specific(Hook.preBash(bash("cat '\(f.mac)/video/ltx/x'", session: UUID().uuidString), index: f.index))
    XCTAssertEqual(output?["permissionDecision"] as? String, "deny", "A library inside a folder named modelshelf-… is still looked at")
  }

  func testHookExplainsOtherLocationsAndLowAccess() throws {
    var f = try hookFixture(access: "read")
    let reason = specific(Hook.preBash(bash("cat '\(f.mac)/video/ltx/x'", session: UUID().uuidString), index: f.index))?["permissionDecisionReason"] as? String
    XCTAssertFalse(reason?.contains("modelshelf ensure") ?? true, "Look-only access does not suggest fetching")
    f.index.access = "fetch"
    let other = specific(Hook.preBash(bash("cat '\(f.mac)/image/flux/x'", session: UUID().uuidString), index: f.index))?["permissionDecisionReason"] as? String
    XCTAssertTrue(other?.contains("Old") ?? false)
    f.index.moving = [.init(job: "abcdef0123", model: "ltx", paths: ["video/ltx"], target: "video/ltx", to: "mac")]
    let moving = specific(Hook.preBash(bash("cat '\(f.mac)/video/ltx/x'", session: UUID().uuidString), index: f.index))?["permissionDecisionReason"] as? String
    XCTAssertTrue(moving?.contains("modelshelf wait abcdef01") ?? false)
  }

  func testHookStopsOnlyWhenItCanRemember() throws {
    let f = try hookFixture()
    var event = bash("cat '\(f.mac)/video/ltx/x'", session: "")
    event["session_id"] = nil
    // Without a session it could not stop the command just once.
    let output = specific(Hook.preBash(event, index: f.index))
    XCTAssertNil(output?["permissionDecision"])
    XCTAssertNotNil(output?["additionalContext"])
  }

  func testHookLeavesADownloadsOwnFolderAlone() throws {
    let f = try hookFixture()
    let command = "hf download Lightricks/LTX --local-dir '\(f.mac)/video/ltx' && ls '\(f.mac)/video/ltx/config.json'"
    let output = specific(Hook.preBash(bash(command, session: UUID().uuidString), index: f.index))
    XCTAssertEqual(output?["permissionDecision"] as? String, "ask", "The download is asked about, its files are not denied")
  }

  func testHookAsksBeforeDownloadingAModelItHas() throws {
    let f = try hookFixture()
    let ask = specific(Hook.preBash(bash("hf download Lightricks/LTX --local-dir '\(f.mac)/video/ltx'", session: UUID().uuidString), index: f.index))
    XCTAssertEqual(ask?["permissionDecision"] as? String, "ask")
    let byName = specific(Hook.preBash(bash("huggingface-cli download someone/ltx", session: UUID().uuidString), index: f.index))
    XCTAssertEqual(byName?["permissionDecision"] as? String, "ask")
    XCTAssertNil(Hook.preBash(bash("hf download someone/brand-new", session: UUID().uuidString), index: f.index))
  }

  func testHookAfterCommandsPointsAtMissingModels() throws {
    let f = try hookFixture()
    let failure: [String: Any] = [
      "tool_name": "Bash", "session_id": UUID().uuidString, "hook_event_name": "PostToolUseFailure",
      "error": "Exit code 1\nFileNotFoundError: [Errno 2] No such file or directory: '\(f.mac)/video/ltx/model.safetensors'",
    ]
    let out = specific(Hook.postBash(failure, index: f.index))
    XCTAssertEqual(out?["hookEventName"] as? String, "PostToolUseFailure")
    XCTAssertTrue((out?["additionalContext"] as? String ?? "").contains("modelshelf ensure"))
    let success: [String: Any] = [
      "tool_name": "Bash", "session_id": UUID().uuidString, "hook_event_name": "PostToolUse",
      "tool_response": ["stdout": "loaded \(f.mac)/image/local-one fine", "stderr": ""],
    ]
    XCTAssertNil(Hook.postBash(success, index: f.index))
  }

  // MARK: MCP

  func testMCPHandshakeAndTools() throws {
    let server = MCPServer(state: "/tmp/modelshelf-test-\(UUID().uuidString)", launch: false)
    var lines = [[String: Any]]()
    let lock = NSLock()
    server.sink = { data in
      lock.lock()
      if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] { lines.append(object) }
      lock.unlock()
    }
    server.handle(["jsonrpc": "2.0", "id": 1, "method": "initialize", "params": ["protocolVersion": "2025-06-18", "clientInfo": ["name": "claude-code", "version": "2"]]])
    server.handle(["jsonrpc": "2.0", "method": "notifications/initialized"])
    server.handle(["jsonrpc": "2.0", "id": 2, "method": "initialize", "params": ["protocolVersion": "2099-01-01"]])
    server.handle(["jsonrpc": "2.0", "id": 3, "method": "tools/list"])
    server.handle(["jsonrpc": "2.0", "id": 4, "method": "nope"])
    server.handle(["jsonrpc": "2.0", "id": 5, "method": "tools/call", "params": ["name": "shelf_status", "arguments": [:]]])
    server.finish()
    XCTAssertEqual(lines.count, 5, "Notifications get no reply")
    let byID = Dictionary(uniqueKeysWithValues: lines.map { (($0["id"] as? Int) ?? -1, $0) })
    XCTAssertEqual((byID[1]?["result"] as? [String: Any])?["protocolVersion"] as? String, "2025-06-18")
    XCTAssertEqual((byID[2]?["result"] as? [String: Any])?["protocolVersion"] as? String, MCPServer.versions[0])
    let tools = ((byID[3]?["result"] as? [String: Any])?["tools"] as? [[String: Any]])?.compactMap { $0["name"] as? String } ?? []
    XCTAssertTrue(tools.contains("ensure_local") && tools.contains("find_model") && tools.contains("move_model"))
    XCTAssertEqual((byID[4]?["error"] as? [String: Any])?["code"] as? Int, -32601)
    let call = byID[5]?["result"] as? [String: Any]
    XCTAssertEqual(call?["isError"] as? Bool, true, "No app runs with that settings folder")
  }
}
