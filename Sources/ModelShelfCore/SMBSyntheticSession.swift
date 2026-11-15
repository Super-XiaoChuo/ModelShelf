import Foundation

/// Explicit opt-in for this project's synthetic wire acceptance. This is not
/// NAS credential configuration and never reads system shares or passwords.
public struct SMBSyntheticSession: Codable {
  public var fixtureRoot: String
  public var endpoint: SMBEndpoint
  public static func load(_ path: String) throws -> Self {
    let project = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).resolvingSymlinksInPath().path
    let prefix = project + "/.test-data/smb-loopback-v3/run-"
    let url = URL(fileURLWithPath: path).standardizedFileURL
    guard url.path.hasPrefix(prefix), url.resolvingSymlinksInPath() == url else {
      throw ShelfError.message("仅允许项目 v3 隔离合成会话配置")
    }
    let config = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    let rootURL = URL(fileURLWithPath: config.fixtureRoot).standardizedFileURL
    guard rootURL.path.hasPrefix(prefix), rootURL.path == config.fixtureRoot,
      rootURL.resolvingSymlinksInPath() == rootURL,
      url.deletingLastPathComponent().path == config.fixtureRoot,
      config.endpoint.user == "fixture", config.endpoint.domain == "WORKGROUP",
      config.endpoint.share == "modelshelf_fixture", config.endpoint.rootPath.isEmpty else {
      throw ShelfError.message("合成 SMB 会话路径或账号范围不符")
    }
    try config.endpoint.validate()
    let root = try SafeRoot(path: config.fixtureRoot)
    guard try root.volume().type == "apfs",
      try root.read("SYNTHETIC_SESSION", limit: 128) == Data("ModelShelf synthetic SMB production v3\n".utf8) else {
      throw ShelfError.message("缺少合成会话标记")
    }
    for name in ["local", "state"] {
      let child = join(config.fixtureRoot, name)
      guard URL(fileURLWithPath: child).resolvingSymlinksInPath().path == child,
        try SafeRoot(path: child).volume().type == "apfs" else {
        throw ShelfError.message("合成会话目录须位于同一项目 APFS 测试根")
      }
    }
    return config
  }
  public func factory(expected: SMBNamespaceIdentity? = nil) -> SMBTransportFactory {
    { requested in
      guard requested == endpoint else { throw ShelfError.message("会话 SMB 地址变化；停止连接") }
      return try SMBTransportAdapter(endpoint: endpoint, password: "fixture-only-password", expectedNamespace: expected)
    }
  }
  public func configure(_ store: JournalStore) throws -> Configuration {
    var config = try store.loadConfig()
    if let previous = config.smbEndpoint {
      guard previous == endpoint, config.smbNamespace != nil,
        config.local?.path == join(fixtureRoot, "local") else {
        throw ShelfError.message("已持久化会话与当前配置不符；保留原任务")
      }
      return config
    }
    guard try store.jobs().isEmpty, config.local == nil, config.remote == nil else {
      throw ShelfError.message("合成会话需要独立的新配置目录")
    }
    let remote = try factory()(endpoint)
    config.local = try LibraryRoot.capture(join(fixtureRoot, "local"))
    config.remote = try SMBScanner.libraryRoot(remote: remote)
    config.smbEndpoint = endpoint; config.smbNamespace = remote.namespace
    try store.saveConfig(config)
    return config
  }
}
