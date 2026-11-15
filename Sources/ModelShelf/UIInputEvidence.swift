import AppKit
import Darwin
import ModelShelfCore

/// Opt-in, local-only observation of native input and live layout. It never
/// generates input, moves a window or invokes a transfer.
final class UIInputEvidence {
  static weak var active: UIInputEvidence?
  private weak var main: MainWindow?
  private var handle: FileHandle
  private var monitor: Any?
  private var observers = [NSObjectProtocol]()
  init(main: MainWindow) throws {
    let state = URL(fileURLWithPath: main.model.store.path).standardizedFileURL
    let root = state.deletingLastPathComponent()
    let prefix = FileManager.default.currentDirectoryPath + "/.test-data/ui-mouse-v017/run-"
    guard root.path.hasPrefix(prefix), root.resolvingSymlinksInPath() == root,
      FileManager.default.fileExists(atPath: root.appendingPathComponent("SYNTHETIC_UI_MOUSE_EVIDENCE").path),
      main.model.config.smbEndpoint == nil, main.model.config.smbNamespace == nil,
      let local = main.model.config.local, let remote = main.model.config.remote
    else { throw ShelfError.message("鼠标验收记录只允许项目隔离合成目录") }
    for path in [state.path, local.path, remote.path] {
      let url = URL(fileURLWithPath: path).standardizedFileURL
      guard path.hasPrefix(root.path + "/"), url.resolvingSymlinksInPath() == url,
        try SafeRoot(path: path).volume().type == "apfs"
      else { throw ShelfError.message("鼠标验收记录拒绝非本地合成目录") }
    }
    let file = state.appendingPathComponent("native-input-" + UUID().uuidString + ".jsonl")
    let fd = open(file.path, O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW, 0o600)
    guard fd >= 0 else { throw ShelfError.message("无法创建鼠标验收记录") }
    handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    self.main = main
    Self.active = self
    write("start", ["bundle": Bundle.main.bundleURL.path,
      "version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") ?? "unknown",
      "pid": ProcessInfo.processInfo.processIdentifier, "synthetic_root": root.path,
      "nas_tested": false, "input_synthesized_by_recorder": false])
    monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
      self?.write("native_mouse", ["type": event.type.rawValue,
        "window": event.windowNumber, "point": [event.locationInWindow.x, event.locationInWindow.y]])
      return event
    }
    for name in [NSWindow.didResizeNotification, NSWindow.didEndLiveResizeNotification,
      NSWindow.didBecomeKeyNotification] {
      observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
        guard let self, let main = self.main, let window = note.object as? NSWindow else { return }
        let result: [String: Any]
        if name == NSWindow.didResizeNotification {
          // Resizing stays a lightweight observation; the complete text,
          // spacing and edge audit runs after native live resizing ends.
          if window === main.window {
            let cards = main.panels.flatMap(\.cards)
            result = ["scope": "resize_sample", "card_count": cards.count,
              "card_sizes": Array(Set(cards.map { "\($0.bounds.width)x\($0.bounds.height)" })).sorted(),
              "content_size": [main.rootView.bounds.width, main.rootView.bounds.height]]
          } else if let details = window.contentView as? MemberDetailsView {
            result = ["scope": "resize_sample", "content_size": [details.bounds.width, details.bounds.height]]
          } else { return }
        } else { result = inspectLiveUILayout(main: main, window: window) }
        guard !result.isEmpty else { return }
        self.write("layout", ["notification": name.rawValue,
          "window": window.windowNumber, "title": window.title,
          "frame": [window.frame.width, window.frame.height], "live_resize": window.inLiveResize,
          "audit": result])
      })
    }
  }
  func write(_ kind: String, _ data: [String: Any]) {
    var row = data
    row["kind"] = kind
    row["timestamp"] = ISO8601DateFormatter().string(from: Date())
    row["uptime"] = ProcessInfo.processInfo.systemUptime
    if var encoded = try? JSONSerialization.data(withJSONObject: row, options: [.sortedKeys]) {
      encoded.append(10)
      try? handle.write(contentsOf: encoded)
    }
  }
  deinit {
    if let monitor { NSEvent.removeMonitor(monitor) }
    observers.forEach { NotificationCenter.default.removeObserver($0) }
    try? handle.close()
  }
}
