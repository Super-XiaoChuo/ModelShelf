import Foundation

/// Public protocol metadata, not a filename/hash/transaction-token ownership claim.
/// The current verified profile uses real FILE_INTERNAL_INFORMATION + FS volume
/// serial + CREATE time, scoped to a server GUID and a retained server epoch.
public struct SMBIdentity: Codable, Equatable, Hashable {
  public var serverGUID: String
  public var volumeID: String
  public var fileID: String
  public var creationTime: UInt64
  public init(serverGUID: String, volumeID: String, fileID: String, creationTime: UInt64) {
    self.serverGUID = serverGUID; self.volumeID = volumeID
    self.fileID = fileID; self.creationTime = creationTime
  }
  public var isUsable: Bool {
    func hex(_ s: String, count: Int) -> Bool {
      s.count == count && s.allSatisfy { $0.isHexDigit } && s.contains { $0 != "0" }
    }
    return hex(serverGUID, count: 32) && hex(volumeID, count: 8)
      && hex(fileID, count: 16) && creationTime > 0
  }
}

public struct SMBNamespaceIdentity: Codable, Equatable {
  public var serverGUID: String, volumeID: String
  public var root: SMBIdentity
  public init(serverGUID: String, volumeID: String, root: SMBIdentity) {
    self.serverGUID = serverGUID; self.volumeID = volumeID; self.root = root
  }
  public var isUsable: Bool {
    root.isUsable && root.serverGUID == serverGUID && root.volumeID == volumeID
  }
}

public struct SMBEndpoint: Codable, Equatable {
  public var host: String, port: UInt16, share: String, rootPath: String
  public var user: String, domain: String, identityProfile: String
  public init(host: String, port: UInt16, share: String, rootPath: String,
              user: String, domain: String = "WORKGROUP",
              identityProfile: String = "modelshelf-isolated-v3") {
    self.host = host; self.port = port; self.share = share; self.rootPath = rootPath
    self.user = user; self.domain = domain; self.identityProfile = identityProfile
  }
  public var displayPath: String { "smb://\(host):\(port)/\(share)/\(rootPath)" }
  public var id: String { digestID("\(host.lowercased())|\(port)|\(share)|\(rootPath)|\(identityProfile)") }
  public func validate() throws {
    guard host == "127.0.0.1", port >= 1024, !share.isEmpty,
      relativeSafe(share), !share.contains("/"),
      rootPath.isEmpty || relativeSafe(rootPath),
      identityProfile == "modelshelf-isolated-v3", !user.isEmpty,
      !host.contains("@"), !share.contains("@")
    else { throw ShelfError.message("当前直接 SMB 后端仅允许已验证的隔离回环身份配置；未连接其他服务器") }
  }
}

public enum SMBNodeKind: String, Codable { case file, directory, unsafe }
public struct SMBEntry: Codable, Equatable {
  public var name: String, kind: SMBNodeKind, size: UInt64, modificationTime: UInt64
  public var links: UInt64
  public var identity: SMBIdentity
  public init(name: String, kind: SMBNodeKind, size: UInt64, modificationTime: UInt64,
              identity: SMBIdentity, links: UInt64 = 1) {
    self.name = name; self.kind = kind; self.size = size
    self.modificationTime = modificationTime; self.identity = identity
    self.links = links
  }
  public func sameObjectAndContentMetadata(_ other: SMBEntry) -> Bool {
    kind == other.kind && size == other.size && modificationTime == other.modificationTime
      && identity == other.identity && links == other.links
  }
}

public struct SMBErrorRecord: Codable, Equatable {
  public var operation: String, phase: String, code: Int64, message: String, recorded: Date
  public init(operation: String, phase: String, code: Int64, message: String) {
    self.operation = operation; self.phase = phase; self.code = code
    self.message = message; self.recorded = Date()
  }
}
public enum SMBMutationState: String, Codable { case applied, rejected, unknown }
public struct SMBMutationResult {
  public var state: SMBMutationState, errors: [SMBErrorRecord]
  public init(_ state: SMBMutationState, errors: [SMBErrorRecord] = []) {
    self.state = state; self.errors = errors
  }
}
public struct SMBDeleteProof {
  public var entry: SMBEntry
  public var sha256: String
  public init(entry: SMBEntry, sha256: String) { self.entry = entry; self.sha256 = sha256 }
}

public enum SMBPublicationPhase: String, Codable {
  case notStarted, prepared, intentPersisted, unknown, rejected, verified, cleaning, completed
}

public struct SMBManifestNode: Codable, Equatable {
  public var source: String, relative: String, entry: SMBEntry
  public var sha256: String?
  public init(source: String, relative: String, entry: SMBEntry, sha256: String? = nil) {
    self.source = source; self.relative = relative; self.entry = entry; self.sha256 = sha256
  }
}

public struct SMBTransferBinding: Codable, Equatable {
  public var endpoint: SMBEndpoint, remoteSide: Int, namespace: SMBNamespaceIdentity
  public var phase: SMBPublicationPhase = .notStarted
  public var attemptedTargetName: String?
  public var payloadIdentity: SMBIdentity?
  public var incomingIdentity: SMBIdentity?
  public var ownerIdentity: SMBIdentity?
  public var cleanupUncertain: [String] = []
  public var remoteTemporaryCleaned: [String] = []
  public var sourceManifest: [SMBManifestNode] = []
  public var payloadManifest: [SMBManifestNode] = []
  public var remoteCleaned: [String] = []
  public var remoteCleanupUncertain: String?
  public var rawErrors: [SMBErrorRecord] = []
  public var publishAttempts: Int = 0
  public var localPayloadStamp: Stamp?
  public var localIncomingStamp: Stamp?
  public var localOwnerStamp: Stamp?
  public var localPayloadNodes: [String: Stamp] = [:]
  public init(endpoint: SMBEndpoint, remoteSide: Int = 1, namespace: SMBNamespaceIdentity) {
    self.endpoint = endpoint; self.remoteSide = remoteSide; self.namespace = namespace
  }
}
