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

  func testFindingTheSourceAndANewerCommit() throws {
    let (package, files) = downloaded(readme: readme)
    var log = [String]()
    let repo = "mlx-community/Sonic-Music3-8bit"
    let pages: [String: Any] = [
      "/api/models/mlx-community/Sonic-Music3-8bit/revision/\(Self.commit)": ["id": repo, "sha": Self.commit],
      "/api/models/\(repo)?blobs=true": info(repo, sha: Self.newCommit, weightSHA: String(repeating: "b", count: 64)),
      "/api/models?search=Sonic-Music&limit=100&sort=createdAt&direction=-1&author=mlx-community": [["id": repo], ["id": "mlx-community/Sonic-Music4-8bit", "createdAt": "2026-11-25T00:00:00.000Z"]],
      "/api/models/mlx-community/Sonic-Music4-8bit?blobs=true": info("mlx-community/Sonic-Music4-8bit", sha: Self.newCommit, weightSHA: "c"),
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
    XCTAssertEqual(findings.map(\.kind), [.updated, .newerRepo])
    XCTAssertEqual(findings[0].files, ["model.safetensors"])
    XCTAssertEqual(findings[0].comparedBy, "hash")
    XCTAssertEqual(findings[1].repo, "mlx-community/Sonic-Music4-8bit")
    XCTAssertEqual(findings[1].bytes, 5_000_000_000)
    XCTAssertFalse(log.contains { $0.contains("sonic-music3-8bit") }, "The folder name is never sent")

    // Next time the source is known: no identification requests.
    log = []
    _ = withUnsafeMutablePointer(to: &log) { UpdateChecker.run(
      [UpdateChecker.Item(package: package, read: { files[$0] }, known: { _ in nil })], book: book, client: client(pages, log: $0)) }
    XCTAssertFalse(log.contains { $0.contains("/revision/") })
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
