import Foundation
import ModelShelfControl
import ModelShelfCore

/// Looks for a newer generation of the model a local copy was made from
/// ("Qwen3.8-Coder-Next" → "Qwen4-35B-A3B"), and for copies of the new one
/// made for the same format as the local copy.
///
/// Only public names are sent: repository names from model cards and
/// Hugging Face's own answers, and words taken from them.
public enum GenerationCheck {
  /// What a local copy is.
  public struct Local: Equatable {
    /// Its library tag ("mlx-serve", "mflux"), from its card.
    public var format: String?
    /// Its quantisation ("mixed-4-8bit").
    public var quant: String?
    /// Who made it: the author of its repository.
    public var converter: String?
    /// File types of its weights ("safetensors").
    public var extensions: Set<String>
    public init(format: String?, quant: String?, converter: String?, extensions: Set<String>) {
      self.format = format
      self.quant = quant
      self.converter = converter
      self.extensions = extensions
    }
  }
  /// Groups that publish copies for a format.
  static let community: Set<String> = ["mlx-community", "mflux-community", "lmstudio-community"]
  /// Libraries whose repositories are copies converted from another model.
  static let converted: Set<String> = ["mlx", "mlx-serve", "mlx-audio", "mlx-vlm", "mflux", "gguf"]
  /// Tasks a new generation may move between ("image-to-image" → "text-to-image").
  static let taskGroups: [Set<String>] = [
    ["text-generation", "image-text-to-text"], ["text-to-image", "image-to-image"],
    ["text-to-video", "image-to-video", "image-text-to-video", "video-to-video"],
  ]
  static func compatible(_ a: String?, _ b: String?) -> Bool {
    guard let a, let b else { return true }
    return a == b || taskGroups.contains { $0.contains(a) && $0.contains(b) }
  }
  static func name(_ repo: String) -> String { String(repo.split(separator: "/").last ?? "") }
  static func author(_ repo: String) -> String { String(repo.split(separator: "/").first ?? "") }

  /// The original model behind `repo`: followed through its card while it
  /// is itself a converted copy, at most two steps.
  public static func origin(of repo: String, client: HFClient) throws -> HFClient.Info {
    var info = try client.info(repo)
    for _ in 0..<2 {
      let copy = converted.contains(info.library ?? "") || !(ModelName.parse(name(info.id))?.conversion.isEmpty ?? true)
      guard copy, let up = info.baseModels.first(where: { $0.lowercased() != info.id.lowercased() }),
        let next = try? client.info(up)
      else { break }
      info = next
    }
    return info
  }

  /// The newest later model by the same author that is a newer generation
  /// of `old`, with copies of it like `local`; or a finding that `old` is
  /// still the latest. Nil when its name has no version: generations cannot
  /// be told apart then.
  public static func check(_ old: HFClient.Info, local: Local, client: HFClient) throws -> UpdateFinding? {
    let facts = old.facts
    let latest = UpdateFinding(kind: .latestGeneration, repo: old.id, date: old.createdAt)
    guard let oldName = ModelName.parse(facts.name) else { return nil }
    // The first word of the name ("Qwen" of "Qwen-Image-Edit"), so that a
    // renamed successor is listed too.
    let word = String(oldName.familyText.split(separator: "-").first ?? "")
    guard word.count >= 2 else { return latest }
    struct Candidate {
      var item: HFClient.Listed
      var name: ModelName
      var renamed: Bool
    }
    var candidates = [Candidate]()
    for item in try client.list(search: word, author: facts.author, limit: 200) where item.id.lowercased() != old.id.lowercased() {
      if let created = facts.created, let theirs = item.createdAt, theirs <= created { continue }
      guard let theirs = ModelName.parse(name(item.id)), let renamed = theirs.generation(after: oldName),
        compatible(item.task, facts.task)
      else { continue }
      // Without a task to compare, it must at least carry the same words ("ASR").
      if item.task == nil || facts.task == nil, !Set(oldName.words).isSubset(of: Set(theirs.words)) { continue }
      candidates.append(Candidate(item: item, name: theirs, renamed: renamed))
    }
    guard !candidates.isEmpty else { return latest }
    // A successor in the same family first, by version; renamed ones by date.
    func ahead(_ a: Candidate, _ b: Candidate) -> Bool {
      if a.renamed != b.renamed { return !a.renamed }
      if !a.renamed, a.name.version != b.name.version { return ModelName.newer(a.name.version, than: b.name.version) }
      return (a.item.createdAt ?? .distantPast) > (b.item.createdAt ?? .distantPast)
    }
    let lead = candidates.sorted(by: ahead)[0]
    let lineup = candidates.filter { $0.name.family == lead.name.family && $0.name.version == lead.name.version }
    // Of that generation, the one most like the old model: shared words,
    // then fewest other words, then the first published.
    let old = Set(oldName.words)
    let best = lineup.sorted { a, b in
      let sa = old.intersection(a.name.words).count, sb = old.intersection(b.name.words).count
      if sa != sb { return sa > sb }
      let ea = Set(a.name.words).subtracting(old).count, eb = Set(b.name.words).subtracting(old).count
      if ea != eb { return ea < eb }
      return (a.item.createdAt ?? .distantFuture) < (b.item.createdAt ?? .distantFuture)
    }[0]
    let to = try client.info(best.item.id)
    let copies = try conversions(of: to, local: local, client: client)
    var f = UpdateFinding(kind: .newGeneration, repo: to.id, date: to.createdAt, bytes: copies.first?.bytes)
    f.gated = to.gated ? true : nil
    f.generation = Generation(
      from: facts, to: to.facts, renamed: best.renamed,
      lineup: lineup.sorted { ($0.item.createdAt ?? .distantPast) < ($1.item.createdAt ?? .distantPast) }.map(\.item.id),
      format: local.format, quant: local.quant, converter: local.converter, conversions: copies)
    return f
  }

  static func sameQuant(_ a: String?, _ b: String?) -> Bool {
    guard let a, let b else { return a == nil && b == nil }
    return ModelName.bits(a) == ModelName.bits(b) && a.contains("mixed") == b.contains("mixed")
  }

  /// Copies of `to` for the local format, one per maker, best first, at most
  /// four: the local copy's maker, the model's author and community groups;
  /// someone else's only when none of those has the same quantisation.
  static func conversions(of to: HFClient.Info, local: Local, client: HFClient) throws -> [Conversion] {
    guard let format = local.format else { return [] }
    // A list that fails costs its rows only; out of requests or offline ends the check.
    func listed(search: String? = nil, author: String? = nil, tags: [String]) throws -> [HFClient.Listed] {
      do {
        return try client.list(search: search, author: author, tags: tags, limit: 100)
      } catch {
        if client.budget == 0 { throw error }
        return []
      }
    }
    var found = [String: (HFClient.Listed, Bool)]()
    for item in try listed(tags: ["base_model:" + to.id, format]) { found[item.id] = (item, true) }
    // Copies of copies ("…-mixed-4-8bit" made from "…-8bit") carry the name.
    for item in try listed(search: name(to.id), tags: [format]) where found[item.id] == nil {
      found[item.id] = (item, true)
    }
    if format != "mlx", format.hasPrefix("mlx") {
      for item in try listed(author: "mlx-community", tags: ["base_model:" + to.id, "mlx"]) where found[item.id] == nil {
        found[item.id] = (item, false)
      }
    }
    let core = ModelName.core(name(to.id))
    var byMaker = [String: [(id: String, item: HFClient.Listed, same: Bool, quant: String?)]]()
    for (id, (item, same)) in found where ModelName.core(name(id)) == core {
      byMaker[author(id), default: []].append((id, item, same, ModelName.quant(name(id))))
    }
    let localBits = Set(local.quant.map(ModelName.bits) ?? [])
    var rows = [Conversion]()
    for (maker, list) in byMaker {
      // The same quantisation; else one whose bits the local copy uses, fewest first.
      let ordered = list.sorted { a, b in
        let qa = sameQuant(a.quant, local.quant), qb = sameQuant(b.quant, local.quant)
        if qa != qb { return qa }
        let ba = Set(a.quant.map(ModelName.bits) ?? []).isDisjoint(with: localBits) ? 1 : 0
        let bb = Set(b.quant.map(ModelName.bits) ?? []).isDisjoint(with: localBits) ? 1 : 0
        if ba != bb { return ba < bb }
        let na = ModelName.bits(a.quant ?? "").first ?? 99, nb = ModelName.bits(b.quant ?? "").first ?? 99
        if na != nb { return na < nb }
        return a.id < b.id
      }
      let pick = ordered[0]
      let kind = maker.lowercased() == local.converter?.lowercased() ? "converter"
        : maker.lowercased() == author(to.id).lowercased() ? "upstream"
        : community.contains(maker.lowercased()) ? "community" : "personal"
      var row = Conversion(
        repo: pick.id, commit: "", created: pick.item.createdAt, quant: pick.quant, format: pick.same ? format : pick.item.library,
        maker: kind, sameFormat: pick.same, sameQuant: sameQuant(pick.quant, local.quant),
        others: ordered.dropFirst().compactMap(\.quant).filter { $0 != pick.quant })
      row.others = Array(Set(row.others)).sorted()
      rows.append(row)
    }
    // The new model itself, when the local copy is in its format.
    if to.library == format { rows.append(Conversion(repo: to.id, commit: to.sha, created: to.createdAt, format: format, maker: "upstream", sameFormat: true, sameQuant: local.quant == nil)) }
    let trusted = rows.filter { $0.maker != "personal" && $0.sameFormat }
    rows = rows.filter { row in
      guard row.maker == "personal" else { return true }
      guard row.sameFormat else { return false }
      return trusted.isEmpty || (row.sameQuant && !trusted.contains(where: \.sameQuant))
    }
    let rank = ["converter": 0, "upstream": 1, "community": 2, "personal": 3]
    rows.sort { a, b in
      if a.sameFormat != b.sameFormat { return a.sameFormat }
      if rank[a.maker] != rank[b.maker] { return rank[a.maker, default: 3] < rank[b.maker, default: 3] }
      if a.sameQuant != b.sameQuant { return a.sameQuant }
      return (a.created ?? .distantPast) > (b.created ?? .distantPast)
    }
    var result = [Conversion]()
    for var row in rows.prefix(4) {
      guard let info = try? client.info(row.repo) else {
        if client.budget == 0 { throw HFClient.Failure.budget }
        continue
      }
      row.commit = info.sha
      row.created = info.createdAt ?? row.created
      row.license = info.license
      row.gated = info.gated ? true : nil
      row.bytes = info.weightsBytes(like: local.extensions)
        ?? info.weightsBytes(like: Set(info.siblings.map { ($0.path as NSString).pathExtension.lowercased() }))
      result.append(row)
    }
    return result
  }
}
