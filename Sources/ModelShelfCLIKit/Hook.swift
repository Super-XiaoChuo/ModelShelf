import Darwin
import CryptoKit
import Foundation
import ModelShelfControl

/// `modelshelf hook pre-bash|post-bash`: Claude Code hooks for the Bash tool.
///
/// Before a command runs, paths in it that point into the Mac library but are
/// missing there, while the model is on the NAS, stop the command once with
/// the way to bring the model back; downloads of a model ModelShelf already
/// has ask the user first. After a command, paths in its output that are
/// missing on the Mac but on the NAS add a note for Claude.
///
/// Only `<state>/ai-index.json` is read; the app is never contacted. Any
/// problem means "no opinion": nothing is printed and the exit code is 0.
enum Hook {
  static func run(_ args: [String]) {
    var state = ProcessInfo.processInfo.environment["MODELSHELF_STATE"].flatMap { $0.isEmpty ? nil : $0 } ?? ControlPaths.defaultState
    if let i = args.firstIndex(of: "--state"), i + 1 < args.count { state = (args[i + 1] as NSString).expandingTildeInPath }
    guard let kind = args.first,
      let input = try? FileHandle.standardInput.readToEnd(), input.count < 4 * 1024 * 1024,
      let event = (try? JSONSerialization.jsonObject(with: input)) as? [String: Any],
      let data = FileManager.default.contents(atPath: ControlPaths.index(state: state)),
      let index = try? ControlJSON.decoder().decode(AIIndex.self, from: data), index.access != "off"
    else { return }
    let output: [String: Any]?
    switch kind {
    case "pre-bash": output = preBash(event, index: index)
    case "post-bash": output = postBash(event, index: index)
    default: output = nil
    }
    if let output, let json = try? JSONSerialization.data(withJSONObject: output, options: [.withoutEscapingSlashes]) {
      FileHandle.standardOutput.write(json + Data("\n".utf8))
    }
  }

  // MARK: Before a command

  /// Whether the command runs `modelshelf` itself: the word as a command, on
  /// its own or at the end of a path, not inside a folder name such as
  /// `~/modelshelf-models/…`.
  static func runsModelShelf(_ command: String) -> Bool {
    command.range(of: #"(^|[\s;&|(`'"])([^\s;&|()`'"]*/)?modelshelf(?=$|[\s;&|)`'"])"#, options: .regularExpression) != nil
  }

  static func preBash(_ event: [String: Any], index: AIIndex) -> [String: Any]? {
    guard event["tool_name"] as? String == "Bash",
      let command = (event["tool_input"] as? [String: Any])?["command"] as? String, command.utf8.count < 256 * 1024
    else { return nil }
    // The fix itself (`modelshelf ensure … && python run.py`) must run.
    if runsModelShelf(command) { return nil }
    let cwd = event["cwd"] as? String
    let memory = SessionMemory(event["session_id"] as? String)
    let finder = IndexFinder(index: index)
    var denials = [String](), notes = [String](), asks = [String]()
    var reported = Set<String>()
    let fetches = downloads(in: words(command), cwd: cwd)
    // Where a download goes, and what is in it, is the download's business
    // (asked below).
    let targets = fetches.compactMap(\.localDir)
    for path in paths(in: command, cwd: cwd, index: index) where !targets.contains(where: { PathKey.covers($0, path) }) {
      guard let finding = finder.missing(path), reported.insert(finding.key).inserted else { continue }
      if memory.first("deny:" + finding.key) { denials.append(finding.text) } else { notes.append(finding.text) }
    }
    for download in fetches {
      guard let text = finder.duplicate(download), memory.first("ask:" + PathKey.normal(download.name)) else { continue }
      asks.append(text)
    }
    // A command is stopped only once per model, so only when that can be
    // remembered; otherwise the same command would be stopped every time.
    if !memory.save() {
      notes = denials + notes
      denials = []
    }
    var specific: [String: Any] = ["hookEventName": "PreToolUse"]
    if !denials.isEmpty {
      specific["permissionDecision"] = "deny"
      specific["permissionDecisionReason"] = (denials + notes).joined(separator: "\n")
    } else if !asks.isEmpty {
      specific["permissionDecision"] = "ask"
      specific["permissionDecisionReason"] = asks.joined(separator: "\n")
      if !notes.isEmpty { specific["additionalContext"] = notes.joined(separator: "\n") }
    } else if !notes.isEmpty {
      // Stopped once already in this session: let it run, but say it again.
      specific["additionalContext"] = notes.joined(separator: "\n")
    } else {
      return nil
    }
    return ["hookSpecificOutput": specific]
  }

  // MARK: After a command

  static func postBash(_ event: [String: Any], index: AIIndex) -> [String: Any]? {
    guard event["tool_name"] as? String == "Bash", let mac = index.mac?.path else { return nil }
    var texts = [String]()
    func collect(_ value: Any?) {
      if let s = value as? String { texts.append(s) }
      else if let d = value as? [String: Any] { d.values.forEach(collect) }
      else if let a = value as? [Any] { a.forEach(collect) }
    }
    collect(event["tool_response"])
    collect(event["error"])
    let text = String(texts.joined(separator: "\n").prefix(512 * 1024))
    guard text.contains(mac) || PathKey.normal(text).contains(PathKey.normal(mac)) else { return nil }
    let memory = SessionMemory(event["session_id"] as? String)
    let finder = IndexFinder(index: index)
    var notes = [String](), reported = Set<String>()
    for path in embedded(in: text, markers: [mac]).prefix(50) {
      guard let finding = finder.missing(path), reported.insert(finding.key).inserted, memory.first("post:" + finding.key) else { continue }
      notes.append(finding.text)
    }
    memory.save()
    guard !notes.isEmpty else { return nil }
    let name = event["hook_event_name"] as? String ?? "PostToolUse"
    return ["hookSpecificOutput": ["hookEventName": name, "additionalContext": notes.joined(separator: "\n")]]
  }

  // MARK: Reading commands

  /// Shell words, quotes removed; `;`, `|`, `&` and newlines become words of
  /// their own so commands can be told apart.
  static func words(_ command: String) -> [String] {
    var words = [String](), current = "", inWord = false
    enum Quote { case none, single, double }
    var quote = Quote.none
    var chars = Array(command)
    chars.append(" ")
    var i = 0
    func flush() {
      if inWord { words.append(current) }
      current = ""
      inWord = false
    }
    while i < chars.count {
      let c = chars[i]
      switch quote {
      case .single:
        if c == "'" { quote = .none } else { current.append(c) }
      case .double:
        if c == "\"" { quote = .none }
        else if c == "\\", i + 1 < chars.count, "\"\\$`".contains(chars[i + 1]) { current.append(chars[i + 1]); i += 1 }
        else { current.append(c) }
      case .none:
        if c == "'" { quote = .single; inWord = true }
        else if c == "\"" { quote = .double; inWord = true }
        else if c == "\\", i + 1 < chars.count {
          if chars[i + 1] != "\n" { current.append(chars[i + 1]); inWord = true }
          i += 1
        } else if ";|&\n".contains(c) {
          flush()
          if words.last != ";" { words.append(";") }
        } else if c.isWhitespace || "()<>".contains(c) {
          flush()
        } else {
          current.append(c)
          inWord = true
        }
      }
      i += 1
    }
    flush()
    return words
  }

  static let delimiters = Set("\"'`,;()[]{}<>|\n\t")
  /// Paths starting at each marker inside longer text (code, messages).
  static func embedded(in text: String, markers: [String]) -> [String] {
    var result = [String]()
    let chars = Array(text)
    for marker in markers where !marker.isEmpty {
      let m = Array(marker)
      var i = 0
      while i + m.count <= chars.count {
        if chars[i] == m[0], Array(chars[i..<(i + m.count)]) == m, i == 0 || delimiters.contains(chars[i - 1]) || chars[i - 1] == " " || chars[i - 1] == "=" || chars[i - 1] == ":" {
          var j = i + m.count
          while j < chars.count, !delimiters.contains(chars[j]) { j += 1 }
          var found = String(chars[i..<j])
          while found.hasSuffix(" ") || found.hasSuffix(".") || found.hasSuffix(":") { found.removeLast() }
          result.append(found)
          i = j
        } else {
          i += 1
        }
      }
    }
    return result
  }
  static let modelExtensions: Set<String> = ["safetensors", "gguf", "bin", "pt", "pth", "ckpt", "onnx", "mlpackage", "mlmodelc", "npz", "h5", "msgpack", "model", "json"]
  /// Absolute paths in the command that point into the Mac library.
  static func paths(in command: String, cwd: String?, index: AIIndex) -> [String] {
    guard let mac = index.mac?.path else { return [] }
    let home = NSHomeDirectory()
    var raw = [String]()
    let list = words(command)
    for word in list where word != ";" {
      var pieces = [word]
      if let eq = word.firstIndex(of: "=") { pieces.append(String(word[word.index(after: eq)...])) }
      for piece in pieces {
        if piece.hasPrefix("/") { raw.append(piece) }
        else if piece.hasPrefix("~/") { raw.append(home + piece.dropFirst(1)) }
        else if piece.hasPrefix("$HOME/") { raw.append(home + piece.dropFirst(5)) }
        else if piece.hasPrefix("${HOME}/") { raw.append(home + piece.dropFirst(7)) }
        else if let cwd, cwd.hasPrefix("/"), !piece.hasPrefix("-"), !piece.contains("://"),
          piece.contains("/") || modelExtensions.contains((piece as NSString).pathExtension.lowercased())
        {
          raw.append((cwd as NSString).appendingPathComponent(piece))
        }
      }
      // Paths inside code or JSON in one word.
      if word.count > 1 {
        for found in embedded(in: word, markers: [mac, "~/", "$HOME/", "${HOME}/"]) where found != word {
          if found.hasPrefix("~/") { raw.append(home + found.dropFirst(1)) }
          else if found.hasPrefix("$HOME/") { raw.append(home + found.dropFirst(5)) }
          else if found.hasPrefix("${HOME}/") { raw.append(home + found.dropFirst(7)) }
          else { raw.append(found) }
        }
      }
    }
    var result = [String](), seen = Set<String>()
    for path in raw.prefix(200) {
      let canonical = PathKey.canonical(path)
      guard PathKey.relative(canonical, under: mac) != nil, seen.insert(canonical).inserted else { continue }
      result.append(canonical)
    }
    return result
  }

  struct Download: Equatable {
    var tool: String
    var name: String
    var localDir: String?
  }
  /// `hf download`, `huggingface-cli download`, `modelscope download` and
  /// `git clone` from Hugging Face or ModelScope.
  static func downloads(in words: [String], cwd: String?) -> [Download] {
    var result = [Download]()
    func value(_ args: ArraySlice<String>, _ names: [String]) -> String? {
      for (offset, arg) in args.enumerated() {
        for name in names {
          if arg == name, args.count > offset + 1 { return args[args.index(args.startIndex, offsetBy: offset + 1)] }
          if arg.hasPrefix(name + "=") { return String(arg.dropFirst(name.count + 1)) }
        }
      }
      return nil
    }
    func resolved(_ dir: String?) -> String? {
      guard var dir, !dir.isEmpty else { return nil }
      if dir.hasPrefix("~/") { dir = NSHomeDirectory() + dir.dropFirst(1) }
      if !dir.hasPrefix("/"), let cwd { dir = (cwd as NSString).appendingPathComponent(dir) }
      return dir.hasPrefix("/") ? PathKey.canonical(dir) : nil
    }
    var i = 0
    while i < words.count {
      let tool = (words[i] as NSString).lastPathComponent
      let end = words[(i + 1)...].firstIndex(of: ";") ?? words.count
      let args = words[min(i + 1, end)..<end]
      let positional = args.filter { !$0.hasPrefix("-") }
      if (tool == "hf" || tool == "huggingface-cli"), args.first == "download", positional.count >= 2 {
        let repo = positional[positional.index(after: positional.startIndex)]
        let name = (repo as NSString).lastPathComponent
        if !name.isEmpty, !name.contains(".") || repo.contains("/") {
          result.append(Download(tool: tool, name: name, localDir: resolved(value(args, ["--local-dir", "--local_dir"]))))
        }
      } else if tool == "modelscope", args.first == "download" {
        if let repo = value(args, ["--model"]) ?? (positional.count >= 2 ? positional[positional.index(after: positional.startIndex)] : nil) {
          result.append(Download(tool: tool, name: (repo as NSString).lastPathComponent, localDir: resolved(value(args, ["--local_dir", "--local-dir"]))))
        }
      } else if tool == "git", args.first == "clone" {
        let rest = positional.dropFirst()
        if let url = rest.first(where: { $0.contains("huggingface.co/") || $0.contains("hf.co/") || $0.contains("modelscope.cn/") }) {
          var name = (url as NSString).lastPathComponent
          if name.hasSuffix(".git") { name.removeLast(4) }
          let after = rest.drop(while: { $0 != url }).dropFirst().first
          result.append(Download(tool: "git", name: name, localDir: resolved(after.map { $0 })))
        }
      }
      i = end + 1
    }
    return result
  }
}

/// Looks paths and names up in the hook index.
struct IndexFinder {
  let index: AIIndex
  struct Finding {
    var key: String
    var text: String
  }
  private func covers(_ model: AIIndex.Model, _ relative: String) -> Bool {
    (model.paths + [model.target]).contains { PathKey.covers($0, relative) }
  }
  private func onMac(_ model: AIIndex.Model) -> Bool {
    guard let mac = index.mac?.path else { return false }
    return (model.paths + [model.target]).contains { FileManager.default.fileExists(atPath: (mac as NSString).appendingPathComponent($0)) }
  }
  /// Every NAS shelf model this path inside the library names, directly or
  /// through where a move put it.
  func nasModels(_ relative: String) -> [(AIIndex.Shelf, AIIndex.Model)] {
    var found = [(AIIndex.Shelf, AIIndex.Model)]()
    for shelf in index.nas { for model in shelf.models where covers(model, relative) { found.append((shelf, model)) } }
    var path = relative
    for _ in 0..<3 {
      guard let origin = index.origins.last(where: { o in o.sourcePaths.contains { PathKey.covers($0, path) } }) else { break }
      let source = origin.sourcePaths.first { PathKey.covers($0, path) }!
      let below = PathKey.remainder(path, below: source)
      path = below.isEmpty || origin.sourcePaths.count > 1 ? origin.target : origin.target + "/" + below
      for shelf in index.nas where shelf.id == origin.destinationRoot {
        for model in shelf.models where covers(model, path) && !found.contains(where: { $0.0.id == shelf.id && $0.1.target == model.target }) {
          found.append((shelf, model))
        }
      }
    }
    return found.sorted { $0.0.current && !$1.0.current }
  }
  /// A path missing on the Mac whose model is on the NAS (or on its way).
  func missing(_ path: String) -> Finding? {
    guard let mac = index.mac?.path, let relative = PathKey.relative(path, under: mac),
      !FileManager.default.fileExists(atPath: path)
    else { return nil }
    if let moving = index.moving.first(where: { $0.to == "mac" && ($0.paths + [$0.target]).contains { PathKey.covers($0, relative) } }) {
      return Finding(key: PathKey.normal(moving.target), text: T(
        "ModelShelf 正在把“\(moving.model)”搬回 Mac，还没完成：\(path)。先运行 `modelshelf wait \(Format.short(moving.job))` 等它完成，再重新运行这条命令。",
        "ModelShelf is bringing “\(moving.model)” back to the Mac and has not finished: \(path). Run `modelshelf wait \(Format.short(moving.job))` first, then run this command again."))
    }
    guard let (shelf, model) = nasModels(relative).first, !onMac(model) else { return nil }
    let key = PathKey.normal(model.target)
    if !shelf.current {
      return Finding(key: key, text: T(
        "\(path) 不在 Mac 上：模型“\(model.name)”在 NAS 的另一个位置“\(shelf.name)”。请用户在 ModelShelf 里切换到这个位置，再取回它。",
        "\(path) is not on the Mac: the model “\(model.name)” is in another NAS location, “\(shelf.name)”. Ask the user to switch to that location in ModelShelf and bring it back."))
    }
    if index.access == "read" {
      return Finding(key: key, text: T(
        "\(path) 不在 Mac 上：模型“\(model.name)”（\(Format.size(model.size))）在 NAS 上。ModelShelf 只允许 AI 工具查看；请用户在 ModelShelf 里把它搬回 Mac。",
        "\(path) is not on the Mac: the model “\(model.name)” (\(Format.size(model.size))) is on the NAS. ModelShelf lets AI tools look only; ask the user to bring it back in ModelShelf."))
    }
    return Finding(key: key, text: T(
      "\(path) 不在 Mac 上：模型“\(model.name)”（\(Format.size(model.size))）在 NAS 上。先运行 `modelshelf ensure \(Format.quoted(path)) --wait` 取回（ModelShelf 校验后放回原位置），再重新运行这条命令。不要自己复制或移动模型文件。",
      "\(path) is not on the Mac: the model “\(model.name)” (\(Format.size(model.size))) is on the NAS. Run `modelshelf ensure \(Format.quoted(path)) --wait` first (ModelShelf copies it back to the same place and verifies it), then run this command again. Do not copy or move model files yourself."))
  }
  /// A download of something ModelShelf already has.
  func duplicate(_ download: Hook.Download) -> String? {
    if let dir = download.localDir, let mac = index.mac?.path, let relative = PathKey.relative(dir, under: mac) {
      if FileManager.default.fileExists(atPath: dir) { return nil }
      if let (shelf, model) = nasModels(relative).first, shelf.current {
        return T(
          "ModelShelf 的 NAS 上已经有“\(model.name)”（\(Format.size(model.size))），就在这个位置。可以用 `modelshelf ensure \(Format.quoted(dir)) --wait` 取回，不用重新下载。",
          "ModelShelf already has “\(model.name)” (\(Format.size(model.size))) on the NAS at this place. `modelshelf ensure \(Format.quoted(dir)) --wait` brings it back without downloading it again.")
      }
    }
    let wanted = PathKey.normal(download.name)
    guard wanted.count >= 3 else { return nil }
    let named: (AIIndex.Model) -> Bool = {
      PathKey.normal($0.name) == wanted || PathKey.normal(($0.target as NSString).lastPathComponent) == wanted
    }
    if let mac = index.mac, let model = mac.models.first(where: named) {
      let path = (mac.path as NSString).appendingPathComponent(model.target)
      return T(
        "ModelShelf 显示 Mac 上已经有同名模型“\(model.name)”（\(Format.size(model.size))）：\(path)。确定还要再下载一份吗？",
        "ModelShelf shows a model named “\(model.name)” (\(Format.size(model.size))) already on the Mac: \(path). Download another copy anyway?")
    }
    for shelf in index.nas {
      guard let model = shelf.models.first(where: named) else { continue }
      let macPath = index.mac.map { ($0.path as NSString).appendingPathComponent(model.target) } ?? model.target
      return shelf.current
        ? T(
          "ModelShelf 的 NAS 上已经有同名模型“\(model.name)”（\(Format.size(model.size))）。可以用 `modelshelf ensure \(Format.quoted(macPath)) --wait` 取回到 \(macPath)，不用重新下载。确定还要下载吗？",
          "ModelShelf already has a model named “\(model.name)” (\(Format.size(model.size))) on the NAS. `modelshelf ensure \(Format.quoted(macPath)) --wait` brings it back to \(macPath) without downloading. Download anyway?")
        : T(
          "ModelShelf 在 NAS 的另一个位置“\(shelf.name)”有同名模型“\(model.name)”（\(Format.size(model.size))）。确定还要下载吗？",
          "ModelShelf has a model named “\(model.name)” (\(Format.size(model.size))) in another NAS location, “\(shelf.name)”. Download anyway?")
    }
    return nil
  }
}

/// What the hook already said in this Claude Code session, so a command is
/// stopped at most once for the same model. Hooks of commands Claude runs in
/// parallel take turns on the file.
final class SessionMemory {
  private var fd: Int32 = -1
  private var keys = Set<String>()
  private var changed = false
  init(_ session: String?) {
    guard let session, !session.isEmpty else { return }
    let folder = (ControlPaths.userTemporary as NSString).appendingPathComponent("modelshelf-hook")
    mkdir(folder, 0o700)
    let name = SHA256.hash(data: Data(session.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
    let path = (folder as NSString).appendingPathComponent(name + ".json")
    let fd = open(path, O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0o600)
    guard fd >= 0 else { return }
    var locked = false
    for _ in 0..<50 {
      if flock(fd, LOCK_EX | LOCK_NB) == 0 { locked = true; break }
      usleep(20_000)
    }
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 64 * 1024)
    var readable = locked
    while readable {
      let n = read(fd, &buffer, buffer.count)
      if n < 0 && errno == EINTR { continue }
      if n < 0 { readable = false; break }
      if n == 0 { break }
      data.append(contentsOf: buffer[0..<n])
    }
    guard readable else {
      close(fd)
      return
    }
    // A damaged file is started again.
    keys = Set((try? JSONDecoder().decode([String].self, from: data)) ?? [])
    self.fd = fd
  }
  deinit { if fd >= 0 { close(fd) } }
  /// True the first time this key is seen in the session.
  func first(_ key: String) -> Bool {
    guard keys.insert(key).inserted else { return false }
    changed = true
    return true
  }
  /// Writes down what was said; false when it could not be kept.
  @discardableResult func save() -> Bool {
    guard fd >= 0 else { return false }
    defer {
      close(fd)
      fd = -1
    }
    guard changed else { return true }
    guard let data = try? JSONEncoder().encode(Array(keys).sorted()), ftruncate(fd, 0) == 0 else { return false }
    return data.withUnsafeBytes { raw -> Bool in
      guard let base = raw.baseAddress else { return true }
      var offset = 0
      while offset < raw.count {
        let n = pwrite(fd, base.advanced(by: offset), raw.count - offset, off_t(offset))
        if n < 0 && errno == EINTR { continue }
        guard n > 0 else { return false }
        offset += n
      }
      return true
    }
  }
}
