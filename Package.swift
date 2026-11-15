// swift-tools-version: 5.9
import PackageDescription
import Foundation

// Explicit immediate C files only; alternate platform subdirectories are not
// compiled. The vendored content and license are locked in SOURCE_LOCK.json.
let smbSources = try FileManager.default.contentsOfDirectory(
  atPath: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appendingPathComponent("Vendor/libsmb2/lib").path
).filter { $0.hasSuffix(".c") }.sorted().map { "lib/" + $0 }

let package = Package(
  name: "ModelShelf", platforms: [.macOS(.v14)],
  products: [
    .library(name: "ModelShelfCore", targets: ["ModelShelfCore"]),
    .executable(name: "ModelShelf", targets: ["ModelShelf"]),
    .executable(name: "ModelShelfProbe", targets: ["ModelShelfProbe"]),
  ],
  targets: [
    .target(name: "CLibsmb2", path: "Vendor/libsmb2", sources: smbSources,
      publicHeadersPath: "include", cSettings: [
        .define("HAVE_CONFIG_H", to: "1"), .define("_U_", to: "__attribute__((unused))"),
        .headerSearchPath("include/apple"), .headerSearchPath("include/smb2"),
        .headerSearchPath("lib")]),
    .target(name: "CSMBTransport", dependencies: ["CLibsmb2"], publicHeadersPath: "include"),
    .target(name: "CSafeFS", publicHeadersPath: "include"),
    .target(name: "ModelShelfCore", dependencies: ["CSafeFS", "CSMBTransport"]),
    .target(name: "ModelShelfDesktop", dependencies: ["ModelShelfCore"]),
    .executableTarget(name: "ModelShelf", dependencies: ["ModelShelfCore", "ModelShelfDesktop"]),
    .executableTarget(name: "ModelShelfProbe", dependencies: ["ModelShelfCore", "ModelShelfDesktop", "CSMBTransport"]),
    .testTarget(
      name: "ModelShelfCoreTests", dependencies: ["ModelShelfCore", "CSafeFS", "ModelShelfDesktop"]),
  ])
