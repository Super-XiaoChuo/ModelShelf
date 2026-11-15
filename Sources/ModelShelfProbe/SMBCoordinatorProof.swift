import Foundation
import ModelShelfCore
import ModelShelfDesktop

/// Exercises the actual desktop coordinator against an already persisted,
/// isolated SMB job. The caller owns the real loopback server and session.
/// No protocol mocks, replacement journals, or implicit cleanup are introduced.
func smbCoordinatorProof(session: SMBSyntheticSession, action: String) throws -> TransferJob {
  guard Thread.isMainThread,
    ["restart", "pause", "cancel", "rename", "resume", "continue"].contains(action)
  else { throw ShelfError.message("Coordinator proof requires the main thread and a supported action") }
  try session.endpoint.validate()
  let project = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    .resolvingSymlinksInPath().path
  let fixture = URL(fileURLWithPath: session.fixtureRoot).standardizedFileURL
  guard fixture.path.hasPrefix(project + "/.test-data/smb-loopback-v3/run-"),
    fixture.path == session.fixtureRoot, fixture.resolvingSymlinksInPath() == fixture,
    session.endpoint.user == "fixture", session.endpoint.domain == "WORKGROUP",
    session.endpoint.share == "modelshelf_fixture", session.endpoint.rootPath.isEmpty
  else { throw ShelfError.message("Coordinator proof requires an isolated synthetic session") }
  let fixtureRoot = try SafeRoot(path: session.fixtureRoot)
  guard try fixtureRoot.volume().type == "apfs",
    try fixtureRoot.read("SYNTHETIC_SESSION", limit: 128)
      == Data("ModelShelf synthetic SMB production v3\n".utf8)
  else { throw ShelfError.message("Coordinator proof synthetic marker missing") }
  for name in ["local", "state", "state/jobs"] {
    let path = join(session.fixtureRoot, name)
    guard URL(fileURLWithPath: path).resolvingSymlinksInPath().path == path,
      try SafeRoot(path: path).volume().type == "apfs"
    else { throw ShelfError.message("Coordinator proof directory escapes the synthetic root") }
  }
  let store = try JournalStore(path: join(session.fixtureRoot, "state"))
  let config = try store.loadConfig()
  guard config.smbEndpoint == session.endpoint,
    let namespace = config.smbNamespace, namespace.isUsable,
    let local = config.local, local.path == join(session.fixtureRoot, "local"),
    let remote = config.remote, remote.path == session.endpoint.displayPath,
    remote.volume.type == "smb-direct"
  else { throw ShelfError.message("Coordinator proof needs the existing bound SMB configuration") }
  let recorded = try store.jobs()
  // Coordinator startup normalizes every nonterminal journal. Validate all of
  // them before constructing it, not only the job selected for this action.
  for job in recorded {
    guard let binding = job.smb, binding.endpoint == session.endpoint,
      binding.namespace == namespace, binding.remoteSide == 1,
      job.package.size <= 32 * 1024 * 1024,
      (job.sourceSide == 0 && job.source.id == local.id && job.source.path == local.path
        && job.destination.id == remote.id && job.destination.path == remote.path)
        || (job.sourceSide == 1 && job.source.id == remote.id && job.source.path == remote.path
          && job.destination.id == local.id && job.destination.path == local.path)
    else { throw ShelfError.message("Coordinator proof journal is outside the bound synthetic pair") }
  }
  let pending = recorded.filter {
    !$0.state.terminal && ($0.publishIntent || $0.state == .publicationUnknown
      || $0.smb?.phase == .intentPersisted || $0.smb?.phase == .unknown
      || $0.published || $0.state == .cleanupPending)
  }
  guard pending.count == 1, let original = pending.first else {
    throw ShelfError.message("Coordinator proof requires exactly one pending publication journal")
  }
  let model = try Coordinator(store: store, smbFactory: session.factory(expected: namespace))
  // UI alerts are observable through state and errors, without polluting the
  // JSON-only stdout consumed by the acceptance runner.
  var alert: String?
  model.errorHandler = { alert = $0 }
  model.noticeHandler = { _ in }
  guard let started = model.jobs.first(where: { $0.id == original.id }) else {
    throw ShelfError.message("Coordinator startup lost the pending journal")
  }
  if action == "continue" {
    guard started.published, started.state == .cleanupPending else {
      throw ShelfError.message("Coordinator continue requires a verified target with pending source cleanup")
    }
    model.resume(started)
  } else {
    guard !started.published, started.state == .publicationUnknown,
      started.publishIntent, started.smb?.publishAttempts == original.smb?.publishAttempts
    else { throw ShelfError.message("Coordinator restart downgraded or changed unknown publication") }
    switch action {
    case "restart": break
    case "pause": model.pause(started)
    case "cancel": model.cancel(started)
    case "rename": model.resume(started, targetName: started.targetName + "-ForbiddenRename")
    case "resume": model.resume(started)
    default: throw ShelfError.message("Unsupported coordinator proof action")
    }
  }
  let deadline = ProcessInfo.processInfo.systemUptime + 20
  while model.activeID != nil || !model.finishingJobs.isEmpty {
    guard ProcessInfo.processInfo.systemUptime < deadline else {
      model.control?.pause()
      throw ShelfError.message("Coordinator proof timed out after 20 seconds; journals and files retained")
    }
    if !RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.02)) {
      Thread.sleep(forTimeInterval: 0.005)
    }
  }
  guard let result = try store.jobs().first(where: { $0.id == original.id }),
    let visible = model.jobs.first(where: { $0.id == original.id }), result.state == visible.state,
    result.targetName == original.targetName,
    result.smb?.publishAttempts == original.smb?.publishAttempts,
    result.smb?.endpoint == original.smb?.endpoint,
    result.smb?.namespace == original.smb?.namespace
  else { throw ShelfError.message("Coordinator proof changed the original intent or failed to persist its state") }
  if action != "continue" {
    guard result.cleaned == original.cleaned,
      result.smb?.remoteCleaned == original.smb?.remoteCleaned,
      result.smb?.remoteTemporaryCleaned == original.smb?.remoteTemporaryCleaned,
      result.smb?.cleanupUncertain == original.smb?.cleanupUncertain
    else { throw ShelfError.message("Read-only coordinator action unexpectedly performed cleanup") }
    if action == "resume" {
      guard result.state == .publicationUnknown || (result.published && result.state == .cleanupPending) else {
        throw ShelfError.message("Coordinator resume lost unknown publication instead of reconciling read-only")
      }
    } else {
      guard result.state == .publicationUnknown, !result.published, result.publishIntent else {
        throw ShelfError.message("Coordinator action downgraded or cancelled unknown publication")
      }
    }
    if ["cancel", "rename"].contains(action), alert == nil {
      throw ShelfError.message("Unsafe coordinator action was not explicitly rejected")
    }
  }
  return result
}
