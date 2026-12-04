import Foundation

public enum Scanner {
  /// Folders a NAS or macOS keeps at the top of a share: the recycle bin,
  /// snapshots, thumbnails and indexes. They are never model packages, and a
  /// recycle bin can hold enough files to make a scan take minutes.
  public static let systemNames: Set<String> = [
    "#recycle", "#snapshot", "@eaDir", "@Recycle", "@Recently-Snapshot", ".Trashes", ".Trash",
    ".Spotlight-V100", ".fseventsd", ".TemporaryItems", ".DocumentRevisions-V100",
    "$RECYCLE.BIN", "System Volume Information", "lost+found", "desktop.ini", "Thumbs.db",
  ]
  public static func scan(_ root: LibraryRoot, registrations: [PackageSpec] = []) throws
    -> [ModelPackage]
  {
    let fs = try root.openVerified()
    let volume = try fs.stamp("").device
    var specs = [PackageSpec]()
    var owned = Set<String>()
    for spec in registrations {
      guard spec.paths.allSatisfy(relativeSafe) else { throw ShelfError.message("所选路径超出范围") }
      if try spec.paths.contains(where: { try fs.exists($0) }) { specs.append(spec) }
    }
    for r in specs {
      for p in r.paths {
        guard relativeSafe(p) else { throw ShelfError.message("所选路径超出范围") }
        for existing in owned
        where p == existing || p.hasPrefix(existing + "/") || existing.hasPrefix(p + "/") {
          throw ShelfError.message("所选文件重复：\(p)")
        }
        owned.insert(p)
      }
    }
    let names = try fs.names().filter {
      ![".modelshelf-incoming", ".modelshelf-cleanup", ".DS_Store"].contains($0)
        && !Scanner.systemNames.contains($0)
    }
    var groups = [String: [String]]()
    /// A folder that only sorts models (image/, music/, loras/) is entered;
    /// the models inside it are the packages, not the folder itself.
    func collect(_ path: String, depth: Int) throws {
      // Another volume mounted here is listed as one package, which `inspect`
      // marks as not movable; it is not searched.
      guard try fs.stamp(path).device == volume, try shape(fs, path, depth: depth, volume: volume) == .container else {
        specs.append(
          PackageSpec(name: (path as NSString).lastPathComponent, paths: [path], directory: true))
        return
      }
      for child in try fs.names(path) where !child.hasPrefix(".") && !systemNames.contains(child) {
        let inner = join(path, child)
        if owned.contains(where: { $0 == inner || $0.hasPrefix(inner + "/") }) { continue }
        let s = try fs.stamp(inner)
        if s.directory {
          try collect(inner, depth: depth + 1)
        } else if s.regular, isWeight(child) {
          if let shard = shardName(child) {
            groups[join(path, shard.key), default: []].append(inner)
          } else {
            specs.append(PackageSpec(name: child, paths: [inner], directory: false))
          }
        }
      }
    }
    for name in names {
      if owned.contains(where: { $0 == name || $0.hasPrefix(name + "/") }) { continue }
      let s = try fs.stamp(name)
      if s.directory {
        try collect(name, depth: 0)
        continue
      }
      if let shard = shardName(name) {
        groups[shard.key, default: []].append(name)
      } else {
        specs.append(PackageSpec(name: name, paths: [name], directory: false))
      }
    }
    for (key, paths) in groups {
      specs.append(
        PackageSpec(name: (key as NSString).lastPathComponent, paths: paths.sorted(), directory: false))
    }
    return try specs.map { try inspect(root, spec: $0, fs: fs) }.sorted {
      $0.name.localizedStandardCompare($1.name) == .orderedAscending
    }
  }
  // MARK: Telling a model from a folder of models
  enum Shape { case model, container, plain }
  /// Files that hold weights by themselves.
  static let weightExtensions: Set<String> = [
    "safetensors", "gguf", "ckpt", "pt", "pth", "onnx", "mlmodel", "npz",
  ]
  /// Files that only exist at the top of one model.
  static let markerFiles: Set<String> = [
    "config.json", "model_index.json", "tokenizer.json", "tokenizer_config.json",
    "generation_config.json", "preprocessor_config.json", "scheduler_config.json",
    "adapter_config.json", "params.json", "modelfile",
  ]
  /// Some downloads describe the model in a manifest.json, but web apps ship
  /// one too; it marks a model only next to weights or weighted part folders.
  static let manifestFile = "manifest.json"
  /// Folders that are one model by their name (Core ML packages).
  static let bundleExtensions: Set<String> = ["mlpackage", "mlmodelc"]
  /// Parts of one model that are kept in folders of their own.
  static let componentFolders: Set<String> = [
    "text_encoder", "text_encoder_2", "text_encoder_3", "tokenizer", "tokenizer_2", "tokenizer_3",
    "transformer", "unet", "vae", "scheduler", "feature_extractor", "image_encoder",
    "safety_checker", "controlnet",
  ]
  /// Folders that by convention collect separate single-file models.
  static let collectionFolders: Set<String> = [
    "loras", "lora", "checkpoints", "embeddings", "controlnets", "upscale_models",
    "diffusion_models", "text_encoders", "clip", "clip_vision", "vae", "unet", "models", "gguf",
  ]
  static let scanDepth = 3
  /// Whether anything in the package looks like part of a model: weights, a
  /// model config, or a .bin (older PyTorch weights, Core ML data). Packages
  /// without any still show and move; this only decides the warning below.
  public static func looksLikeModel(_ package: ModelPackage) -> Bool {
    package.members.contains {
      let name = ($0.relative as NSString).lastPathComponent
      return isWeight(name) || isMarker(name) || (name as NSString).pathExtension.lowercased() == "bin"
    }
  }
  /// How many packages hold nothing that looks like a model, when that is
  /// most of them (and at least three): the chosen folder is probably the top
  /// of a share or a folder for other things. nil otherwise.
  public static func mostlyOtherThings(_ packages: [ModelPackage]) -> Int? {
    let other = packages.filter { !looksLikeModel($0) }.count
    return other >= 3 && other * 2 > packages.count ? other : nil
  }
  public static func isWeight(_ name: String) -> Bool {
    weightExtensions.contains((name as NSString).pathExtension.lowercased())
  }
  private static func isMarker(_ name: String) -> Bool {
    let lower = name.lowercased()
    return markerFiles.contains(lower) || lower.hasSuffix(".safetensors.index.json")
  }
  /// "model-00003.safetensors" and "model-00001-of-00003.gguf" belong to one set.
  private static func seriesKey(_ name: String) -> String {
    if let shard = shardName(name) { return shard.key }
    return name.replacingOccurrences(
      of: "[-_.]?[0-9]{3,}(?=\\.[A-Za-z0-9]+$)", with: "", options: .regularExpression)
  }
  /// What a folder is: one model, a folder that sorts several models, or
  /// neither (kept as one plain package, as before).
  /// Folders on another volume than `volume` (mounted inside the library)
  /// are left out and not read.
  static func shape(_ fs: SafeRoot, _ path: String, depth: Int, volume: UInt64) throws -> Shape {
    if bundleExtensions.contains((path as NSString).pathExtension.lowercased()) { return .model }
    var files = [String](), folders = [String]()
    for name in try fs.names(path) where !name.hasPrefix(".") {
      let s = try fs.stamp(join(path, name))
      if s.directory { if s.device == volume { folders.append(name) } } else if s.regular { files.append(name) }
    }
    if files.contains(where: isMarker) { return .model }
    let manifest = files.contains { $0.lowercased() == manifestFile }
    // A part folder counts only with its own config: ComfyUI also has folders
    // called "vae" or "unet", and those are collections of separate files.
    for folder in folders where componentFolders.contains(folder.lowercased()) {
      let inside = try fs.names(join(path, folder))
      if inside.contains(where: isMarker) || (manifest && inside.contains(where: isWeight)) {
        return .model
      }
    }
    let weights = files.filter(isWeight)
    if manifest && !weights.isEmpty { return .model }
    if !weights.isEmpty {
      if collectionFolders.contains((path as NSString).lastPathComponent.lowercased()) {
        return .container
      }
      if Set(weights.map(seriesKey)).count == 1 { return .model }
      // Several different weight files next to each other are the parts of
      // one model (a transformer, its VAE, its text encoder), unless the
      // folder also sorts other models into folders of its own.
      for folder in folders where !systemNames.contains(folder) {
        if try shape(fs, join(path, folder), depth: depth + 1, volume: volume) != .plain { return .container }
      }
      return .model
    }
    // A download kept under a single revision folder (a commit hash).
    if folders.count == 1,
      folders[0].range(of: "^[0-9a-f]{7,64}$", options: .regularExpression) != nil
    {
      return try shape(fs, join(path, folders[0]), depth: depth + 1, volume: volume) == .plain ? .plain : .model
    }
    guard depth < scanDepth else { return .plain }
    for folder in folders where !systemNames.contains(folder) {
      if try shape(fs, join(path, folder), depth: depth + 1, volume: volume) != .plain { return .container }
    }
    return .plain
  }
  public static func inspect(_ root: LibraryRoot, spec: PackageSpec, fs provided: SafeRoot? = nil)
    throws -> ModelPackage
  {
    let fs = try provided ?? root.openVerified()
    // Read in this same pass, so the device numbers can be compared: a package
    // only ever holds files on the library's own volume (see `Stamp`).
    let volume = try fs.stamp("").device
    var members = [Member]()
    var dirs = [PackageDirectory]()
    var issues = [String]()
    guard !spec.paths.isEmpty, spec.paths.allSatisfy(relativeSafe),
      Set(spec.paths).count == spec.paths.count, !spec.directory || spec.paths.count == 1
    else { throw ShelfError.message("模型包路径无效") }
    func walk(_ source: String, _ relative: String) throws {
      let s = try fs.stamp(source)
      if s.device != volume {
        issues.append("这里挂载了另一个磁盘或共享：\(relative.isEmpty ? source : relative)；不处理挂载点")
        return
      }
      if s.symlink {
        issues.append("不支持符号链接：\(relative.isEmpty ? source:relative)；请导出/物化独立包")
        return
      }
      if s.directory {
        dirs.append(PackageDirectory(source: source, relative: relative, stamp: s))
        for child in try fs.names(source) { try walk(join(source, child), join(relative, child)) }
      } else if s.regular {
        members.append(Member(source: source, relative: relative, stamp: s))
      } else {
        issues.append("不支持特殊文件：\(source)")
      }
    }
    for p in spec.paths {
      do { try walk(p, spec.directory ? "" : (p as NSString).lastPathComponent) } catch {
        issues.append(error.localizedDescription)
      }
    }
    members.sort { $0.relative < $1.relative }
    dirs.sort { $0.relative < $1.relative }
    let relativeSet = Set(members.map(\.relative))
    var sequences = [String: [(Int, Int, String)]]()
    var ggufHeaders = [String: [String: UInt64]]()
    for m in members {
      if let shard = shardName(m.relative) {
        sequences[shard.key, default: []].append((shard.number, shard.total, m.relative))
      }
      if m.relative.lowercased().hasSuffix(".gguf") {
        if !spec.directory && !spec.confirmed {
          let attachments = try fs.names(parentPath(m.source)).filter {
            $0.lowercased().hasSuffix(".gguf")
              && $0.range(of: "(?i)(mmproj|projector)", options: .regularExpression) != nil
          }
          if !attachments.isEmpty {
            issues.append("同目录存在 projector/mmproj 附件，归属不明确；请人工确认成员或整理成独立目录")
          }
        }
        do {
          let header = try GGUF.read(fs, path: m.source)
          ggufHeaders[m.relative] = header
          if let shard = shardName(m.relative) {
            if let count = header["split.count"], count != UInt64(shard.total) {
              issues.append("GGUF 分片头总数不一致：\(m.relative)")
            }
            if let no = header["split.no"], no + 1 != UInt64(shard.number) {
              issues.append("GGUF 分片头编号不一致：\(m.relative)")
            }
          } else if !spec.directory && !spec.confirmed
            && ((header["split.count"] ?? 1) > 1
              || m.relative.range(
                of: "(?i)(mmproj|projector|part[-_ ]?[0-9]+|shard[-_ ]?[0-9]+)",
                options: .regularExpression) != nil)
          {
            issues.append("非标准分片/附件需人工确认全部成员：\(m.relative)")
          }
        } catch { issues.append("GGUF 头无效 \(m.relative)：\(error.localizedDescription)") }
      }
      if m.relative.hasSuffix(".index.json") {
        let known =
          m.relative.hasSuffix(".safetensors.index.json") || m.relative.hasSuffix(".bin.index.json")
        var detected = known
        do {
          let json = try JSONSerialization.jsonObject(with: fs.read(m.source)) as? [String: Any]
          if json?["weight_map"] != nil { detected = true }
          if let map = json?["weight_map"] as? [String: String] {
            for ref in Set(map.values) {
              let resolved = join(parentPath(m.relative), ref)
              if !relativeSafe(ref) {
                issues.append("索引越界引用：\(ref)")
              } else if !relativeSet.contains(resolved) {
                issues.append("索引缺少成员：\(resolved)")
              }
            }
          } else if known || json?["weight_map"] != nil {
            throw ShelfError.message("权重索引缺少有效 weight_map")
          }
        } catch {
          if detected { issues.append("索引无效 \(m.relative)：\(error.localizedDescription)") }
        }
      }
    }
    for (_, shards) in sequences {
      let tensorCounts = Set(shards.compactMap { ggufHeaders[$0.2]?["split.tensors.count"] })
      if tensorCounts.count > 1 { issues.append("GGUF 分片 split.tensors.count 不一致") }
      let totals = Set(shards.map { $0.1 })
      let numbers = shards.map { $0.0 }
      if totals.count != 1 {
        issues.append("分片总数不一致：\(shards.map{$0.2}.joined(separator:", "))")
        continue
      }
      let total = shards[0].1
      if total < 1 || total > 10000 {
        issues.append("分片总数异常")
        continue
      }
      for n in 1...total where !numbers.contains(n) {
        issues.append("缺少分片 \(n)/\(total)：\(shards[0].2)")
      }
      if Set(numbers).count != numbers.count || numbers.contains(where: { $0 < 1 || $0 > total }) {
        issues.append("分片编号重复或越界")
      }
    }
    // Nonstandard split metadata remains authoritative even after manual registration.
    let nonstandard = ggufHeaders.filter {
      shardName($0.key) == nil && ($0.value["split.count"] ?? 1) > 1
    }
    if !nonstandard.isEmpty {
      let totals = Set(nonstandard.values.compactMap { $0["split.count"] })
      let numbers = nonstandard.values.compactMap { $0["split.no"] }
      if totals.count != 1 || totals.first! > 10000 || numbers.count != nonstandard.count
        || Set(numbers).count != numbers.count || Set(numbers) != Set(0..<(totals.first ?? 0))
      {
        issues.append("非标准 GGUF 分片头显示缺片或编号不一致；不能通过人工确认忽略")
      }
    }
    let dirNames = Set(dirs.map { ($0.relative as NSString).lastPathComponent })
    if (dirNames.contains("snapshots") && dirNames.contains("blobs"))
      || (dirNames.contains("manifests") && dirNames.contains("blobs"))
    {
      issues.append("受管理的 HF/Ollama 共享缓存：请先导出独立模型包")
    }
    let exts = Set(members.map { ($0.relative as NSString).pathExtension.lowercased() })
    let kind =
      exts.contains("safetensors")
      ? (spec.directory ? "MLX / safetensors 目录" : "safetensors")
      : exts.contains("gguf")
        ? (members.filter { $0.relative.hasSuffix(".gguf") }.count > 1 ? "GGUF 分片包" : "GGUF")
        : "普通文件包"
    return ModelPackage(
      id: digestID(root.id + "|" + spec.paths.sorted().joined(separator: "\u{0}")), rootID: root.id,
      spec: spec, kind: kind, members: members, directories: dirs, issues: issues)
  }
  struct Shard { var key: String, number: Int, total: Int }
  static func shardName(_ name: String) -> Shard? {
    let regex = try! NSRegularExpression(
      pattern: "^(.*)-([0-9]{5})-of-([0-9]{5})\\.(gguf|safetensors)$", options: .caseInsensitive)
    let s = name as NSString
    guard let m = regex.firstMatch(in: name, range: NSRange(location: 0, length: s.length)) else {
      return nil
    }
    return Shard(
      key: s.substring(with: m.range(at: 1)) + "." + s.substring(with: m.range(at: 4)),
      number: Int(s.substring(with: m.range(at: 2)))!,
      total: Int(s.substring(with: m.range(at: 3)))!)
  }
}
private enum GGUF {
  static func read(_ fs: SafeRoot, path: String) throws -> [String: UInt64] {
    let fd = try fs.file(path)
    defer { close(fd) }
    var consumed = 0
    func take(_ count: Int) throws -> Data {
      guard count >= 0, count <= 16 * 1024 * 1024, consumed + count <= 16 * 1024 * 1024 else {
        throw ShelfError.message("GGUF 元数据超出安全解析上限")
      }
      var b = [UInt8](repeating: 0, count: count)
      var o = 0
      while o < count {
        let n = b.withUnsafeMutableBytes {
          Darwin.read(fd, $0.baseAddress!.advanced(by: o), count - o)
        }
        if n <= 0 { throw ShelfError.message("GGUF 头截断") }
        o += n
      }
      consumed += count
      return Data(b)
    }
    func number(_ count: Int) throws -> UInt64 {
      try take(count).enumerated().reduce(UInt64(0)) { $0 | UInt64($1.element) << ($1.offset * 8) }
    }
    func string() throws -> String {
      let n = try number(8)
      guard n < 16 * 1024 * 1024 else { throw ShelfError.message("GGUF 字符串过长") }
      return String(decoding: try take(Int(n)), as: UTF8.self)
    }
    func value(_ type: UInt64, depth: Int = 0) throws -> UInt64? {
      guard depth < 3 else { throw ShelfError.message("GGUF 数组过深") }
      switch type {
      case 0, 1, 7: return try number(1)
      case 2, 3: return try number(2)
      case 4, 5, 6: return try number(4)
      case 10, 11, 12: return try number(8)
      case 8:
        _ = try string()
        return nil
      case 9:
        let t = try number(4)
        let n = try number(8)
        guard n <= 1_000_000 else { throw ShelfError.message("GGUF 数组过长") }
        for _ in 0..<n { _ = try value(t, depth: depth + 1) }
        return nil
      default: throw ShelfError.message("GGUF 未知元数据类型")
      }
    }
    guard try take(4) == Data("GGUF".utf8) else { throw ShelfError.message("缺少 GGUF magic") }
    let version = try number(4)
    guard [2, 3].contains(version) else { throw ShelfError.message("仅支持 GGUF v2/v3") }
    _ = try number(8)
    let n = try number(8)
    guard n <= 100_000 else { throw ShelfError.message("GGUF 元数据数量异常") }
    var result = [String: UInt64]()
    for _ in 0..<n {
      let k = try string()
      let type = try number(4)
      let v = try value(type)
      if let v = v { result[k] = v }
    }
    return result
  }
}
