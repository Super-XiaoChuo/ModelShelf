import Foundation

// The local control interface of ModelShelf: AI tools and the `modelshelf`
// command send one JSON request per connection over a Unix socket that only
// the current user can open, and the app answers with one JSON reply. The
// app does every move itself, with the same checks as a drag in its window.

public let controlProtocolVersion = 1

/// How much the app lets AI tools and the command line do.
public enum AIAccess: String, Codable, CaseIterable {
  /// Only `status` answers, so the command line can say where to turn it on.
  case off
  /// Look only: list, where, jobs, space.
  case read
  /// Also bring models back to the Mac and cancel tasks AI tools started.
  case fetch
  /// Also move models to the NAS; every such request is confirmed in the app.
  case all
  public static let standard = AIAccess.fetch
  public func allows(_ needed: AIAccess) -> Bool { rank >= needed.rank }
  private var rank: Int {
    switch self {
    case .off: return 0
    case .read: return 1
    case .fetch: return 2
    case .all: return 3
    }
  }
}

public struct ControlRequest: Codable, Equatable {
  public var v = controlProtocolVersion
  public var op: String
  /// Who asks, shown on the task ("Claude Code", "命令行").
  public var client: String?
  public var query: String?
  public var paths: [String]?
  public var side: String?
  public var to: String?
  public var id: String?
  public var all: Bool?
  /// The caller's working folder, for relative paths.
  public var cwd: String?
  /// set_source: the Hugging Face repository ("org/name" or a link).
  public var repo: String?
  /// advice: look for updates first.
  public var refresh: Bool?
  public init(
    op: String, client: String? = nil, query: String? = nil, paths: [String]? = nil,
    side: String? = nil, to: String? = nil, id: String? = nil, all: Bool? = nil, cwd: String? = nil,
    repo: String? = nil, refresh: Bool? = nil
  ) {
    self.repo = repo
    self.refresh = refresh
    self.cwd = cwd
    self.op = op
    self.client = client
    self.query = query
    self.paths = paths
    self.side = side
    self.to = to
    self.id = id
    self.all = all
  }
}

/// Error codes a reply can carry.
public enum ControlCode {
  public static let disabled = "disabled", forbidden = "forbidden", denied = "denied",
    notFound = "not_found", ambiguous = "ambiguous", notManaged = "not_managed",
    otherLocation = "other_location", offline = "offline", busy = "busy", inUse = "in_use",
    notMovable = "not_movable", badRequest = "bad_request", notReady = "not_ready",
    alreadyThere = "already_there", internalError = "internal", needsUser = "needs_user",
    pendingConfirmation = "pending_confirmation", noSpace = "no_space", conflict = "conflict",
    /// The model is on the Mac, but the path asked for is not there.
    pathMissing = "path_missing",
    /// The user has not turned on the update check.
    updatesOff = "updates_off"
}

public struct ControlReply: Codable {
  public var ok: Bool
  public var code: String?
  public var error: String?
  public var hint: String?
  public var status: StatusInfo?
  public var models: [ModelInfo]?
  public var results: [EnsureResult]?
  public var job: JobInfo?
  public var jobs: [JobInfo]?
  public var space: SpaceInfo?
  /// A move to the NAS waiting for the user's answer in the app.
  public var request: ApprovalInfo?
  /// This Mac, how models are used, and newer versions found.
  public var advice: AdviceInfo?
  /// Where a model came from, as just set.
  public var source: ModelSource?
  public init(ok: Bool = true) { self.ok = ok }
  public static func failure(_ code: String, _ error: String, hint: String? = nil, models: [ModelInfo]? = nil, job: JobInfo? = nil) -> ControlReply {
    var reply = ControlReply(ok: false)
    reply.code = code
    reply.error = error
    reply.hint = hint
    reply.models = models
    reply.job = job
    return reply
  }
}

public struct LocationInfo: Codable, Equatable {
  public var id: String, name: String, path: String, current: Bool
  public init(id: String, name: String, path: String, current: Bool) {
    self.id = id
    self.name = name
    self.path = path
    self.current = current
  }
}

public struct SideInfo: Codable, Equatable {
  public var path: String
  public var online: Bool
  public var status: String
  public var models: Int
  public var freeBytes: UInt64?
  public var totalBytes: UInt64?
  public init(path: String, online: Bool, status: String, models: Int, freeBytes: UInt64?, totalBytes: UInt64?) {
    self.path = path
    self.online = online
    self.status = status
    self.models = models
    self.freeBytes = freeBytes
    self.totalBytes = totalBytes
  }
}

public struct StatusInfo: Codable {
  public var app: String
  public var version: String
  public var protocolVersion: Int
  public var access: String
  public var mac: SideInfo?
  /// The NAS location the app shows and moves to now.
  public var nas: SideInfo?
  public var locations: [LocationInfo]
  public var activeJobs: Int
  /// False until both shelves have been read once since the app started.
  public var ready: Bool
  public init(
    app: String, version: String, access: String, mac: SideInfo?, nas: SideInfo?,
    locations: [LocationInfo], activeJobs: Int, ready: Bool
  ) {
    self.app = app
    self.version = version
    protocolVersion = controlProtocolVersion
    self.access = access
    self.mac = mac
    self.nas = nas
    self.locations = locations
    self.activeJobs = activeJobs
    self.ready = ready
  }
}

public struct ModelInfo: Codable, Equatable {
  public var id: String
  public var name: String
  /// "mac" or "nas".
  public var side: String
  /// The name of the NAS location; nil on the Mac.
  public var location: String?
  /// Where it is now, absolute.
  public var path: String
  /// Path inside the library; the same on both sides.
  public var relativePath: String
  public var sizeBytes: UInt64
  public var kind: String
  public var files: Int
  public var movable: Bool
  public var issues: [String]
  public var inUseBy: [String]
  public var maybeLoadedBy: [String]
  public var jobID: String?
  public var jobState: String?
  public init(
    id: String, name: String, side: String, location: String?, path: String, relativePath: String,
    sizeBytes: UInt64, kind: String, files: Int, movable: Bool, issues: [String],
    inUseBy: [String] = [], maybeLoadedBy: [String] = [], jobID: String? = nil, jobState: String? = nil
  ) {
    self.id = id
    self.name = name
    self.side = side
    self.location = location
    self.path = path
    self.relativePath = relativePath
    self.sizeBytes = sizeBytes
    self.kind = kind
    self.files = files
    self.movable = movable
    self.issues = issues
    self.inUseBy = inUseBy
    self.maybeLoadedBy = maybeLoadedBy
    self.jobID = jobID
    self.jobState = jobState
  }
}

public struct JobInfo: Codable, Equatable {
  public var id: String
  public var model: String
  /// "mac" or "nas".
  public var from: String
  public var to: String
  public var state: String
  public var stateLabel: String
  /// No more work will happen without someone acting (done, cancelled,
  /// failed, paused, waiting for a check).
  public var finished: Bool
  public var succeeded: Bool
  /// Finished without completing: paused, failed, or waiting for a check
  /// or a decision in the app.
  public var needsUser: Bool
  /// The model is at `targetPath` (done, or placed with the originals still
  /// to delete).
  public var placed: Bool
  public var bytesDone: UInt64
  public var bytesTotal: UInt64
  /// While the copy is read back and checked: how much has been checked.
  public var verifiedBytes: UInt64?
  /// Copy speed, or read-back speed while verifying.
  public var bytesPerSecond: Double
  public var error: String?
  public var requestedBy: String?
  /// Where the model will be (or is) once the task completes.
  public var targetPath: String
  public var created: Date
  public var updated: Date
  public init(
    id: String, model: String, from: String, to: String, state: String, stateLabel: String,
    finished: Bool, succeeded: Bool, needsUser: Bool, placed: Bool, bytesDone: UInt64, bytesTotal: UInt64, bytesPerSecond: Double,
    error: String?, requestedBy: String?, targetPath: String, created: Date, updated: Date, verifiedBytes: UInt64? = nil
  ) {
    self.verifiedBytes = verifiedBytes
    self.id = id
    self.model = model
    self.from = from
    self.to = to
    self.state = state
    self.stateLabel = stateLabel
    self.finished = finished
    self.succeeded = succeeded
    self.needsUser = needsUser
    self.placed = placed
    self.bytesDone = bytesDone
    self.bytesTotal = bytesTotal
    self.bytesPerSecond = bytesPerSecond
    self.error = error
    self.requestedBy = requestedBy
    self.targetPath = targetPath
    self.created = created
    self.updated = updated
  }
}

public struct EnsureResult: Codable, Equatable {
  /// What was asked for, as given.
  public var input: String
  /// "local" (already on the Mac), "started" (a task now brings it back),
  /// "moving" (a task for it already exists), or "failed".
  public var status: String
  public var model: ModelInfo?
  public var job: JobInfo?
  public var code: String?
  public var error: String?
  public var hint: String?
  /// Where the model is, or will be, on the Mac when that is not the path
  /// asked for (loose files arrive in a folder named after the model).
  public var actualPath: String?
  public init(input: String, status: String, model: ModelInfo? = nil, job: JobInfo? = nil, code: String? = nil, error: String? = nil, hint: String? = nil) {
    self.input = input
    self.status = status
    self.model = model
    self.job = job
    self.code = code
    self.error = error
    self.hint = hint
  }
}

/// A move to the NAS that the user has to allow in the app.
public struct ApprovalInfo: Codable, Equatable {
  public var id: String
  /// "pending", "allowed", "denied" or "expired".
  public var state: String
  public var model: String
  public var client: String
  /// The task, once the user allowed it and the move was queued.
  public var job: JobInfo?
  /// Why the move did not start after all (checks run again after the answer).
  public var error: String?
  public init(id: String, state: String, model: String, client: String, job: JobInfo? = nil, error: String? = nil) {
    self.id = id
    self.state = state
    self.model = model
    self.client = client
    self.job = job
    self.error = error
  }
}

public struct VolumeSpace: Codable, Equatable {
  public var path: String, freeBytes: UInt64, totalBytes: UInt64
  public init(path: String, freeBytes: UInt64, totalBytes: UInt64) {
    self.path = path
    self.freeBytes = freeBytes
    self.totalBytes = totalBytes
  }
}

public struct SpaceInfo: Codable {
  public var mac: VolumeSpace?
  public var nas: VolumeSpace?
  /// Mac models that could go to the NAS: not in use, not loaded, largest first.
  public var suggestions: [ModelInfo]
  public init(mac: VolumeSpace?, nas: VolumeSpace?, suggestions: [ModelInfo]) {
    self.mac = mac
    self.nas = nas
    self.suggestions = suggestions
  }
}

public enum ControlJSON {
  public static func encoder(pretty: Bool = false) -> JSONEncoder {
    let e = JSONEncoder()
    e.dateEncodingStrategy = .iso8601
    e.outputFormatting = pretty ? [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes] : [.sortedKeys, .withoutEscapingSlashes]
    return e
  }
  public static func decoder() -> JSONDecoder {
    let d = JSONDecoder()
    d.dateDecodingStrategy = .iso8601
    return d
  }
}

/// Where a model came from when a move placed it under another path (shard
/// groups and hand-registered files arrive in a folder of the model's name).
public struct MoveOrigin: Codable, Equatable {
  public var sourceRoot: String
  public var sourcePaths: [String]
  public var destinationRoot: String
  public var target: String
  public var date: Date
  public init(sourceRoot: String, sourcePaths: [String], destinationRoot: String, target: String, date: Date = Date()) {
    self.sourceRoot = sourceRoot
    self.sourcePaths = sourcePaths
    self.destinationRoot = destinationRoot
    self.target = target
    self.date = date
  }
}

/// A small summary the app writes to `<state>/ai-index.json` after every scan
/// and move, so the Claude Code hook can check paths without contacting the
/// app or reading the full scan caches.
public struct AIIndex: Codable, Equatable {
  public struct Model: Codable, Equatable {
    public var name: String
    /// Where it is inside the library (a folder, or a file).
    public var target: String
    /// The files and folders it is made of, inside the library.
    public var paths: [String]
    public var size: UInt64
    public init(name: String, target: String, paths: [String], size: UInt64) {
      self.name = name
      self.target = target
      self.paths = paths
      self.size = size
    }
  }
  public struct Shelf: Codable, Equatable {
    public var id: String
    public var name: String
    public var path: String
    /// The NAS location the app moves to now; always true for the Mac.
    public var current: Bool
    public var models: [Model]
    public init(id: String, name: String, path: String, current: Bool, models: [Model]) {
      self.id = id
      self.name = name
      self.path = path
      self.current = current
      self.models = models
    }
  }
  public struct Moving: Codable, Equatable {
    public var job: String
    public var model: String
    public var paths: [String]
    public var target: String
    /// "mac" or "nas".
    public var to: String
    public init(job: String, model: String, paths: [String], target: String, to: String) {
      self.job = job
      self.model = model
      self.paths = paths
      self.target = target
      self.to = to
    }
  }
  public var version = 1
  public var updated = Date()
  /// The app bundle and the `modelshelf` command inside it.
  public var app: String?
  public var cli: String?
  public var access: String
  public var mac: Shelf?
  /// Every saved NAS location, the current one first.
  public var nas: [Shelf]
  public var origins: [MoveOrigin]
  public var moving: [Moving]
  public init(app: String?, cli: String?, access: String, mac: Shelf?, nas: [Shelf], origins: [MoveOrigin], moving: [Moving]) {
    self.app = app
    self.cli = cli
    self.access = access
    self.mac = mac
    self.nas = nas
    self.origins = origins
    self.moving = moving
  }
}

/// Comparing paths the way APFS and SMB shares do: case-insensitive, with
/// composed and decomposed accents the same.
public enum PathKey {
  public static func normal(_ text: String) -> String {
    text.precomposedStringWithCanonicalMapping.lowercased()
  }
  public static func components(_ path: String) -> [String] {
    path.split(separator: "/").map(String.init).filter { !$0.isEmpty && $0 != "." }
  }
  /// `path` inside `root` (both absolute), as a relative path; nil when it is
  /// not inside (or is the root itself).
  public static func relative(_ path: String, under root: String) -> String? {
    let p = components(path), r = components(root)
    guard p.count > r.count else { return nil }
    for (a, b) in zip(p, r) where normal(a) != normal(b) { return nil }
    return p[r.count...].joined(separator: "/")
  }
  /// `relative` is `place` or inside it (both relative to the same library).
  public static func covers(_ place: String, _ relative: String) -> Bool {
    let a = components(place).map(normal), b = components(relative).map(normal)
    return !a.isEmpty && b.count >= a.count && Array(b[0..<a.count]) == a
  }
  /// "/System/Volumes/Data/Users/…" and "/Users/…" are the same place, and so
  /// are "/tmp" and "/private/tmp"; links in the part of the path that exists
  /// are followed, the way library folders are stored.
  public static func canonical(_ path: String) -> String {
    var path = (path as NSString).expandingTildeInPath
    if path.hasPrefix("/System/Volumes/Data/") { path = String(path.dropFirst("/System/Volumes/Data".count)) }
    path = (path as NSString).standardizingPath
    var existing = path, rest = [String]()
    while existing != "/", !existing.isEmpty, !FileManager.default.fileExists(atPath: existing) {
      rest.insert((existing as NSString).lastPathComponent, at: 0)
      existing = (existing as NSString).deletingLastPathComponent
    }
    let resolved = URL(fileURLWithPath: existing.isEmpty ? "/" : existing).resolvingSymlinksInPath().standardizedFileURL.path
    return rest.reduce(resolved) { ($0 as NSString).appendingPathComponent($1) }
  }
  /// The part of `relative` below `place`, when `covers(place, relative)`.
  public static func remainder(_ relative: String, below place: String) -> String {
    components(relative).dropFirst(components(place).count).joined(separator: "/")
  }
}
