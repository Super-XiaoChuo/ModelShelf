import Foundation
import ModelShelfControl
import ModelShelfCore

/// What `hf download --local-dir` leaves in a model folder: the commit each
/// file came from and its etag (the SHA-256 for large files, the git blob id
/// for small ones), and the file list of that commit.
public struct LocalDownload: Equatable {
  public struct File: Equatable {
    public var size: UInt64
    /// From the download record: 64 hex digits = SHA-256, 40 = git blob id.
    public var etag: String?
    public var sha256: String?
    public var blob: String?
  }
  /// The commit most files came from; nil when the folder has no record.
  public var commit: String?
  /// A folder level some tools add, named after the commit ("<commit>/…").
  public var prefix: String?
  /// Files of the model by their path in the repository (prefix removed),
  /// without the hidden download records.
  public var files: [String: File]
  /// Repositories named in the README, the model's own most likely first.
  public var mentioned: [String]
  /// base_model from the README.
  public var upstream: [String]
  /// Each member's path in the repository, by its path in the library.
  public var paths: [String: String] = [:]
  /// For loose files: the folder `--local-dir` pointed at, in the library.
  public var localDir: String? = nil
}

public enum HFLocal {
  static let metadata = try! NSRegularExpression(pattern: #"^(?:(.+)/)?\.cache/huggingface/download/(.+)\.metadata$"#)
  static let trees = try! NSRegularExpression(pattern: #"^(?:(.+)/)?\.cache/huggingface/trees/([0-9a-f]{40})\.json$"#)
  static func groups(_ regex: NSRegularExpression, _ text: String) -> [String?]? {
    let ns = text as NSString
    guard let m = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return nil }
    return (1..<m.numberOfRanges).map { m.range(at: $0).location == NSNotFound ? nil : ns.substring(with: m.range(at: $0)) }
  }
  static func hidden(_ relative: String) -> Bool { relative.split(separator: "/").contains { $0.hasPrefix(".") } }
  public static func isWeight(_ path: String) -> Bool {
    Scanner.isWeight((path as NSString).lastPathComponent) || (path as NSString).pathExtension.lowercased() == "bin"
  }
  static func isDocument(_ path: String) -> Bool {
    let name = (path as NSString).lastPathComponent.lowercased()
    let ext = (name as NSString).pathExtension
    return name.hasPrefix("readme") || name.hasPrefix("license") || name.hasPrefix("notice") || name == ".gitattributes"
      || ["md", "txt", "png", "jpg", "jpeg", "gif", "webp", "mp4", "mov", "webm", "pdf"].contains(ext)
  }

  /// Reads the download records of a package. `read` returns a small file of
  /// the library by its path there, or nil.
  public static func read(_ package: ModelPackage, read: (String) -> Data?) -> LocalDownload {
    var commits = [String: Int]()
    var records = [String: (prefix: String?, commit: String, etag: String, time: Double?)]()
    var treeFiles = [String: [String: [String: Any]]]()
    var paths = [String: String]()
    var localDir: String?
    func parseRecord(_ data: Data) -> (String, String, Double?)? {
      let lines = String(decoding: data.prefix(4096), as: UTF8.self).split(separator: "\n").map {
        $0.trimmingCharacters(in: .whitespaces)
      }
      guard lines.count >= 2, lines[0].count == 40, lines[0].allSatisfy(\.isHexDigit) else { return nil }
      return (lines[0], lines[1].trimmingCharacters(in: CharacterSet(charactersIn: "\"")), lines.count > 2 ? Double(lines[2]) : nil)
    }
    if package.spec.directory {
      for m in package.members {
        if let g = groups(metadata, m.relative), let file = g[1], let data = read(m.source),
          let (commit, etag, time) = parseRecord(data)
        {
          records[file] = (g[0], commit, etag, time)
          commits[commit, default: 0] += 1
        } else if let g = groups(trees, m.relative), let commit = g[1], m.stamp.size < 16 * 1024 * 1024,
          let data = read(m.source),
          let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let files = object["files"] as? [String: [String: Any]]
        {
          treeFiles[commit] = files
        }
      }
    } else {
      // A loose file: its record is under the folder --local-dir pointed at,
      // by the file's path in the repository. Look up from where it sits.
      for m in package.members {
        let parts = m.source.split(separator: "/").map(String.init)
        for depth in stride(from: parts.count - 1, through: 0, by: -1) {
          let folder = parts[0..<depth].joined(separator: "/"), inRepo = parts[depth...].joined(separator: "/")
          if let data = read(join(folder, ".cache/huggingface/download/\(inRepo).metadata")), let (commit, etag, time) = parseRecord(data) {
            records[inRepo] = (nil, commit, etag, time)
            commits[commit, default: 0] += 1
            paths[m.source] = inRepo
            localDir = localDir ?? folder
            break
          }
        }
      }
    }
    let commit = commits.max { $0.value == $1.value ? $0.key > $1.key : $0.value < $1.value }?.key
    // Files under a "<commit>/" folder are that commit's snapshot.
    let prefixes = Set(records.values.compactMap(\.prefix))
    let prefix = prefixes.count == 1 ? prefixes.first : nil
    let tree: [String: [String: Any]] = commit.flatMap { treeFiles[$0] } ?? [:]
    var files = [String: LocalDownload.File]()
    for m in package.members where !hidden(m.relative) {
      var path = package.spec.directory ? m.relative : (paths[m.source] ?? (m.source as NSString).lastPathComponent)
      if let prefix, path.hasPrefix(prefix + "/") { path = String(path.dropFirst(prefix.count + 1)) }
      paths[m.source] = path
      var file = LocalDownload.File(size: m.stamp.size)
      // As huggingface_hub does: a file changed after its record was written
      // is no longer what the record says.
      if let record = records[path], record.time.map({ Double(m.stamp.seconds) - 1 <= $0 }) ?? true {
        file.etag = record.etag
        if record.etag.count == 64 { file.sha256 = record.etag.lowercased() } else if record.etag.count == 40 { file.blob = record.etag }
      }
      if let entry = tree[path], (entry["size"] as? NSNumber)?.uint64Value == m.stamp.size {
        file.sha256 = file.sha256 ?? (entry["lfs_sha256"] as? String)
        file.blob = file.blob ?? (entry["blob_id"] as? String)
      }
      files[path] = file
    }
    var mentioned = [String](), upstream = [String]()
    let readme = package.members.first {
      let r = $0.relative.lowercased()
      return r == "readme.md" || (prefix.map { r == $0.lowercased() + "/readme.md" } ?? false)
    }
    if let readme, readme.stamp.size < 1024 * 1024, let data = read(readme.source) {
      (mentioned, upstream) = repositories(in: String(decoding: data, as: UTF8.self))
    }
    return LocalDownload(
      commit: commit, prefix: prefix, files: files, mentioned: mentioned, upstream: upstream, paths: paths, localDir: localDir)
  }

  static let repoPattern = #"[A-Za-z0-9][A-Za-z0-9_.-]{0,95}/[A-Za-z0-9][A-Za-z0-9_.-]{0,95}"#
  static let link = try! NSRegularExpression(pattern: #"huggingface\.co/(?:models/)?("# + repoPattern + ")")
  static let command = try! NSRegularExpression(
    pattern: #"(?:hf download|huggingface-cli download|from_pretrained\(|snapshot_download\(|load\(|--model[= ]|repo_id\s*=\s*|model_id\s*=\s*|model\s*=\s*)\s*["'`]?("# + repoPattern + ")")
  static let reserved: Set<String> = ["datasets", "spaces", "docs", "blog", "papers", "collections", "settings", "join", "login", "organizations", "api", "tasks"]
  /// Repository names in a README: links, download commands and code, and
  /// base_model in the front matter.
  public static func repositories(in text: String) -> (mentioned: [String], upstream: [String]) {
    var mentioned = [String](), upstream = [String]()
    func add(_ value: String, to list: inout [String]) {
      var repo = value.trimmingCharacters(in: CharacterSet(charactersIn: ".,;:)]}>\"'`"))
      for cut in ["/resolve/", "/blob/", "/tree/", "/raw/", "/discussions", "/commit/"] {
        if let r = repo.range(of: cut) { repo = String(repo[..<r.lowerBound]) }
      }
      let parts = repo.split(separator: "/")
      guard parts.count == 2, !reserved.contains(parts[0].lowercased()) else { return }
      let clean = repo.hasSuffix(".git") ? String(repo.dropLast(4)) : repo
      if !list.contains(where: { $0.lowercased() == clean.lowercased() }) { list.append(clean) }
    }
    if text.hasPrefix("---") {
      let lines = text.split(separator: "\n", omittingEmptySubsequences: false).dropFirst()
      var inBase = false
      for line in lines {
        if line.hasPrefix("---") { break }
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if line.hasPrefix("base_model:") {
          let value = line.dropFirst("base_model:".count).trimmingCharacters(in: .whitespaces)
          if value.isEmpty { inBase = true } else { add(value, to: &upstream); inBase = false }
        } else if inBase, trimmed.hasPrefix("- ") {
          add(String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces), to: &upstream)
        } else if !line.hasPrefix(" ") && !line.hasPrefix("-") {
          inBase = false
        }
      }
    }
    let ns = text as NSString
    for regex in [link, command] {
      for m in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
        add(ns.substring(with: m.range(at: 1)), to: &mentioned)
      }
    }
    return (mentioned, upstream)
  }
  /// Repositories to try for a folder: only names written in its README,
  /// those equal to the folder name first. Folder names are the user's own
  /// and are never sent.
  public static func candidates(folder: String, mentioned: [String], limit: Int = 8) -> [String] {
    let lower = folder.lowercased()
    var result = [String]()
    func add(_ repo: String) {
      if !result.contains(where: { $0.lowercased() == repo.lowercased() }) { result.append(repo) }
    }
    for repo in mentioned where repo.split(separator: "/").last?.lowercased() == lower { add(repo) }
    for repo in mentioned { add(repo) }
    return Array(result.prefix(limit))
  }
}

/// The parts of a model name that say which version it is, so that
/// "Qwen3.5-TTS-1.7B-bf16" is recognised as newer than "Qwen3-TTS-1.7B-bf16"
/// while sizes ("1.7B") and precisions ("bf16", "8bit") must match.
public struct NameShape: Equatable {
  /// The name with each version number replaced by "#".
  public var shape: String
  public var version: [Int]
  /// Text to search for: the longest part before or after the first version.
  public var search: String

  static let fixed = try! NSRegularExpression(
    pattern: #"^(\d+bit|q\d+(_k(_[msl])?)?|q\d+_\d|fp\d+|bf16|f16|f32|int\d+|(mx|nv)fp\d+|\d+(\.\d+)?[bmkt]|a\d+(\.\d+)?b|\d+hz|\d+steps?|\d+x|x\d+|\d+p|\d+k)$"#,
    options: [.caseInsensitive])
  static let plain = try! NSRegularExpression(pattern: #"^v?(\d+(?:\.\d+)*)$"#, options: [.caseInsensitive])
  static let named = try! NSRegularExpression(pattern: #"^([a-z]+)(\d+(?:\.\d+)*)$"#, options: [.caseInsensitive])

  public static func parse(_ name: String) -> NameShape? {
    var tokens = [String](), separators = [Character]()
    var current = ""
    for ch in name {
      if ch == "-" || ch == "_" || ch == " " {
        tokens.append(current)
        separators.append(ch)
        current = ""
      } else {
        current.append(ch)
      }
    }
    tokens.append(current)
    var version = [Int]()
    var shaped = [String]()
    var firstVersion: Int?
    for (i, token) in tokens.enumerated() {
      let ns = token as NSString
      let range = NSRange(location: 0, length: ns.length)
      if fixed.firstMatch(in: token, range: range) != nil {
        shaped.append(token.lowercased())
      } else if let m = plain.firstMatch(in: token, range: range) {
        version += ns.substring(with: m.range(at: 1)).split(separator: ".").compactMap { Int($0) }
        shaped.append("#")
        firstVersion = firstVersion ?? i
      } else if let m = named.firstMatch(in: token, range: range) {
        version += ns.substring(with: m.range(at: 2)).split(separator: ".").compactMap { Int($0) }
        shaped.append(ns.substring(with: m.range(at: 1)).lowercased() + "#")
        firstVersion = firstVersion ?? i
      } else {
        shaped.append(token.lowercased())
      }
    }
    guard let first = firstVersion, !version.isEmpty else { return nil }
    func text(_ range: Range<Int>) -> String {
      guard !range.isEmpty else { return "" }
      var out = tokens[range.lowerBound]
      for i in (range.lowerBound + 1)..<range.upperBound { out += String(separators[i - 1]) + tokens[i] }
      return out
    }
    // The version token keeps its letters ("Qwen" of "Qwen3") in the prefix.
    let lead = (named.firstMatch(in: tokens[first], range: NSRange(location: 0, length: (tokens[first] as NSString).length)))
      .map { (tokens[first] as NSString).substring(with: $0.range(at: 1)) } ?? ""
    let before = text(0..<first) + (first > 0 && !lead.isEmpty ? String(separators[first - 1]) : "") + lead
    let after = text((first + 1)..<tokens.count)
    let search = before.count >= after.count ? before : after
    return NameShape(
      shape: shaped.joined(separator: "-"), version: version,
      search: search.trimmingCharacters(in: CharacterSet(charactersIn: "-_ ")))
  }
  public func isNewer(than other: NameShape) -> Bool {
    guard shape == other.shape else { return false }
    for (a, b) in zip(version, other.version) where a != b { return a > b }
    return version.count > other.version.count
  }
}

/// Reads public model information from huggingface.co.
public final class HFClient {
  public typealias Get = (URL) throws -> (status: Int, data: Data)
  public struct Sibling: Equatable {
    public var path: String, size: UInt64?, blob: String?, sha256: String?
  }
  public struct Info: Equatable {
    public var id: String, sha: String, lastModified: Date?, createdAt: Date?, gated: Bool, siblings: [Sibling]
    /// The weights one would download to use it in the same format as the
    /// local model: files with the same extensions, outside "original/". nil
    /// when the repository holds several variants (GGUF quantisations) and
    /// which one is meant cannot be told.
    public func weightsBytes(like extensions: Set<String>) -> UInt64? {
      let files = siblings.filter {
        HFLocal.isWeight($0.path) && extensions.contains(($0.path as NSString).pathExtension.lowercased())
          && !$0.path.lowercased().hasPrefix("original/")
      }
      guard !files.isEmpty else { return nil }
      let gguf = files.filter { $0.path.lowercased().hasSuffix(".gguf") }
      if gguf.count > 1, !gguf.allSatisfy({ $0.path.range(of: #"-\d{5}-of-\d{5}\.gguf$"#, options: .regularExpression) != nil }) {
        return nil
      }
      return files.reduce(0) { $0 + ($1.size ?? 0) }
    }
  }
  public struct Listed: Equatable {
    public var id: String, createdAt: Date?
  }
  public enum Failure: Error, Equatable { case loginNeeded, notFound, budget, failed(Int) }
  private let get: Get
  /// Requests left in this check.
  public var budget: Int
  public private(set) var sent = 0
  public init(budget: Int = 300, get: @escaping Get) {
    self.budget = budget
    self.get = get
  }
  public static func standard(userAgent: String) -> Get {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.timeoutIntervalForRequest = 15
    configuration.timeoutIntervalForResource = 30
    configuration.httpAdditionalHeaders = ["User-Agent": userAgent, "Accept": "application/json"]
    configuration.httpCookieStorage = nil
    configuration.urlCache = nil
    let session = URLSession(configuration: configuration)
    return { url in
      var result: Result<(Int, Data), Error> = .failure(URLError(.timedOut))
      let done = DispatchSemaphore(value: 0)
      session.dataTask(with: url) { data, response, error in
        if let error { result = .failure(error) } else {
          result = .success(((response as? HTTPURLResponse)?.statusCode ?? 0, data ?? Data()))
        }
        done.signal()
      }.resume()
      done.wait()
      return try result.get()
    }
  }
  static let api = "https://huggingface.co/api/models/"
  static func escape(_ repo: String) -> String {
    repo.split(separator: "/").map { $0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#"))) ?? String($0) }
      .joined(separator: "/")
  }
  private func json(_ url: String) throws -> Any {
    guard budget > 0 else { throw Failure.budget }
    budget -= 1
    sent += 1
    guard let url = URL(string: url) else { throw Failure.failed(0) }
    let (status, data) = try get(url)
    switch status {
    case 200: break
    // Hugging Face answers 401 for a repository that does not exist (or is
    // private); a gated one answers 200 and says so in "gated".
    case 401, 404: throw Failure.notFound
    case 403: throw Failure.loginNeeded
    case 429:
      // Too many requests from this address: stop the whole check.
      budget = 0
      throw Failure.budget
    default: throw Failure.failed(status)
    }
    return try JSONSerialization.jsonObject(with: data)
  }
  static let dates: ISO8601DateFormatter = {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return f
  }()
  static func date(_ value: Any?) -> Date? {
    guard let text = value as? String else { return nil }
    return dates.date(from: text) ?? ISO8601DateFormatter().date(from: text)
  }
  static func info(_ object: Any) -> Info? {
    guard let o = object as? [String: Any], let id = o["id"] as? String, let sha = o["sha"] as? String else { return nil }
    let siblings = (o["siblings"] as? [[String: Any]] ?? []).compactMap { s -> Sibling? in
      guard let path = s["rfilename"] as? String else { return nil }
      let lfs = s["lfs"] as? [String: Any]
      return Sibling(
        path: path, size: (s["size"] as? NSNumber)?.uint64Value ?? (lfs?["size"] as? NSNumber)?.uint64Value,
        blob: s["blobId"] as? String, sha256: lfs?["sha256"] as? String)
    }
    let gated = (o["gated"] as? Bool) ?? ((o["gated"] as? String).map { $0 != "false" } ?? false)
    return Info(
      id: id, sha: sha, lastModified: date(o["lastModified"]), createdAt: date(o["createdAt"]), gated: gated,
      siblings: siblings)
  }
  /// The repository, if this commit is in it. Returns its proper name.
  public func confirm(_ repo: String, commit: String) throws -> String? {
    do {
      let object = try json(Self.api + Self.escape(repo) + "/revision/" + commit)
      guard let o = object as? [String: Any], o["sha"] as? String == commit, let id = o["id"] as? String else { return nil }
      return id
    } catch Failure.notFound { return nil }
  }
  public func info(_ repo: String) throws -> Info {
    guard let info = Self.info(try json(Self.api + Self.escape(repo) + "?blobs=true")) else { throw Failure.failed(0) }
    return info
  }
  /// The tips of the repository's branches.
  public func branches(_ repo: String) throws -> [String: String] {
    let object = try json(Self.api + Self.escape(repo) + "/refs")
    var result = [String: String]()
    for b in (object as? [String: Any])?["branches"] as? [[String: Any]] ?? [] {
      if let name = b["name"] as? String, let commit = b["targetCommit"] as? String { result[name] = commit }
    }
    return result
  }
  /// Newest first, so that new versions are not cut off by the limit.
  public func search(_ text: String, author: String? = nil, limit: Int = 50) throws -> [Listed] {
    var parts = URLComponents(string: "https://huggingface.co/api/models")!
    parts.queryItems = [
      URLQueryItem(name: "search", value: text), URLQueryItem(name: "limit", value: String(limit)),
      URLQueryItem(name: "sort", value: "createdAt"), URLQueryItem(name: "direction", value: "-1"),
    ] + (author.map { [URLQueryItem(name: "author", value: $0)] } ?? [])
    guard let url = parts.url?.absoluteString else { return [] }
    let object = try json(url)
    return (object as? [[String: Any]] ?? []).compactMap { o in
      (o["id"] as? String).map { Listed(id: $0, createdAt: Self.date(o["createdAt"])) }
    }
  }
}
