import Foundation
import XCTest

@testable import ModelShelfControl
@testable import ModelShelfCore
@testable import ModelShelfDesktop

/// The update check and the advice, with Hugging Face answered by a table.
final class UpdateTests: XCTestCase {
  static let commit = "10aa4ca578d04c6f5256c1bc22fc8405a09602b5"
  static let newCommit = "2222222222222222222222222222222222222222"
  static let weightSHA = String(repeating: "a", count: 64)

  func stamp(_ size: UInt64, _ seconds: Int64 = 1_700_000_000) -> Stamp {
    Stamp(device: 1, inode: UInt64.random(in: 1...1_000_000), size: size, seconds: seconds, nanos: 0, mode: 0o100644, links: 1)
  }
  /// A folder downloaded with `hf download --local-dir`.
  func downloaded(_ folder: String = "music/sonic-music3-8bit", readme: String) -> (ModelPackage, [String: Data]) {
    let name = (folder as NSString).lastPathComponent
    var files = [String: Data]()
    var members = [Member]()
    func add(_ relative: String, _ data: Data, size: UInt64? = nil) {
      files[folder + "/" + relative] = data
      members.append(Member(source: folder + "/" + relative, relative: relative, stamp: stamp(size ?? UInt64(data.count))))
    }
    add("README.md", Data(readme.utf8))
    add("config.json", Data("{}".utf8))
    add("model.safetensors", Data(), size: 5_000_000_000)
    add(".cache/huggingface/download/config.json.metadata", Data("\(Self.commit)\n9569f733dd77a5ee96e869ac34b909dc42eace21\n1794787924.77\n".utf8))
    add(".cache/huggingface/download/model.safetensors.metadata", Data("\(Self.commit)\n\(Self.weightSHA)\n1794787924.77\n".utf8))
    let package = ModelPackage(
      id: "p", rootID: "mac", spec: PackageSpec(name: name, paths: [folder], directory: true), kind: "MLX",
      members: members, directories: [], issues: [])
    return (package, files)
  }
  let readme = """
    ---
    library_name: mlx-audio
    base_model: SonicAI/Sonic-Music3
    ---
    # Sonic Music 3 · MLX 8-bit
    Other sizes: [4-bit](https://huggingface.co/mlx-community/Sonic-Music3-4bit), [bf16](https://huggingface.co/mlx-community/Sonic-Music3-bf16)
    ```python
    model = load("mlx-community/Sonic-Music3-8bit")
    ```
    """

  func testNamesAndVersions() throws {
    let tts = try XCTUnwrap(NameShape.parse("Qwen3-TTS-12Hz-1.7B-Base-bf16"))
    XCTAssertTrue(try XCTUnwrap(NameShape.parse("Qwen3.5-TTS-12Hz-1.7B-Base-bf16")).isNewer(than: tts))
    XCTAssertFalse(try XCTUnwrap(NameShape.parse("Qwen3.5-TTS-12Hz-0.6B-Base-bf16")).isNewer(than: tts), "Another size is another model")
    XCTAssertFalse(try XCTUnwrap(NameShape.parse("Qwen3-TTS-12Hz-1.7B-Base-bf16")).isNewer(than: tts))
    let music = try XCTUnwrap(NameShape.parse("Sonic-Music3-8bit"))
    XCTAssertTrue(try XCTUnwrap(NameShape.parse("Sonic-Music4-8bit")).isNewer(than: music))
    XCTAssertFalse(try XCTUnwrap(NameShape.parse("Sonic-Music4-4bit")).isNewer(than: music), "Another precision")
    XCTAssertEqual(music.search, "Sonic-Music")
    XCTAssertTrue(try XCTUnwrap(NameShape.parse("ltxv-13b-0.9.8-dev")).isNewer(than: try XCTUnwrap(NameShape.parse("ltxv-13b-0.9.7-dev"))))
    XCTAssertTrue(try XCTUnwrap(NameShape.parse("qwen-image-edit-2603-mflux-q8")).isNewer(than: try XCTUnwrap(NameShape.parse("qwen-image-edit-2512-mflux-q8"))))
    XCTAssertNil(NameShape.parse("Lumen-Image-Turbo"))
    XCTAssertEqual(NameShape.parse("Qwen3-TTS-12Hz-1.7B-Base-bf16")?.search, "TTS-12Hz-1.7B-Base-bf16")
  }

  func testReadingADownloadRecord() {
    let (package, files) = downloaded(readme: readme)
    let local = HFLocal.read(package) { files[$0] }
    XCTAssertEqual(local.commit, Self.commit)
    XCTAssertEqual(local.files["model.safetensors"]?.sha256, Self.weightSHA)
    XCTAssertEqual(local.files["config.json"]?.blob, "9569f733dd77a5ee96e869ac34b909dc42eace21")
    XCTAssertNil(local.files[".cache/huggingface/download/config.json.metadata"], "Records are not model files")
    XCTAssertEqual(local.upstream, ["SonicAI/Sonic-Music3"])
    XCTAssertEqual(local.mentioned, ["mlx-community/Sonic-Music3-4bit", "mlx-community/Sonic-Music3-bf16", "mlx-community/Sonic-Music3-8bit"])
    XCTAssertEqual(
      HFLocal.candidates(folder: "sonic-music3-8bit", mentioned: local.mentioned).first, "mlx-community/Sonic-Music3-8bit",
      "The README's name equal to the folder comes first")
    // The folder name is the user's own: never made into a repository name.
    XCTAssertFalse(HFLocal.candidates(folder: "my-private-name", mentioned: ["a/b"]).contains { $0.lowercased().contains("my-private-name") })
  }

  func testAStaleRecordAndALooseFile() {
    // A file changed after its record was written: the record no longer counts.
    var (package, files) = downloaded(readme: readme)
    let i = package.members.firstIndex { $0.relative == "model.safetensors" }!
    package.members[i].stamp = stamp(5_000_000_000, 1_794_800_000)
    XCTAssertNil(HFLocal.read(package) { files[$0] }.files["model.safetensors"]?.sha256)

    // A loose file whose record is under the folder --local-dir pointed at.
    let source = "loras/style/x.safetensors"
    let loose = ModelPackage(
      id: "l", rootID: "mac", spec: PackageSpec(name: "x.safetensors", paths: [source], directory: false), kind: "LoRA",
      members: [Member(source: source, relative: "x.safetensors", stamp: stamp(1000))], directories: [], issues: [])
    let record = ["loras/.cache/huggingface/download/style/x.safetensors.metadata": Data("\(Self.commit)\n\(Self.weightSHA)\n1794787924.77\n".utf8)]
    let local = HFLocal.read(loose) { record[$0] }
    XCTAssertEqual(local.commit, Self.commit)
    XCTAssertEqual(local.localDir, "loras")
    XCTAssertEqual(local.paths[source], "style/x.safetensors")
    XCTAssertEqual(local.files["style/x.safetensors"]?.sha256, Self.weightSHA)
  }

  /// Answers like huggingface.co for the requests in `pages` (path and query → JSON).
  func client(_ pages: [String: Any], log: UnsafeMutablePointer<[String]>? = nil) -> HFClient {
    HFClient { url in
      let key = url.path + (url.query.map { "?" + $0 } ?? "")
      log?.pointee.append(key)
      guard let page = pages[key] else { return (404, Data("{}".utf8)) }
      if let status = page as? Int { return (status, Data()) }
      return (200, try JSONSerialization.data(withJSONObject: page))
    }
  }
  func info(_ id: String, sha: String, weightSHA: String, extra: [[String: Any]] = [], readme: String = "r1") -> [String: Any] {
    [
      "id": id, "sha": sha, "lastModified": "2026-11-20T10:00:00.000Z",
      "siblings": [
        ["rfilename": "README.md", "blobId": readme, "size": 10],
        ["rfilename": "config.json", "blobId": "9569f733dd77a5ee96e869ac34b909dc42eace21", "size": 2],
        ["rfilename": "model.safetensors", "blobId": "x", "size": 5_000_000_000, "lfs": ["sha256": weightSHA, "size": 5_000_000_000]],
      ] + extra,
    ]
  }

  /// A model page as huggingface.co gives it, with the facts the
  /// generation check reads.
  func model(
    _ id: String, created: String, task: String? = nil, library: String? = nil, license: String? = nil,
    parameters: Int? = nil, architecture: String? = nil, base: String? = nil, weight: Int = 5_000_000_000
  ) -> [String: Any] {
    var card = [String: Any]()
    if let license { card["license"] = license }
    if let base { card["base_model"] = base }
    var page: [String: Any] = [
      "id": id, "sha": String(repeating: "5", count: 40), "createdAt": created, "cardData": card,
      "siblings": [
        ["rfilename": "config.json", "blobId": "9569f733dd77a5ee96e869ac34b909dc42eace21", "size": 2],
        ["rfilename": "model.safetensors", "blobId": "x", "size": weight, "lfs": ["sha256": "f", "size": weight]],
      ],
    ]
    if let task { page["pipeline_tag"] = task }
    if let library { page["library_name"] = library }
    if let parameters { page["safetensors"] = ["total": parameters] }
    if let architecture { page["config"] = ["model_type": architecture] }
    return page
  }
  func listed(_ id: String, _ created: String, task: String? = nil) -> [String: Any] {
    var item: [String: Any] = ["id": id, "createdAt": created]
    if let task { item["pipeline_tag"] = task }
    return item
  }
  static let list = "limit=200&sort=createdAt&direction=-1"
  static let copies = "limit=100&sort=createdAt&direction=-1"

  func testFindingTheSourceANewerCommitAndANewGeneration() throws {
    let (package, files) = downloaded(readme: readme)
    var log = [String]()
    let repo = "mlx-community/Sonic-Music3-8bit"
    let pages: [String: Any] = [
      "/api/models/mlx-community/Sonic-Music3-8bit/revision/\(Self.commit)": ["id": repo, "sha": Self.commit],
      "/api/models/\(repo)?blobs=true": info(repo, sha: Self.newCommit, weightSHA: String(repeating: "b", count: 64)),
      "/api/models/SonicAI/Sonic-Music3?blobs=true": model("SonicAI/Sonic-Music3", created: "2026-03-01T00:00:00.000Z", task: "text-to-audio"),
      "/api/models?search=Sonic&\(Self.list)&author=SonicAI": [
        listed("SonicAI/Sonic-Music4", "2026-11-25T00:00:00.000Z", task: "text-to-audio"),
        listed("SonicAI/Sonic-H3", "2026-10-01T00:00:00.000Z", task: "image-text-to-text"),
        listed("SonicAI/Sonic-Music2", "2025-10-01T00:00:00.000Z", task: "text-to-audio"),
      ],
      "/api/models/SonicAI/Sonic-Music4?blobs=true": model("SonicAI/Sonic-Music4", created: "2026-11-25T00:00:00.000Z", task: "text-to-audio"),
      "/api/models?filter=base_model:SonicAI/Sonic-Music4&filter=mlx-audio&\(Self.copies)": [
        listed("mlx-community/Sonic-Music4-4bit", "2026-11-26T00:00:00.000Z"), listed("mlx-community/Sonic-Music4-8bit", "2026-11-26T00:00:00.000Z"),
      ],
      "/api/models/mlx-community/Sonic-Music4-8bit?blobs=true": model("mlx-community/Sonic-Music4-8bit", created: "2026-11-26T00:00:00.000Z", weight: 6_000_000_000),
    ]
    let book = withUnsafeMutablePointer(to: &log) { pointer in
      UpdateChecker.run(
        [UpdateChecker.Item(package: package, read: { files[$0] }, known: { _ in nil })], book: UpdateBook(),
        client: client(pages, log: pointer))
    }
    let source = try XCTUnwrap(book.sources[package.target]?.source)
    XCTAssertEqual(source.repo, repo)
    XCTAssertEqual(source.how, "download-record")
    let findings = try XCTUnwrap(book.findings[package.target])
    XCTAssertEqual(findings.map(\.kind), [.updated, .newGeneration])
    guard findings.count == 2 else { return }
    XCTAssertEqual(findings[0].files, ["model.safetensors"])
    XCTAssertEqual(findings[0].comparedBy, "hash")
    XCTAssertEqual(findings[1].repo, "SonicAI/Sonic-Music4", "Not another kind of model by the same maker")
    let copies = try XCTUnwrap(findings[1].generation?.conversions)
    XCTAssertEqual(copies.map(\.repo), ["mlx-community/Sonic-Music4-8bit"], "One row per maker, the same quantisation")
    XCTAssertEqual(copies.first?.maker, "converter")
    XCTAssertEqual(copies.first?.others, ["4bit"])
    XCTAssertEqual(copies.first?.bytes, 6_000_000_000)
    XCTAssertEqual(findings[1].bytes, 6_000_000_000)
    XCTAssertFalse(log.contains { $0.contains("sonic-music3-8bit") }, "The folder name is never sent")
    XCTAssertEqual(book.lastRun?.checked, 1)
    XCTAssertNil(book.lastRun?.stopped)
    XCTAssertNotNil(book.checked?[package.target])

    // Next time the source is known: no identification requests.
    log = []
    _ = withUnsafeMutablePointer(to: &log) { UpdateChecker.run(
      [UpdateChecker.Item(package: package, read: { files[$0] }, known: { _ in nil })], book: book, client: client(pages, log: $0)) }
    XCTAssertFalse(log.contains { $0.contains("/revision/") })
  }

  /// A copy with no download record, whose card names the model it was made from.
  func converted(_ folder: String) -> (ModelPackage, [String: Data]) {
    let card = """
      ---
      library_name: mlx-serve
      base_model: Qwen/Qwen3.8-Coder-Next
      ---
      # Qwen3.8 Coder Next for mlx-serve
      https://huggingface.co/demo-labs/Qwen3.8-Coder-Next-MLX-Serve-mixed-4-8bit
      """
    var (package, files) = downloaded(folder, readme: card)
    package.members.removeAll { $0.relative.hasPrefix(".cache/") }
    files = files.filter { !$0.key.contains(".cache/") }
    return (package, files)
  }
  var qwenPages: [String: Any] {
    let created = "2026-11-20T00:00:00.000Z"
    return [
      "/api/models/demo-labs/Qwen3.8-Coder-Next-MLX-Serve-mixed-4-8bit?blobs=true": model(
        "demo-labs/Qwen3.8-Coder-Next-MLX-Serve-mixed-4-8bit", created: "2026-06-10T00:00:00.000Z", library: "mlx-serve",
        base: "Qwen/Qwen3.8-Coder-Next"),
      "/api/models/Qwen/Qwen3.8-Coder-Next?blobs=true": model(
        "Qwen/Qwen3.8-Coder-Next", created: "2026-06-01T00:00:00.000Z", task: "image-text-to-text", license: "qwen-community-1.0",
        parameters: 180_000_000_000, architecture: "qwen4_exp"),
      "/api/models?search=Qwen&\(Self.list)&author=Qwen": [
        listed("Qwen/Qwen4-35B-A3B-FP8", "2026-11-21T00:00:00.000Z", task: "image-text-to-text"),
        listed("Qwen/Qwen4-35B-A3B", created, task: "image-text-to-text"),
        listed("Qwen/Qwen-Image-2.1", "2026-10-01T00:00:00.000Z", task: "text-to-image"),
        listed("Qwen/Qwen3-TTS-12Hz-1.7B-Base", "2026-07-01T00:00:00.000Z", task: "text-to-speech"),
        listed("Qwen/Qwen3.5-72B", "2026-01-01T00:00:00.000Z", task: "text-generation"),
      ],
      "/api/models/Qwen/Qwen4-35B-A3B?blobs=true": model(
        "Qwen/Qwen4-35B-A3B", created: created, task: "image-text-to-text", license: "apache-2.0", parameters: 35_000_000_000,
        architecture: "qwen4_moe"),
      "/api/models?filter=base_model:Qwen/Qwen4-35B-A3B&filter=mlx-serve&\(Self.copies)": [
        listed("demo-labs/Qwen4-35B-A3B-MLX-Serve-8bit", "2026-11-22T00:00:00.000Z"),
      ],
      "/api/models?search=Qwen4-35B-A3B&filter=mlx-serve&\(Self.copies)": [
        listed("demo-labs/Qwen4-35B-A3B-MLX-Serve-8bit", "2026-11-22T00:00:00.000Z"),
        listed("tiny-quants/Qwen4-35B-A3B-MLX-Serve-mixed-4-8bit", "2026-11-23T00:00:00.000Z"),
        listed("tiny-quants/Qwen4-35B-A3B-MLX-Serve-ngram4", "2026-11-24T00:00:00.000Z"),
      ],
      "/api/models?filter=base_model:Qwen/Qwen4-35B-A3B&filter=mlx&\(Self.copies)&author=mlx-community": [
        listed("mlx-community/Qwen4-35B-A3B-8bit", "2026-11-21T00:00:00.000Z"),
        listed("mlx-community/Qwen4-35B-A3B-4bit", "2026-11-21T00:00:00.000Z"),
        listed("mlx-community/Qwen4-35B-A3B-3bit", "2026-11-21T00:00:00.000Z"),
      ],
      "/api/models/demo-labs/Qwen4-35B-A3B-MLX-Serve-8bit?blobs=true": model("demo-labs/Qwen4-35B-A3B-MLX-Serve-8bit", created: created, weight: 40_000_000_000),
      "/api/models/tiny-quants/Qwen4-35B-A3B-MLX-Serve-mixed-4-8bit?blobs=true": model("tiny-quants/Qwen4-35B-A3B-MLX-Serve-mixed-4-8bit", created: created, weight: 30_000_000_000),
      "/api/models/mlx-community/Qwen4-35B-A3B-4bit?blobs=true": model("mlx-community/Qwen4-35B-A3B-4bit", created: created, weight: 20_000_000_000),
    ]
  }

  func testANewGenerationOfACopyWithoutARecord() throws {
    let (package, files) = converted("llm/Qwen3.8-Coder-Next-MLX-Serve-mixed-4-8bit")
    let book = UpdateChecker.run([UpdateChecker.Item(package: package, read: { files[$0] }, known: { _ in nil })], book: UpdateBook(), client: client(qwenPages))
    let source = try XCTUnwrap(book.sources[package.target]?.source, "Named in its card after the folder, with weights of the same size")
    XCTAssertEqual(source.repo, "demo-labs/Qwen3.8-Coder-Next-MLX-Serve-mixed-4-8bit")
    XCTAssertEqual(source.how, "model-card")
    let found = try XCTUnwrap(book.findings[package.target]?.first { $0.kind == .newGeneration })
    XCTAssertEqual(found.repo, "Qwen/Qwen4-35B-A3B", "Not the FP8 copy, nor another kind of model")
    let g = try XCTUnwrap(found.generation)
    XCTAssertEqual(g.from.repo, "Qwen/Qwen3.8-Coder-Next")
    XCTAssertEqual(g.lineup, ["Qwen/Qwen4-35B-A3B"])
    XCTAssertFalse(g.renamed)
    XCTAssertEqual(g.format, "mlx-serve")
    XCTAssertEqual(g.quant, "mixed-4-8bit")
    XCTAssertEqual(g.converter, "demo-labs")
    XCTAssertEqual(g.conversions.map(\.repo), [
      "demo-labs/Qwen4-35B-A3B-MLX-Serve-8bit", "tiny-quants/Qwen4-35B-A3B-MLX-Serve-mixed-4-8bit", "mlx-community/Qwen4-35B-A3B-4bit",
    ], "Its maker first; someone else's only for the same quantisation; another format last; not the ngram4 add-on")
    XCTAssertEqual(g.conversions.map(\.maker), ["converter", "personal", "community"])
    XCTAssertEqual(g.conversions.map(\.sameFormat), [true, true, false])
    XCTAssertEqual(g.conversions[2].others, ["3bit", "8bit"])
    XCTAssertEqual(g.conversions[0].bytes, 40_000_000_000)

    // The advice: not like for like, and the licence is freer.
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    var input = Advisor.Input(
      findings: [found], usage: UsageSummary(daysUsed30: 4, daysUsed90: 9), usageSince: now.addingTimeInterval(-120 * 86400),
      hardware: HardwareInfo(chip: "Apple Silicon", memoryBytes: 256 << 30, gpuWorkingSetBytes: 200_000_000_000, macOS: "27.0"),
      weightsBytes: 5_000_000_000, macRoom: 500_000_000_000, onMac: true, macPath: "/m/" + package.target, macLibrary: "/m",
      target: package.target, flat: false, nested: false, idleOnMac: [], now: now)
    input.related = ["Qwen3.8-Coder-Next-style-lora.safetensors"]
    let advice = try XCTUnwrap(Advisor.advise(input))
    XCTAssertEqual(advice.level, .consider, "A new generation is never an outright upgrade")
    XCTAssertTrue(advice.reasons[0].contains("35B-A3B"))
    XCTAssertTrue(advice.reasons.contains { $0.contains("Coder-Next") && !$0.contains("lora") }, "Says which variant is missing")
    XCTAssertTrue(advice.reasons.contains { $0.contains("apache-2.0") })
    XCTAssertTrue(advice.reasons.contains { $0.contains("qwen4_moe") })
    XCTAssertTrue(advice.reasons.contains { $0.contains("style-lora") })
    XCTAssertEqual(
      advice.command,
      "hf download demo-labs/Qwen4-35B-A3B-MLX-Serve-8bit --revision \(String(repeating: "5", count: 40)) --local-dir \"/m/llm/Qwen4-35B-A3B-MLX-Serve-8bit\"",
      "Next to the old one, in its own folder")
    XCTAssertEqual(Advisor.advise(Advisor.Input(
      findings: [found], usage: UsageSummary(daysSampled30: 30, daysSampled90: 90), usageSince: now.addingTimeInterval(-120 * 86400),
      hardware: input.hardware, weightsBytes: 5_000_000_000, macRoom: 1, onMac: false, macPath: nil, macLibrary: "/m",
      target: package.target, flat: false, nested: false, idleOnMac: [], now: now))?.level, .skip, "Unused for 90 days")
  }

  func testAPrivateFolderNameIsNeverSent() throws {
    let (package, files) = converted("llm/my-private-llm")
    var log = [String]()
    let book = withUnsafeMutablePointer(to: &log) { pointer in
      UpdateChecker.run([UpdateChecker.Item(package: package, read: { files[$0] }, known: { _ in nil })], book: UpdateBook(), client: client(qwenPages, log: pointer))
    }
    XCTAssertNil(book.sources[package.target]?.source, "No name in its card matches the folder")
    XCTAssertEqual(book.findings[package.target]?.map(\.kind), [.newGeneration], "Its card still names the model it was made from")
    XCTAssertFalse(log.contains { $0.lowercased().contains("private") })
    XCTAssertFalse(log.isEmpty)
  }

  func testModelNamesAndGenerations() throws {
    let old = try XCTUnwrap(ModelName.parse("Qwen3.8-Coder-Next"))
    XCTAssertEqual(old.family, "qwen")
    XCTAssertEqual(old.version, [3, 8])
    XCTAssertEqual(old.words, ["coder", "next"])
    let next = try XCTUnwrap(ModelName.parse("Qwen4-35B-A3B"))
    XCTAssertEqual(next.sizes, ["35b", "a3b"])
    XCTAssertEqual(next.generation(after: old), false)
    XCTAssertNil(try XCTUnwrap(ModelName.parse("Qwen4-35B-A3B-FP8")).generation(after: old), "A converted copy is not a new model")
    XCTAssertNil(try XCTUnwrap(ModelName.parse("Qwen3.5-72B")).generation(after: old))
    let edit = try XCTUnwrap(ModelName.parse("Qwen-Image-Edit-2512"))
    XCTAssertEqual(edit.family, "qwen-image-edit")
    XCTAssertTrue(edit.dated)
    XCTAssertEqual(try XCTUnwrap(ModelName.parse("Qwen-Image-2.1")).generation(after: edit), true, "Renamed")
    XCTAssertNil(try XCTUnwrap(ModelName.parse("Qwen-Image-Edit-2509")).generation(after: edit))
    XCTAssertEqual(try XCTUnwrap(ModelName.parse("Qwen-Image-Edit-2603")).generation(after: edit), false)
    let h3 = try XCTUnwrap(ModelName.parse("Sonic-H3-Image"))
    XCTAssertEqual(h3.family, "sonic-h")
    XCTAssertNil(try XCTUnwrap(ModelName.parse("Sonic-H3-Image-PE")).generation(after: h3), "The same generation")
    XCTAssertNil(ModelName.parse("Lumen-Image-Turbo"))
    XCTAssertNil(ModelName.parse("LTX-Video"))
    XCTAssertEqual(ModelName.quant("Qwen3.8-Coder-Next-MLX-Serve-mixed-4-8bit"), "mixed-4-8bit")
    XCTAssertEqual(ModelName.quant("qwen-image-edit-2512-mflux-q8"), "q8")
    XCTAssertEqual(ModelName.bits("mixed-4-8bit"), [4, 8])
    XCTAssertEqual(ModelName.bits("q8"), ModelName.bits("8bit"))
    XCTAssertEqual(ModelName.core("Qwen4-35B-A3B-MLX-Serve-mixed-4-8bit"), "qwen4-35b-a3b")
    XCTAssertEqual(ModelName.core("qwen-image-2-1-mflux-q8"), ModelName.core("Qwen-Image-2.1"))
    XCTAssertNotEqual(ModelName.core("Qwen4-35B-A3B-MLX-Serve-ngram4"), ModelName.core("Qwen4-35B-A3B"))
    XCTAssertEqual(Advisor.generationLabel("Qwen4-35B-A3B").label, "Qwen4")
    XCTAssertEqual(Advisor.generationLabel("Qwen4-35B-A3B").rest, "35B-A3B")
    XCTAssertEqual(Advisor.generationLabel("Qwen3.8-Coder-Next").rest, "Coder-Next")
    XCTAssertEqual(Advisor.generationLabel("Qwen-Image-2.1").label, "Qwen-Image-2.1")
  }

  func testAdviceForARenamedGenerationWithSeveralModels() throws {
    let from = RepoFacts(repo: "Qwen/Qwen-Image-Edit-2512", created: nil, parameters: 20_400_000_000, license: "apache-2.0", architecture: nil, task: "image-to-image")
    let to = RepoFacts(repo: "Qwen/Qwen-Image-2.1", created: nil, parameters: 7_100_000_000, license: "qwen-research", architecture: nil, task: "text-to-image")
    var found = UpdateFinding(kind: .newGeneration, repo: to.repo)
    found.generation = Generation(
      from: from, to: to, renamed: true, lineup: ["Qwen/Qwen-Image-2.1", "Qwen/Qwen-Image-2.1-Turbo"], format: "mflux", quant: "q8",
      converter: "mflux-community", conversions: [])
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let advice = try XCTUnwrap(Advisor.advise(Advisor.Input(
      findings: [found], usage: UsageSummary(daysSampled30: 0, daysSampled90: 0), usageSince: now, hardware: HardwareInfo(chip: "Apple Silicon", memoryBytes: 64 << 30, gpuWorkingSetBytes: nil, macOS: "27.0"),
      weightsBytes: 1, macRoom: 1, onMac: true, macPath: nil, macLibrary: nil, target: "image/x", flat: false, nested: false, idleOnMac: [], now: now)))
    XCTAssertEqual(advice.level, .consider)
    XCTAssertTrue(advice.reasons[0].contains("Qwen-Image-2.1-Turbo") && advice.reasons[0].contains("Qwen-Image-2.1"), "Every model of the generation, by its full name")
    XCTAssertTrue(advice.reasons[1].contains("Qwen-Image-2.1") && advice.reasons[1].contains("71"), "The size with its numbers")
    XCTAssertTrue(advice.reasons.contains { $0.contains("qwen-research") })
    XCTAssertFalse(advice.reasons.contains { $0.contains("30") && ($0.contains("没用过") || $0.contains("Not used")) }, "No record is not disuse")
    XCTAssertNil(advice.command, "No copy, no command")
  }

  func testAModelOnADisconnectedLibraryKeepsItsFindings() {
    var book = UpdateBook()
    book.findings["video/nas-only"] = [UpdateFinding(kind: .newGeneration, repo: "a/b2")]
    book.findings["video/gone"] = [UpdateFinding(kind: .updated, repo: "a/c")]
    let result = UpdateChecker.run([], book: book, client: client([:]), keep: ["video/nas-only"])
    XCTAssertEqual(result.findings["video/nas-only"]?.map(\.kind), [.newGeneration])
    XCTAssertNil(result.findings["video/gone"])
  }

  func testOnlyTheReadmeChangedIsNotAnUpdate() throws {
    let (package, files) = downloaded(readme: readme)
    let repo = "mlx-community/Sonic-Music3-8bit"
    var book = UpdateBook()
    book.sources[package.target] = UpdateBook.Entry(source: ModelSource(repo: repo, commit: Self.commit, how: "download-record"), commit: Self.commit, tried: Date())
    let pages: [String: Any] = ["/api/models/\(repo)?blobs=true": info(repo, sha: Self.newCommit, weightSHA: Self.weightSHA, readme: "changed")]
    let result = UpdateChecker.run([UpdateChecker.Item(package: package, read: { files[$0] }, known: { _ in nil })], book: book, client: client(pages))
    XCTAssertEqual(result.findings[package.target]?.map(\.kind), [.docsOnly])
  }

  func testANewerFileInTheSameRepository() throws {
    var (package, files) = downloaded("video/ltxv", readme: "# LTX")
    package.members.removeAll { $0.relative.contains("model.safetensors") }
    let weight = "ltxv-13b-0.9.7-dev.safetensors"
    files["video/ltxv/.cache/huggingface/download/\(weight).metadata"] = Data("\(Self.commit)\n\(Self.weightSHA)\n1\n".utf8)
    package.members += [
      Member(source: "video/ltxv/\(weight)", relative: weight, stamp: stamp(28_000_000_000)),
      Member(source: "video/ltxv/.cache/huggingface/download/\(weight).metadata", relative: ".cache/huggingface/download/\(weight).metadata", stamp: stamp(100)),
    ]
    let repo = "Lightricks/LTX-Video"
    var book = UpdateBook()
    book.sources[package.target] = UpdateBook.Entry(source: ModelSource(repo: repo, commit: Self.commit, how: "manual"), commit: nil, tried: Date())
    let pages: [String: Any] = [
      "/api/models/\(repo)?blobs=true": [
        "id": repo, "sha": Self.newCommit,
        "siblings": [
          ["rfilename": "config.json", "blobId": "9569f733dd77a5ee96e869ac34b909dc42eace21", "size": 2],
          ["rfilename": weight, "size": 28_000_000_000, "lfs": ["sha256": Self.weightSHA]],
          ["rfilename": "ltxv-13b-0.9.8-dev.safetensors", "size": 29_000_000_000, "lfs": ["sha256": "d"]],
          ["rfilename": "ltxv-2b-0.9.8-distilled.safetensors", "size": 6_000_000_000, "lfs": ["sha256": "e"]],
        ],
      ]
    ]
    let result = UpdateChecker.run([UpdateChecker.Item(package: package, read: { files[$0] }, known: { _ in nil })], book: book, client: client(pages))
    let findings = try XCTUnwrap(result.findings[package.target])
    XCTAssertEqual(findings.map(\.kind), [.newerFile])
    XCTAssertEqual(findings.first?.files, ["ltxv-13b-0.9.8-dev.safetensors"], "Only the same series, not another size")
  }

  func testRepositoriesThatNeedASignIn() {
    let (package, files) = downloaded(readme: readme)
    let repo = "black-forest-labs/FLUX.1-dev"
    var book = UpdateBook()
    book.sources[package.target] = UpdateBook.Entry(source: ModelSource(repo: repo, how: "manual"), commit: nil, tried: Date())
    func run(_ pages: [String: Any]) -> [UpdateFinding]? {
      UpdateChecker.run([UpdateChecker.Item(package: package, read: { files[$0] }, known: { _ in nil })], book: book, client: client(pages))
        .findings[package.target]
    }
    XCTAssertEqual(run(["/api/models/\(repo)?blobs=true": 403])?.map(\.kind), [.loginNeeded])
    // Hugging Face says 401 for a repository that does not exist.
    XCTAssertEqual(run(["/api/models/\(repo)?blobs=true": 401])?.map(\.kind), [])
    // A gated repository still shows its files.
    var gated = info(repo, sha: Self.newCommit, weightSHA: String(repeating: "b", count: 64))
    gated["gated"] = "manual"
    let found = run(["/api/models/\(repo)?blobs=true": gated])
    XCTAssertEqual(found?.first?.kind, .updated)
    XCTAssertEqual(found?.first?.gated, true)
  }

  func testABranchDownloadIsNotOutOfDate() {
    let (package, files) = downloaded(readme: readme)
    let repo = "mlx-community/Sonic-Music3-8bit"
    var book = UpdateBook()
    book.sources[package.target] = UpdateBook.Entry(source: ModelSource(repo: repo, commit: Self.commit, how: "download-record"), commit: Self.commit, tried: Date())
    let pages: [String: Any] = [
      "/api/models/\(repo)?blobs=true": info(repo, sha: Self.newCommit, weightSHA: String(repeating: "b", count: 64)),
      "/api/models/\(repo)/refs": ["branches": [["name": "main", "targetCommit": Self.newCommit], ["name": "fp16", "targetCommit": Self.commit]]],
    ]
    let found = UpdateChecker.run([UpdateChecker.Item(package: package, read: { files[$0] }, known: { _ in nil })], book: book, client: client(pages))
      .findings[package.target]
    XCTAssertEqual(found?.map(\.kind), [.current])
    XCTAssertEqual(found?.first?.comparedBy, "branch")
    XCTAssertEqual(found?.first?.files, ["fp16"])
  }

  func testWithoutARecordSmallFilesAreHashedAndSizesProveNothing() throws {
    // No download record: config.json is compared by its git blob id, the
    // weight only by size, which cannot say it is the latest.
    var (package, files) = downloaded(readme: readme)
    package.members.removeAll { $0.relative.hasPrefix(".cache/") }
    files = files.filter { !$0.key.contains(".cache/") }
    files["music/sonic-music3-8bit/config.json"] = Data("{}".utf8)
    XCTAssertEqual(UpdateChecker.blob(Data("{}".utf8)), "9e26dfeeb6e641a33dae4961196235bdb965b21b")
    let repo = "mlx-community/Sonic-Music3-8bit"
    var book = UpdateBook()
    book.sources[package.target] = UpdateBook.Entry(source: ModelSource(repo: repo, how: "manual"), commit: nil, tried: Date())
    var page = info(repo, sha: Self.newCommit, weightSHA: String(repeating: "b", count: 64))
    var siblings = page["siblings"] as! [[String: Any]]
    siblings[1]["blobId"] = "9e26dfeeb6e641a33dae4961196235bdb965b21b"
    page["siblings"] = siblings
    let result = UpdateChecker.run(
      [UpdateChecker.Item(package: package, read: { files[$0] }, known: { _ in nil })], book: book,
      client: client(["/api/models/\(repo)?blobs=true": page]))
    let found = try XCTUnwrap(result.findings[package.target])
    XCTAssertEqual(found.count, 1)
    XCTAssertFalse(found[0].isNews)
    XCTAssertTrue(found[0].unsure, "Equal sizes do not make it the latest")
    XCTAssertEqual(result.sources[package.target]?.source?.verified, true, "An exact size match makes the source believable")

    // Another config.json: changed, and its blob id says so.
    siblings[1]["blobId"] = "0000000000000000000000000000000000000000"
    page["siblings"] = siblings
    let changed = UpdateChecker.run(
      [UpdateChecker.Item(package: package, read: { files[$0] }, known: { _ in nil })], book: book,
      client: client(["/api/models/\(repo)?blobs=true": page]))
    XCTAssertEqual(changed.findings[package.target]?.first?.kind, .updated)
    XCTAssertEqual(changed.findings[package.target]?.first?.comparedBy, "hash")
  }

  func testTooManyRequestsStopsTheCheck() {
    let (a, filesA) = downloaded("music/a", readme: readme)
    let (b, filesB) = downloaded("music/b", readme: readme)
    var book = UpdateBook()
    for p in [a, b] {
      book.sources[p.target] = UpdateBook.Entry(source: ModelSource(repo: "org/" + p.name, commit: Self.commit, how: "download-record"), commit: Self.commit, tried: Date())
      book.findings[p.target] = [UpdateFinding(kind: .updated, repo: "org/" + p.name)]
    }
    var log = [String]()
    let result = withUnsafeMutablePointer(to: &log) { pointer in
      UpdateChecker.run(
        [UpdateChecker.Item(package: a, read: { filesA[$0] }, known: { _ in nil }), UpdateChecker.Item(package: b, read: { filesB[$0] }, known: { _ in nil })],
        book: book, client: HFClient { url in pointer.pointee.append(url.path); return (429, Data()) })
    }
    XCTAssertEqual(log.count, 1, "Nothing more is sent after a 429")
    XCTAssertEqual(result.findings[b.target]?.map(\.kind), [.updated], "Old findings stay")
    XCTAssertEqual(result.lastRun?.stopped, "too_many")
    XCTAssertEqual(result.lastRun?.checked, 0)
  }

  func testWeightsOfTheSameFormatOnly() {
    func sib(_ path: String, _ size: UInt64) -> HFClient.Sibling { HFClient.Sibling(path: path, size: size, blob: nil, sha256: nil) }
    let repo = HFClient.Info(id: "a/b", sha: "s", lastModified: nil, createdAt: nil, gated: false, siblings: [
      sib("model.safetensors", 500), sib("pytorch_model.bin", 500), sib("original/consolidated.pth", 500), sib("onnx/model.onnx", 500),
    ])
    XCTAssertEqual(repo.weightsBytes(like: ["safetensors"]), 500)
    let quants = HFClient.Info(id: "a/c", sha: "s", lastModified: nil, createdAt: nil, gated: false, siblings: [
      sib("m-Q4_K_M.gguf", 4), sib("m-Q8_0.gguf", 8),
    ])
    XCTAssertNil(quants.weightsBytes(like: ["gguf"]), "Which quantisation is meant cannot be told")
    let shards = HFClient.Info(id: "a/d", sha: "s", lastModified: nil, createdAt: nil, gated: false, siblings: [
      sib("m-00001-of-00002.gguf", 4), sib("m-00002-of-00002.gguf", 4),
    ])
    XCTAssertEqual(shards.weightsBytes(like: ["gguf"]), 8)
  }

  func testFindingsSurviveAnOfflineCheck() {
    let (package, files) = downloaded(readme: readme)
    var book = UpdateBook()
    book.sources[package.target] = UpdateBook.Entry(source: ModelSource(repo: "a/b", how: "manual"), commit: nil, tried: Date())
    book.findings[package.target] = [UpdateFinding(kind: .updated, repo: "a/b")]
    let offline = HFClient { _ in throw URLError(.notConnectedToInternet) }
    let result = UpdateChecker.run([UpdateChecker.Item(package: package, read: { files[$0] }, known: { _ in nil })], book: book, client: offline)
    XCTAssertEqual(result.findings[package.target]?.map(\.kind), [.updated])
    XCTAssertEqual(result.lastRun?.stopped, "offline")
  }

  func testAdviceFollowsUseAndHardware() {
    let hardware = HardwareInfo(chip: "Apple Silicon", memoryBytes: 256 << 30, gpuWorkingSetBytes: 200_000_000_000, macOS: "27.0")
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let update = UpdateFinding(kind: .updated, repo: "a/b", commit: "c", files: ["model.safetensors"], bytes: 30_000_000_000)
    func input(_ findings: [UpdateFinding], usage: UsageSummary, since days: Double = 120, room: UInt64 = 500_000_000_000) -> Advisor.Input {
      Advisor.Input(
        findings: findings, usage: usage, usageSince: now.addingTimeInterval(-days * 86400), hardware: hardware,
        weightsBytes: 30_000_000_000, macRoom: room, onMac: true, macPath: "/m/video/b", macLibrary: "/m", target: "video/b",
        flat: false, nested: false, idleOnMac: ["big-idle"], now: now)
    }
    let used = UsageSummary(daysUsed30: 12, daysUsed90: 30, lastUsed: now.addingTimeInterval(-3 * 86400), apps: ["ComfyUI"])
    let upgrade = Advisor.advise(input([update], usage: used))
    XCTAssertEqual(upgrade?.level, .upgrade)
    XCTAssertEqual(upgrade?.command, "hf download a/b \"model.safetensors\" --revision c --local-dir \"/m/video/b\"", "Only the changed files, at the checked commit")
    XCTAssertTrue(upgrade?.reasons.contains { $0.contains("ComfyUI") } == true)
    XCTAssertEqual(Advisor.advise(input([update], usage: UsageSummary()))?.level, .skip, "Not used in 90 days")
    XCTAssertEqual(Advisor.advise(input([update], usage: UsageSummary(), since: 10))?.level, .consider, "Too early to tell")
    var huge = update
    huge.bytes = 260_000_000_000
    XCTAssertEqual(Advisor.advise(input([huge], usage: used))?.level, .skip, "Does not fit")
    let guess = UpdateFinding(kind: .newerRepo, repo: "a/b2", bytes: 30_000_000_000)
    XCTAssertEqual(Advisor.advise(input([guess], usage: used))?.level, .consider, "Names are only a guess")
    XCTAssertNil(Advisor.advise(input([UpdateFinding(kind: .docsOnly, repo: "a/b")], usage: used)))
    let tight = Advisor.advise(input([guess], usage: used, room: 1))
    XCTAssertTrue(tight?.reasons.contains { $0.contains("big-idle") } == true, "Says what could make room")
    var near = update
    near.bytes = 160_000_000_000
    XCTAssertEqual(Advisor.advise(input([near], usage: used))?.level, .consider, "80% of the GPU memory leaves too little room")
    var moved = update
    moved.removed = ["model-00001-of-00002.safetensors"]
    let resharded = Advisor.advise(input([moved], usage: used))
    XCTAssertNil(resharded?.command, "Updating in place would leave old files behind")
    var unverified = input([update], usage: used)
    unverified.verified = false
    XCTAssertEqual(Advisor.advise(unverified)?.level, .consider)
    XCTAssertNil(Advisor.advise(unverified)?.command)
    // Only days on which the app ran count: 10 of them say nothing about disuse.
    XCTAssertEqual(Advisor.advise(input([update], usage: UsageSummary(daysSampled30: 3, daysSampled90: 10)))?.level, .consider)
    XCTAssertEqual(Advisor.advise(input([update], usage: UsageSummary(daysSampled30: 20, daysSampled90: 60)))?.level, .skip)
  }

  func testUsageIsCountedByDay() throws {
    let base = FileManager.default.currentDirectoryPath + "/.test-data/usage-" + UUID().uuidString.prefix(8)
    let store = try JournalStore(path: base)
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let log = UsageLog(store: store, now: now.addingTimeInterval(-100 * 86400))
    log.noteUse(["video/ltx": ["ComfyUI"]], now: now)
    log.noteUse(["video/ltx": ["ComfyUI", "python3"]], now: now.addingTimeInterval(60))
    log.noteUse(["video/ltx": ["ComfyUI"]], now: now.addingTimeInterval(-40 * 86400))
    log.noteFetch("video/ltx", byAI: true, now: now)
    let summary = log.summary("video/ltx", now: now)
    XCTAssertEqual(summary.daysUsed30, 1)
    XCTAssertEqual(summary.daysUsed90, 2)
    XCTAssertEqual(summary.apps.first, "ComfyUI")
    XCTAssertEqual(summary.aiFetches, 1)
    XCTAssertEqual(summary.daysSampled30, 1)
    XCTAssertEqual(summary.daysSampled90, 2)
    log.save(now)
    let again = UsageLog(store: store)
    XCTAssertEqual(again.summary("video/ltx", now: now).daysUsed90, 2)
    try? FileManager.default.removeItem(atPath: base)
  }

  func testRepositoryNamesFromWhatPeopleType() {
    XCTAssertEqual(UpdateService.repoName("https://huggingface.co/mlx-community/Qwen3-8B-4bit/tree/main"), "mlx-community/Qwen3-8B-4bit")
    XCTAssertEqual(UpdateService.repoName(" org/name "), "org/name")
    XCTAssertNil(UpdateService.repoName("just-a-name"))
    XCTAssertNil(UpdateService.repoName("org/na me"))
  }
}
