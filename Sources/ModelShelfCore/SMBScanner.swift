import Foundation

public enum SMBScanner {
  public static func libraryRoot(remote: any SMBRemoteFileSystem, id: String? = nil) throws -> LibraryRoot {
    try remote.endpoint.validate()
    try remote.validateNamespace(remote.namespace)
    let root = try remote.requireIdentity("", expected: remote.namespace.root)
    return LibraryRoot(id: id ?? remote.endpoint.id, path: remote.endpoint.displayPath, stamp: stamp(root),
      volume: VolumeInfo(type: "smb-direct", source: remote.endpoint.displayPath, mount: remote.endpoint.displayPath, available: try remote.availableBytes, total: 0))
  }
  public static func stamp(_ entry: SMBEntry) -> Stamp {
    let seconds = Int64(clamping: entry.modificationTime / 10_000_000) - 11_644_473_600
    return Stamp(device: UInt64(entry.identity.volumeID, radix: 16) ?? 0, inode: UInt64(entry.identity.fileID, radix: 16) ?? 0, size: entry.size, seconds: seconds, nanos: Int64(entry.modificationTime % 10_000_000) * 100, mode: entry.kind == .file ? 0o100644 : entry.kind == .directory ? 0o040755 : 0, links: UInt32(clamping: entry.links))
  }
  public static func scan(remote: any SMBRemoteFileSystem, rootID: String? = nil, registrations: [PackageSpec] = []) throws
    -> [ModelPackage]
  {
    let root = try libraryRoot(remote: remote, id: rootID)
    let fs = SMBScanView(remote: remote)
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
    for name in names {
      if owned.contains(where: { $0 == name || $0.hasPrefix(name + "/") }) { continue }
      let s = try fs.stamp(name)
      if s.directory {
        specs.append(PackageSpec(name: name, paths: [name], directory: true))
        continue
      }
      if let shard = shardName(name) {
        groups[shard.key, default: []].append(name)
      } else {
        specs.append(PackageSpec(name: name, paths: [name], directory: false))
      }
    }
    for (name, paths) in groups {
      specs.append(PackageSpec(name: name, paths: paths.sorted(), directory: false))
    }
    return try specs.map { try inspect(remote: remote, rootID: root.id, spec: $0) }.sorted {
      $0.name.localizedStandardCompare($1.name) == .orderedAscending
    }
  }
  public static func inspect(remote: any SMBRemoteFileSystem, rootID: String? = nil, spec: PackageSpec)
    throws -> ModelPackage
  {
    let root = try libraryRoot(remote: remote, id: rootID)
    let fs = SMBScanView(remote: remote)
    var members = [Member]()
    var dirs = [PackageDirectory]()
    var issues = [String]()
    guard !spec.paths.isEmpty, spec.paths.allSatisfy(relativeSafe),
      Set(spec.paths).count == spec.paths.count, !spec.directory || spec.paths.count == 1
    else { throw ShelfError.message("模型包路径无效") }
    func walk(_ source: String, _ relative: String) throws {
      let s = try fs.stamp(source)
      if s.symlink {
        issues.append("不支持符号链接：\(relative.isEmpty ? source:relative)；请导出/物化独立包")
        return
      }
      if s.directory {
        dirs.append(PackageDirectory(source: source, relative: relative, stamp: s))
        for child in try fs.names(source) { try walk(join(source, child), join(relative, child)) }
      } else if s.regular {
        if s.links != 1 { issues.append("共享硬链接或链接数不明：\(source)；请先导出独立模型包") }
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
    let allRelative = members.map(\.relative) + dirs.map(\.relative)
    if Set(allRelative).count != allRelative.count || Set(members.map(\.source)).count != members.count {
      issues.append("成员目标相对路径重复或文件与目录冲突；请重新添加")
    }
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
          let header = try SMBGGUF.read(fs, path: m.source)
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
      ? "MLX / safetensors 目录"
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
private enum SMBGGUF {
  static func read(_ fs: SMBScanView, path: String) throws -> [String: UInt64] {
    let data = try fs.prefix(path, limit: 16 * 1024 * 1024)
    var consumed = 0
    func take(_ count: Int) throws -> Data {
      guard count >= 0, count <= 16 * 1024 * 1024, consumed + count <= data.count else {
        throw ShelfError.message("GGUF 头截断或元数据超出安全解析上限")
      }
      defer { consumed += count }
      return data.subdata(in: consumed..<(consumed + count))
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

private enum SMBPrefixStop: Error { case complete }
private struct SMBScanView {
  let remote: any SMBRemoteFileSystem
  func stamp(_ path: String) throws -> Stamp {
    guard let e = try remote.stat(path) else { throw ShelfError.message("SMB 成员不存在：\(path)") }
    return SMBScanner.stamp(e)
  }
  func exists(_ path: String) throws -> Bool { try remote.stat(path) != nil }
  func names(_ path: String = "") throws -> [String] {
    try remote.list(path).map { e in
      guard relativeSafe(e.name), !e.name.contains("/") else { throw ShelfError.message("SMB 枚举含不安全名称") }
      return e.name
    }.sorted()
  }
  func read(_ path: String) throws -> Data {
    let e = try remote.requireIdentity(path)
    guard e.size <= 16 * 1024 * 1024 else { throw ShelfError.message("元数据超过读取上限：\(path)") }
    var data = Data()
    try remote.readFile(path, expected: e.identity) {
      guard data.count + $0.count <= 16 * 1024 * 1024 else { throw ShelfError.message("元数据读取期间超过安全上限") }
      data.append($0)
    }
    return data
  }
  func prefix(_ path: String, limit: Int) throws -> Data {
    let e = try remote.requireIdentity(path)
    var data = Data()
    do {
      try remote.readFile(path, expected: e.identity) { chunk in
        data.append(chunk.prefix(limit - data.count))
        if data.count == limit { throw SMBPrefixStop.complete }
      }
    } catch SMBPrefixStop.complete { }
    return data
  }
}
