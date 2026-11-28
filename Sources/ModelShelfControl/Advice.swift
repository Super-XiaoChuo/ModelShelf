import Foundation

// What the app knows about this Mac, about how each model is used, and
// about newer versions of the models on Hugging Face, shared with the
// command line and AI tools by the `advice` request.

/// This Mac, read locally.
public struct HardwareInfo: Codable, Equatable {
  public var chip: String
  public var memoryBytes: UInt64
  public var performanceCores: Int?
  public var efficiencyCores: Int?
  public var gpuCores: Int?
  /// How much memory Metal recommends a GPU program to use at most: the
  /// practical ceiling for model weights on this Mac.
  public var gpuWorkingSetBytes: UInt64?
  public var macOS: String
  public init(
    chip: String, memoryBytes: UInt64, performanceCores: Int? = nil, efficiencyCores: Int? = nil,
    gpuCores: Int? = nil, gpuWorkingSetBytes: UInt64? = nil, macOS: String
  ) {
    self.chip = chip
    self.memoryBytes = memoryBytes
    self.performanceCores = performanceCores
    self.efficiencyCores = efficiencyCores
    self.gpuCores = gpuCores
    self.gpuWorkingSetBytes = gpuWorkingSetBytes
    self.macOS = macOS
  }
  /// What weights may take before they no longer fit: the Metal limit, or
  /// three quarters of the memory when Metal gives none.
  public var weightBudget: UInt64 { gpuWorkingSetBytes ?? memoryBytes / 4 * 3 }
}

/// How a model has been used since the app started keeping a record.
public struct UsageSummary: Codable, Equatable {
  /// Days on which a program had its files open or had probably loaded it.
  public var daysUsed30: Int
  public var daysUsed90: Int
  public var lastUsed: Date?
  /// The programs seen using it, most frequent first.
  public var apps: [String]
  /// Times it was brought back to the Mac, by the user and by AI tools.
  public var fetches: Int
  public var aiFetches: Int
  public var lastFetched: Date?
  public var aiRequests: Int
  /// Days on which ModelShelf was running and looked, in the last 30 and 90
  /// days: a model can only be called unused over days that were looked at.
  public var daysSampled30: Int?
  public var daysSampled90: Int?
  public init(
    daysUsed30: Int = 0, daysUsed90: Int = 0, lastUsed: Date? = nil, apps: [String] = [], fetches: Int = 0,
    aiFetches: Int = 0, lastFetched: Date? = nil, aiRequests: Int = 0, daysSampled30: Int? = nil, daysSampled90: Int? = nil
  ) {
    self.daysSampled30 = daysSampled30
    self.daysSampled90 = daysSampled90
    self.daysUsed30 = daysUsed30
    self.daysUsed90 = daysUsed90
    self.lastUsed = lastUsed
    self.apps = apps
    self.fetches = fetches
    self.aiFetches = aiFetches
    self.lastFetched = lastFetched
    self.aiRequests = aiRequests
  }
}

/// Where a model was downloaded from.
public struct ModelSource: Codable, Equatable {
  /// Hugging Face repository, "org/name".
  public var repo: String
  /// The commit the files on disk came from, when the download left a record.
  public var commit: String?
  /// "download-record": confirmed by the commit in the folder's download
  /// record; "manual": set by the user or an AI tool.
  public var how: String
  /// For a manual source: whether a file of the model matched a file of the
  /// repository (by SHA-256 or exact size). Until then nothing is updated in
  /// place on its word.
  public var verified: Bool?
  /// Models this one was made from, from its README (base_model).
  public var upstream: [String]
  public init(repo: String, commit: String? = nil, how: String, upstream: [String] = []) {
    self.repo = repo
    self.commit = commit
    self.how = how
    self.upstream = upstream
  }
  public var url: String { "https://huggingface.co/" + repo }
}

/// One thing the update check found about a model.
public struct UpdateFinding: Codable, Equatable {
  public enum Kind: String, Codable {
    /// Files of the model changed in its repository.
    case updated
    /// Its repository has a newer version of a weight file.
    case newerFile = "newer_file"
    /// The same author has a repository that looks like a newer version.
    case newerRepo = "newer_repo"
    /// The model it was made from has a newer version.
    case upstreamNewer = "upstream_newer"
    /// The repository changed, but only its README and other documents.
    case docsOnly = "docs_only"
    /// Same as the latest version.
    case current
    /// The repository needs a signed-in account to be checked.
    case loginNeeded = "login_needed"
  }
  public var kind: Kind
  /// The repository the finding is about (the newer one for newerRepo).
  public var repo: String
  public var commit: String?
  public var date: Date?
  /// Changed or new files, inside the model.
  public var files: [String]
  /// Size of the new version's weights, or of the changed files.
  public var bytes: UInt64?
  /// "hash" when files were compared by content, "size" when only sizes
  /// were known, "branch" when the local commit is the tip of another branch.
  public var comparedBy: String?
  /// Files the model has that the repository no longer has (renamed or
  /// split differently): updating in place would leave them behind.
  public var removed: [String]?
  /// Downloading needs a signed-in account that accepted the licence.
  public var gated: Bool?
  /// Inside a check only: whether a local weight matched a file of the
  /// repository. Never saved or sent.
  public var matched: Bool? = nil
  enum CodingKeys: String, CodingKey { case kind, repo, commit, date, files, bytes, comparedBy, removed, gated }
  public init(
    kind: Kind, repo: String, commit: String? = nil, date: Date? = nil, files: [String] = [],
    bytes: UInt64? = nil, comparedBy: String? = nil
  ) {
    self.kind = kind
    self.repo = repo
    self.commit = commit
    self.date = date
    self.files = files
    self.bytes = bytes
    self.comparedBy = comparedBy
  }
  /// Whether this is a newer version for certain, not a guess from names.
  public var certain: Bool { (kind == .updated && comparedBy != "size") || kind == .newerFile }
  /// Up to date as far as could be told: equal sizes alone do not say so.
  public var unsure: Bool { (kind == .current || kind == .docsOnly) && comparedBy == "size" }
  public var isNews: Bool { kind != .current && kind != .docsOnly && kind != .loginNeeded }
  /// What "ignore this version" remembers.
  public var ignoreKey: String { kind.rawValue + ":" + repo + "@" + (commit ?? files.joined(separator: ",")) }
}

/// The app's suggestion for one model.
public struct UpgradeAdvice: Codable, Equatable {
  public enum Level: String, Codable { case upgrade, consider, skip }
  public var level: Level
  public var reasons: [String]
  /// A command that downloads the new version, for the user to run.
  public var command: String?
  public init(level: Level, reasons: [String], command: String? = nil) {
    self.level = level
    self.reasons = reasons
    self.command = command
  }
}

public struct ModelAdvice: Codable, Equatable {
  public var name: String
  /// "mac" or "nas".
  public var side: String
  public var relativePath: String
  public var path: String
  public var sizeBytes: UInt64
  /// Total size of the weight files.
  public var weightsBytes: UInt64
  public var source: ModelSource?
  public var findings: [UpdateFinding]
  public var advice: UpgradeAdvice?
  public var usage: UsageSummary
  /// Also on the other side, the same files (kept when brought back).
  public var alsoOnOtherSide: Bool
  public init(
    name: String, side: String, relativePath: String, path: String, sizeBytes: UInt64, weightsBytes: UInt64,
    source: ModelSource?, findings: [UpdateFinding], advice: UpgradeAdvice?, usage: UsageSummary,
    alsoOnOtherSide: Bool = false
  ) {
    self.name = name
    self.side = side
    self.relativePath = relativePath
    self.path = path
    self.sizeBytes = sizeBytes
    self.weightsBytes = weightsBytes
    self.source = source
    self.findings = findings
    self.advice = advice
    self.usage = usage
    self.alsoOnOtherSide = alsoOnOtherSide
  }
}

public struct AdviceInfo: Codable, Equatable {
  public var hardware: HardwareInfo
  public var macFreeBytes: UInt64?
  public var nasFreeBytes: UInt64?
  /// When the app started keeping the usage record.
  public var usageSince: Date?
  public var lastCheck: Date?
  public var checking: Bool
  /// "off", "daily" or "weekly".
  public var updateChecks: String
  public var models: [ModelAdvice]
  public init(
    hardware: HardwareInfo, macFreeBytes: UInt64?, nasFreeBytes: UInt64?, usageSince: Date?, lastCheck: Date?,
    checking: Bool, updateChecks: String, models: [ModelAdvice]
  ) {
    self.hardware = hardware
    self.macFreeBytes = macFreeBytes
    self.nasFreeBytes = nasFreeBytes
    self.usageSince = usageSince
    self.lastCheck = lastCheck
    self.checking = checking
    self.updateChecks = updateChecks
    self.models = models
  }
}
