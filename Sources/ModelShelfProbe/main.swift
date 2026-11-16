import Darwin
// Acceptance helper. Uses exactly the production scanner and transfer engine; not the desktop UI.
import Foundation
import ModelShelfCore

/// Same default as the app; MODELSHELF_RECHECK=full repeats the hashes before cleanup.
func probeEngine(_ store: JournalStore) -> TransferEngine {
  let engine = TransferEngine(store: store)
  engine.recheck = ProcessInfo.processInfo.environment["MODELSHELF_RECHECK"] == "full" ? .full : .stamps
  return engine
}

let args = CommandLine.arguments
func output<T: Encodable>(_ value: T) throws {
  let e = JSONEncoder()
  e.outputFormatting = [.prettyPrinted, .sortedKeys]
  e.dateEncodingStrategy = .iso8601
  FileHandle.standardOutput.write(try e.encode(value))
  print("")
}
func opt(_ name: String) -> String? {
  guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
  return args[i + 1]
}
do {
  guard args.count >= 3 else {
    throw ShelfError.message(
      "Usage: ModelShelfProbe capabilities ROOT | scan ROOT | move SRC DST STATE PACKAGE [--crash EVENT] | recover STATE | trash ROOT STATE PACKAGE | restore ROOT STATE"
    )
  }
  switch args[1] {
  case "smb-fixture":
    guard args.count >= 4 else { throw ShelfError.message("smb-fixture CONFIG scan|upload|download|recover|reconcile|cancel [PACKAGE]") }
    let session = try SMBSyntheticSession.load(args[2])
    let store = try JournalStore(path: join(session.fixtureRoot, "state"))
    let cfg = try session.configure(store)
    let factory = session.factory(expected: cfg.smbNamespace)
    let engine = TransferEngine(store: store, smbFactory: factory)
    engine.smbHook = { event, job in
      if opt("--barrier") == event.rawValue {
        FileHandle.standardError.write(Data("BARRIER_READY\n".utf8))
        guard FileHandle.standardInput.readData(ofLength: 1) == Data([71]) else {
          throw ShelfError.message("Synthetic barrier released without GO byte; preserve both sides")
        }
      }
      if opt("--crash") == event.rawValue { fflush(nil); _exit(87) }
      if opt("--stop") == event.rawValue { throw ShelfError.paused }
    }
    switch args[3] {
    case "sharing-proof":
      try output(smbSharingProof(session: session))
    case "coordinator":
      guard args.count >= 5 else { throw ShelfError.message("Missing coordinator action") }
      try output(smbCoordinatorProof(session: session, action: args[4]))
    case "scan":
      let remote = try factory(session.endpoint)
      try output(SMBScanner.scan(remote: remote, rootID: cfg.remote!.id))
    case "upload", "download":
      guard args.count >= 5 else { throw ShelfError.message("Missing synthetic package") }
      let side = args[3] == "upload" ? 0 : 1
      let packages: [ModelPackage]
      if side == 0 { packages = try Scanner.scan(cfg.local!) }
      else { packages = try SMBScanner.scan(remote: factory(session.endpoint), rootID: cfg.remote!.id) }
      guard let package = packages.first(where: { $0.name == args[4] }), package.size <= 32 * 1024 * 1024 else {
        throw ShelfError.message("Small synthetic package not found")
      }
      var job = TransferJob(source: side == 0 ? cfg.local! : cfg.remote!,
        destination: side == 0 ? cfg.remote! : cfg.local!, package: package, targetName: opt("--target"))
      job.sourceSide = side
      job.smb = SMBTransferBinding(endpoint: session.endpoint, namespace: cfg.smbNamespace!)
      try store.saveJob(job)
      try output(engine.run(job))
    case "recover", "reconcile", "cancel":
      guard var job = try store.jobs().last(where: { !$0.state.terminal }), job.smb?.endpoint == session.endpoint else {
        throw ShelfError.message("No pending synthetic SMB job")
      }
      if args[3] == "recover" { job = engine.run(job) }
      else if args[3] == "reconcile" {
        do { try engine.reconcilePublication(&job) } catch { /* Persisted state is the evidence. */ }
      } else {
        do {
          try engine.cancelTemporary(job)
          job = (try store.jobs().first(where: { $0.id == job.id })) ?? job
          job.state = .cancelled; try store.saveJob(job)
        }
        catch { job = (try store.jobs().first(where: { $0.id == job.id })) ?? job; job.error = error.localizedDescription }
      }
      try output(job)
    default: throw ShelfError.message("Unknown synthetic SMB operation")
    }
  case "capabilities":
    struct Report: Encodable {
      let path: String
      let volume: VolumeInfo
      let exclusiveRename: ExclusiveRenameSupport
      let scope = "Read-only volume capability query; no files created; not a transfer acceptance result"
    }
    let root = try LibraryRoot.capture(args[2])
    let fs = try root.openVerified()
    try output(Report(path: root.path, volume: fs.volume(), exclusiveRename: fs.exclusiveRenameSupport()))
  case "scan": try output(Scanner.scan(LibraryRoot.capture(args[2])))
  case "synthetic-member-recovery":
    // A source-preserving acceptance mode: never publish and never clean source.
    // Only an explicitly marked small APFS fixture under this checkout is allowed.
    guard args.count == 4, ["crash", "resume"].contains(args[3]) else {
      throw ShelfError.message("synthetic-member-recovery FIXTURE crash|resume")
    }
    let projectTests = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
      .appendingPathComponent(".test-data").resolvingSymlinksInPath().path
    let fixture = URL(fileURLWithPath: args[2]).resolvingSymlinksInPath().path
    guard fixture.hasPrefix(projectTests + "/") else {
      throw ShelfError.message("Synthetic recovery requires a project .test-data fixture")
    }
    let fixtureRoot = try SafeRoot(path: fixture)
    guard try fixtureRoot.volume().type == "apfs",
      try fixtureRoot.read("SYNTHETIC_RECOVERY", limit: 128)
        == Data("ModelShelf synthetic recovery v1\n".utf8)
    else { throw ShelfError.message("Missing local synthetic fixture marker") }
    let sourcePath = join(fixture, "source"), targetPath = join(fixture, "target")
    for name in ["source", "target", "state"] {
      let path = join(fixture, name)
      guard URL(fileURLWithPath: path).resolvingSymlinksInPath().path == path,
        try SafeRoot(path: path).volume().type == "apfs"
      else { throw ShelfError.message("Synthetic paths must be local APFS directories") }
    }
    let store = try JournalStore(path: join(fixture, "state"))
    let source = try LibraryRoot.capture(sourcePath)
    let sourceFS = try source.openVerified()
    let expectedMembers = ["a-first.bin", "b-second.bin", "c-tokenizer.json"]
    let modelStamp = try sourceFS.stamp("SyntheticModel")
    guard modelStamp.directory, modelStamp.device == source.stamp.device,
      try Set(sourceFS.names("SyntheticModel")) == Set(expectedMembers + ["empty"])
    else { throw ShelfError.message("Synthetic package layout mismatch") }
    for name in expectedMembers + ["empty"] {
      let stamp = try sourceFS.stamp("SyntheticModel/" + name)
      guard stamp.device == source.stamp.device,
        name == "empty" ? stamp.directory : stamp.regular
      else { throw ShelfError.message("Synthetic members must stay on the same local volume") }
    }
    guard try sourceFS.names("SyntheticModel/empty").isEmpty else {
      throw ShelfError.message("Synthetic empty directory is not empty")
    }
    let job: TransferJob
    if args[3] == "crash" {
      guard try store.jobs().isEmpty else { throw ShelfError.message("Fixture already has a job") }
      let target = try LibraryRoot.capture(targetPath)
      let package = try Scanner.inspect(source,
        spec: PackageSpec(name: "SyntheticModel", paths: ["SyntheticModel"], directory: true), fs: sourceFS)
      job = TransferJob(source: source, destination: target, package: package)
    } else {
      guard let pending = try store.jobs().last else { throw ShelfError.message("No synthetic job") }
      job = pending
    }
    guard job.source.path == sourcePath, job.destination.path == targetPath,
      job.source.volume.type == "apfs", job.destination.volume.type == "apfs",
      job.package.name == "SyntheticModel", job.targetName == "SyntheticModel",
      job.package.spec.directory, job.package.spec.paths == ["SyntheticModel"],
      job.package.size <= 32 * 1024 * 1024,
      !job.published, job.cleaned.isEmpty, !job.state.terminal
    else { throw ShelfError.message("Synthetic source-preserving job scope mismatch") }
    let targetFS = try job.destination.openVerified()
    guard !(try targetFS.exists(job.targetName)) else {
      throw ShelfError.message("Synthetic recovery refuses an already published or conflicting target")
    }
    if job.publishIntent, !(try targetFS.exists(job.payload)) {
      throw ShelfError.message("Synthetic recovery cannot reconcile a missing publication payload")
    }
    struct MemberTrace: Encodable {
      let event: String
      let member: String?
      let memberBytes: UInt64?
      let completedBytes: UInt64
      let reused: [String]
    }
    let engine = probeEngine(store)
    engine.hook = { event, current in
      if event == .copyChunk || event == .afterFile || event == .beforePublish {
        let trace = MemberTrace(event: event.rawValue, member: current.currentMember,
          memberBytes: current.currentMemberBytes, completedBytes: current.completedBytes,
          reused: current.reused)
        let data = try JSONEncoder().encode(trace)
        FileHandle.standardOutput.write(data)
        FileHandle.standardOutput.write(Data([10]))
      }
      if args[3] == "crash", event == .copyChunk,
        current.currentMember == "b-second.bin", current.hashes["a-first.bin"] != nil {
        _exit(99)
      }
      if event == .beforePublish { throw ShelfError.paused }
      if event == .beforeCleanup {
        throw ShelfError.message("Synthetic acceptance forbids source cleanup")
      }
    }
    let result = engine.run(job)
    try output(result)
    guard !result.published, result.cleaned.isEmpty else {
      throw ShelfError.message("Synthetic recovery crossed source-preserving boundary")
    }
    exit(args[3] == "resume" && result.state == .paused ? 0 : 1)
  case "move":
    guard args.count >= 6 else { throw ShelfError.message("Missing move arguments") }
    let store = try JournalStore(path: args[4])
    let configuration = try store.loadConfig()
    let roots = [configuration.local, configuration.remote].compactMap { $0 }
    let source = try roots.first(where: { $0.path == args[2] }) ?? LibraryRoot.capture(args[2])
    let target = try roots.first(where: { $0.path == args[3] }) ?? LibraryRoot.capture(args[3])
    guard let package = try Scanner.scan(source).first(where: { $0.name == args[5] }) else {
      throw ShelfError.message("Package not found")
    }
    let engine = probeEngine(store)
    let control = TaskControl()
    var executed = false
    if let reserve = opt("--reserve-bytes").flatMap(UInt64.init) { engine.reserveBytes = reserve }
    engine.hook = { event, job in
      if opt("--crash") == event.rawValue {
        FileHandle.standardOutput.write(
          Data("INTENTIONAL_PROCESS_EXIT event=\(event.rawValue) job=\(job.id)\n".utf8))
        fflush(stdout)
        _exit(99)
      }
      if opt("--pause") == event.rawValue { control.pause() }
      if opt("--cancel") == event.rawValue { control.cancel() }
      // Acceptance fault injection, always explicit on the command line.
      if opt("--fail-at") == event.rawValue {
        throw ShelfError.posix("合成验收注入：\(event.rawValue) 处 I/O 失败", EIO)
      }
      // Run an external command once at an event (for example to alter a
      // staged file through another mount) and wait for it.
      if opt("--exec-at") == event.rawValue, let command = opt("--exec"), !executed {
        executed = true
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", command]
        var environment = ProcessInfo.processInfo.environment
        environment["MS_PAYLOAD"] = join(job.destination.path, job.payload)
        environment["MS_SOURCE"] = job.source.path
        process.environment = environment
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
          throw ShelfError.message("--exec command failed")
        }
      }
      if event == .afterCleanupMember, let count = opt("--fail-after-cleaned").flatMap(Int.init),
        job.cleaned.count >= count {
        throw ShelfError.posix("合成验收注入：部分源成员清理后 I/O 失败", EIO)
      }
    }
    let start = ProcessInfo.processInfo.systemUptime
    let result = engine.run(
      TransferJob(source: source, destination: target, package: package), control: control)
    try output(result)
    print("totalSeconds=\(ProcessInfo.processInfo.systemUptime-start)")
    exit(result.state == .completed || result.state == .paused ? 0 : 1)
  case "recover":
    let store = try JournalStore(path: args[2])
    guard let job = try store.jobs().last(where: { !$0.state.terminal }) else {
      throw ShelfError.message("No pending job")
    }
    let result = probeEngine(store).run(job)
    try output(result)
    exit(result.state == .completed ? 0 : 1)
  case "check-rebind":
    guard args.count >= 4 else { throw ShelfError.message("Missing new mount path") }
    let store = try JournalStore(path: args[2])
    guard let job = try store.jobs().last else { throw ShelfError.message("No job") }
    let selected = try LibraryRoot.capture(args[3])
    _ = try selected.openVerified()
    let allowed = job.destination.canRebind(to: selected)
    try output(["allowed": allowed, "actualSMB": selected.isSMB])
    exit(allowed ? 0 : 1)
  case "loaded":
    // Read-only: which packages under a directory a running program has probably loaded.
    let root = try LibraryRoot.capture(args[2])
    let started = Date()
    let runtimes = RuntimeScanner.scan()
    var lines = runtimes.map { "runtime \($0.name) pid \($0.pid) \($0.footprint >> 20) MiB" }
    for package in try Scanner.scan(root) {
      let share = FileCache.residentShare(of: package, root: root.path)
      let who = share >= 0.8 ? RuntimeScanner.ranked(runtimes, for: root.path + "/" + (package.spec.paths.first ?? "")).first?.name ?? "-" : "-"
      lines.append("\(Int(share * 100))% \(who) | \(package.name)")
    }
    lines.append("seconds \(Date().timeIntervalSince(started))")
    try output(lines)
  case "purge-recycled":
    let root = try LibraryRoot.capture(args[2])
    guard let mirror = NASRecycleBin.mirror(of: root) else { throw ShelfError.message("不是 SMB 位置") }
    try output(["mirror": [mirror], "removed": NASRecycleBin.purge(mirror: mirror)])
  case "trash", "delete-permanent":
    guard args.count >= 5 else { throw ShelfError.message("Missing trash arguments") }
    let root = try LibraryRoot.capture(args[2])
    let store = try JournalStore(path: args[3])
    guard let package = try Scanner.scan(root).first(where: { $0.name == args[4] }) else {
      throw ShelfError.message("Package not found")
    }
    let record = DeletionService(store: store).delete(
      DeletionRecord(root: root, package: package, permanent: args[1] == "delete-permanent"))
    try output(record)
    exit(record.error == nil ? 0 : 1)
  case "restore":
    guard args.count >= 4 else { throw ShelfError.message("Missing restore arguments") }
    let service = DeletionService(store: try JournalStore(path: args[3]))
    guard let record = try service.records().last else {
      throw ShelfError.message("No deletion record")
    }
    try output(service.restore(record))
  default: throw ShelfError.message("Unknown probe command")
  }
} catch {
  fputs("\(error.localizedDescription)\n", stderr)
  exit(1)
}
