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
  /// library_name from the README: the format the copy is made for ("mlx-serve").
  public var format: String? = nil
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
    var mentioned = [String](), upstream = [String](), format: String?
    // The README at the top, or in the one "<commit>/" folder some tools add.
    let readme = package.members.first {
      let r = $0.relative.lowercased()
      if r == "readme.md" { return true }
      let parts = r.split(separator: "/")
      return parts.count == 2 && parts[1] == "readme.md" && parts[0].count == 40 && parts[0].allSatisfy(\.isHexDigit)
    }
    if let readme, readme.stamp.size < 1024 * 1024, let data = read(readme.source) {
      let text = String(decoding: data, as: UTF8.self)
      (mentioned, upstream) = repositories(in: text)
      format = frontMatter(text)["library_name"]?.lowercased()
    }
    var result = LocalDownload(
      commit: commit, prefix: prefix, files: files, mentioned: mentioned, upstream: upstream, paths: paths, localDir: localDir)
    result.format = format
    return result
  }
  /// Single-line values of a README's front matter.
  public static func frontMatter(_ text: String) -> [String: String] {
    guard text.hasPrefix("---") else { return [:] }
    var values = [String: String]()
    for line in text.split(separator: "\n", omittingEmptySubsequences: false).dropFirst() {
      if line.hasPrefix("---") { break }
      guard !line.hasPrefix(" "), !line.hasPrefix("-"), let colon = line.firstIndex(of: ":") else { continue }
      let key = line[..<colon].trimmingCharacters(in: .whitespaces)
      let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
      if !key.isEmpty, !value.isEmpty { values[key] = value }
    }
    return values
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

/// A model name taken apart: its family and generation ("Qwen" 3.8), its
/// sizes, the rest of its words, and the words that only say how a copy was
/// converted ("MLX", "Serve", "mixed-4-8bit").
public struct ModelName: Equatable {
  /// Lower case, words joined by "-": "qwen", "qwen-image-edit", "sonic-h".
  public var family: String
  public var version: [Int]
  /// The version is a date ("2511" for 2025-11): only comparable with dates.
  public var dated: Bool
  /// Other words, lower case ("coder", "next", "base").
  public var words: [String]
  /// Sizes and rates ("35b", "a3b", "12hz").
  public var sizes: [String]
  /// Format and quantisation words ("mlx", "serve", "fp8", "gguf").
  public var conversion: [String]
  /// The quantisation, if the name gives one ("8bit", "mixed-4-8bit", "q8", "bf16").
  public var quant: String?
  /// The family as written ("Qwen", "Qwen-Image-Edit") and the version ("3.8").
  public var familyText: String
  public var versionText: String

  static let size = try! NSRegularExpression(
    pattern: #"^(\d+(\.\d+)?[bmkt]|a\d+(\.\d+)?b|\d+hz|\d+steps?|\d+x|x\d+|\d+p|\d+k)$"#, options: [.caseInsensitive])
  static let quantPattern = try! NSRegularExpression(
    pattern: #"^(\d+bits?|q\d+(_k(_[msl])?)?|q\d+_\d|fp\d+|bf16|f16|f32|int\d+|(mx|nv)fp\d+|w\d+a\d+)$"#, options: [.caseInsensitive])
  static let formats: Set<String> = [
    "mlx", "serve", "mflux", "gguf", "awq", "gptq", "exl2", "exl3", "onnx", "coreml", "bnb", "mixed", "quantized", "dwq",
  ]
  static let versionPattern = try! NSRegularExpression(pattern: #"^([a-z]*)(\d+(?:\.\d+)*)$"#, options: [.caseInsensitive])

  static func tokens(_ name: String) -> [String] {
    name.split(whereSeparator: { $0 == "-" || $0 == "_" || $0 == " " }).map(String.init)
  }
  static func matches(_ regex: NSRegularExpression, _ text: String) -> Bool {
    regex.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) != nil
  }
  /// Format and quantisation words, and the quantisation itself.
  static func conversionWords(_ tokens: [String]) -> (words: Set<Int>, quant: String?) {
    var found = Set<Int>(), quant: String?
    var i = 0
    while i < tokens.count {
      let t = tokens[i].lowercased()
      if t == "mixed" {
        // "mixed-4-8bit": the digits that follow belong to it.
        var j = i + 1, parts = ["mixed"]
        while j < tokens.count, tokens[j].allSatisfy(\.isNumber) || matches(quantPattern, tokens[j]) {
          parts.append(tokens[j].lowercased())
          j += 1
        }
        for k in i..<j { found.insert(k) }
        quant = parts.joined(separator: "-")
        i = j
        continue
      }
      if formats.contains(t) { found.insert(i) }
      if matches(quantPattern, t) {
        found.insert(i)
        quant = quant ?? t
      }
      i += 1
    }
    return (found, quant)
  }
  /// The name without format and quantisation words, in lower case with
  /// dots as dashes: "qwen4-35b-a3b" for "Qwen4-35B-A3B-MLX-Serve-8bit", and
  /// "qwen-image-2-1" for both "Qwen-Image-2.1" and "qwen-image-2-1-mflux-q8".
  public static func core(_ name: String) -> String {
    let t = tokens(name)
    let drop = conversionWords(t).words
    return t.enumerated().filter { !drop.contains($0.offset) }.map { $0.element.lowercased() }.joined(separator: "-")
      .replacingOccurrences(of: ".", with: "-")
  }
  /// The quantisation of a name ("8bit"), or nil.
  public static func quant(_ name: String) -> String? { conversionWords(tokens(name)).quant }
  /// The number of bits of a quantisation: "8bit" and "q8" are both 8;
  /// "mixed-4-8bit" gives 4 and 8.
  public static func bits(_ quant: String) -> [Int] {
    let q = quant.lowercased()
    if q == "bf16" || q == "f16" || q == "fp16" { return [16] }
    if q == "f32" || q == "fp32" { return [32] }
    return q.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }.filter { [2, 3, 4, 5, 6, 8, 16].contains($0) }
  }

  public static func parse(_ name: String) -> ModelName? {
    let t = tokens(name)
    let conversion = conversionWords(t)
    var familyParts = [String](), words = [String](), sizes = [String](), version = [Int]()
    var versionText = "", lead = "", found = false
    for (i, token) in t.enumerated() {
      if conversion.words.contains(i) { continue }
      let lower = token.lowercased()
      if matches(size, lower) {
        sizes.append(lower)
      } else if !found, let m = versionPattern.firstMatch(in: token, range: NSRange(location: 0, length: (token as NSString).length)) {
        let ns = token as NSString
        lead = ns.substring(with: m.range(at: 1))
        versionText = ns.substring(with: m.range(at: 2))
        version = versionText.split(separator: ".").compactMap { Int($0) }
        if !lead.isEmpty { familyParts.append(lead) }
        found = true
      } else if !found {
        familyParts.append(token)
      } else {
        words.append(lower)
      }
    }
    guard found, !familyParts.isEmpty else { return nil }
    let first = version.first ?? 0
    // 2511 = 2025-11, 251120 or 20251120: release dates used as versions.
    let dated = version.count == 1 && lead.isEmpty
      && ((versionText.count == 4 && (1...12).contains(first % 100) && first / 100 >= 20)
        || (versionText.count == 6 && first / 10000 >= 20) || (versionText.count == 8 && first / 10_000_000 == 2))
    return ModelName(
      family: familyParts.map { $0.lowercased() }.joined(separator: "-"), version: version, dated: dated, words: words,
      sizes: sizes, conversion: conversion.words.sorted().map { t[$0].lowercased() }, quant: conversion.quant,
      familyText: familyParts.joined(separator: "-"), versionText: versionText)
  }
  static func newer(_ a: [Int], than b: [Int]) -> Bool {
    for (x, y) in zip(a, b) where x != y { return x > y }
    return a.count > b.count
  }
  /// Whether `self` (a model published later by the same author) is a newer
  /// generation of `old`: the same family with a higher version, or a
  /// shorter family name that `old`'s starts with ("Qwen-Image" after
  /// "Qwen-Image-Edit"), whose version cannot be compared or is higher.
  /// Returns nil when it is not, or whether it was renamed.
  public func generation(after old: ModelName) -> Bool? {
    // Copies converted to another format are not a new model.
    guard Set(conversion).isSubset(of: Set(old.conversion)) else { return nil }
    if family == old.family {
      guard dated == old.dated, Self.newer(version, than: old.version) else { return nil }
      return false
    }
    guard old.family.hasPrefix(family + "-") else { return nil }
    if dated == old.dated && !Self.newer(version, than: old.version) { return nil }
    return true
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
    public var task: String? = nil, library: String? = nil, license: String? = nil, parameters: UInt64? = nil,
      architecture: String? = nil
    /// What its card says it was made from.
    public var baseModels: [String] = []
    public var facts: RepoFacts {
      RepoFacts(repo: id, created: createdAt, parameters: parameters, license: license, architecture: architecture, task: task)
    }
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
    public var task: String? = nil, library: String? = nil, tags: [String] = []
  }
  public enum Failure: Error, Equatable { case loginNeeded, notFound, budget, failed(Int) }
  private let get: Get
  /// Requests left in this check.
  public var budget: Int
  public private(set) var sent = 0
  /// Why the check stopped: Hugging Face said too many requests, or it could
  /// not be reached at all.
  public private(set) var tooMany = false, offline = false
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
    let status: Int, data: Data
    do {
      (status, data) = try get(url)
    } catch {
      // Not reachable: every other request would wait as long. Stop.
      offline = true
      budget = 0
      throw error
    }
    switch status {
    case 200: break
    // Hugging Face answers 401 for a repository that does not exist (or is
    // private); a gated one answers 200 and says so in "gated".
    case 401, 404: throw Failure.notFound
    case 403: throw Failure.loginNeeded
    case 429:
      // Too many requests from this address: stop the whole check.
      budget = 0
      tooMany = true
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
    var info = Info(
      id: id, sha: sha, lastModified: date(o["lastModified"]), createdAt: date(o["createdAt"]), gated: gated,
      siblings: siblings)
    let card = o["cardData"] as? [String: Any] ?? [:]
    info.task = (o["pipeline_tag"] as? String) ?? (card["pipeline_tag"] as? String)
    info.library = ((o["library_name"] as? String) ?? (card["library_name"] as? String))?.lowercased()
    let license = (card["license"] as? String) ?? (card["license"] as? [String])?.first
    info.license = license == "other" ? ((card["license_name"] as? String) ?? license) : license
    info.parameters = ((o["safetensors"] as? [String: Any])?["total"] as? NSNumber)?.uint64Value
    info.architecture = (o["config"] as? [String: Any])?["model_type"] as? String
    if let one = card["base_model"] as? String {
      info.baseModels = [one]
    } else if let many = card["base_model"] as? [String] {
      info.baseModels = many
    } else {
      info.baseModels = (o["tags"] as? [String] ?? []).compactMap { tag -> String? in
        let parts = tag.split(separator: ":")
        return parts.count == 2 && parts[0] == "base_model" ? String(parts[1]) : nil
      }
    }
    return info
  }
  /// The repository, if this commit is in it. Returns its proper name.
  public func confirm(_ repo: String, commit: String) throws -> String? {
    do {
      let object = try json(Self.api + Self.escape(repo) + "/revision/" + commit)
      guard let o = object as? [String: Any], o["sha"] as? String == commit, let id = o["id"] as? String else { return nil }
      return id
    } catch Failure.notFound { return nil }
  }
  /// Answers already received in this check, so a repository is asked for once.
  private var infos = [String: Info](), lists = [String: [Listed]](), refused = [String: Failure]()
  public func info(_ repo: String) throws -> Info {
    let key = repo.lowercased()
    if let known = infos[key] { return known }
    if let failure = refused[key] { throw failure }
    let object: Any
    do {
      object = try json(Self.api + Self.escape(repo) + "?blobs=true")
    } catch let failure as Failure where failure == .notFound || failure == .loginNeeded {
      refused[key] = failure
      throw failure
    }
    guard let info = Self.info(object) else { throw Failure.failed(0) }
    infos[key] = info
    infos[info.id.lowercased()] = info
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
    try list(search: text, author: author, limit: limit)
  }
  /// Models whose name contains `search`, by `author`, carrying all the
  /// `tags` ("base_model:org/name", a library such as "mlx-serve"); newest first.
  public func list(search: String? = nil, author: String? = nil, tags: [String] = [], limit: Int = 50) throws -> [Listed] {
    var parts = URLComponents(string: "https://huggingface.co/api/models")!
    var items = [URLQueryItem]()
    if let search { items.append(URLQueryItem(name: "search", value: search)) }
    items += tags.map { URLQueryItem(name: "filter", value: $0) }
    items += [
      URLQueryItem(name: "limit", value: String(limit)), URLQueryItem(name: "sort", value: "createdAt"),
      URLQueryItem(name: "direction", value: "-1"),
    ]
    if let author { items.append(URLQueryItem(name: "author", value: author)) }
    parts.queryItems = items
    guard let url = parts.url?.absoluteString else { return [] }
    if let known = lists[url] { return known }
    let object = try json(url)
    let found = (object as? [[String: Any]] ?? []).compactMap { o -> Listed? in
      guard let id = o["id"] as? String else { return nil }
      return Listed(
        id: id, createdAt: Self.date(o["createdAt"]), task: o["pipeline_tag"] as? String,
        library: (o["library_name"] as? String)?.lowercased(), tags: o["tags"] as? [String] ?? [])
    }
    lists[url] = found
    return found
  }
}
