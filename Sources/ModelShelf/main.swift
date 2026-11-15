import AppKit
import Darwin
import ModelShelfCore
import ModelShelfDesktop

final class AppDelegate: NSObject, NSApplicationDelegate {
  var inputEvidence: UIInputEvidence?
  var main: MainWindow?, coordinator: Coordinator?, lockFD: Int32 = -1
  func applicationDidFinishLaunching(_ notification: Notification) {
    do {
      let args = CommandLine.arguments
      func option(_ name: String) -> String? {
        guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
        return args[i + 1]
      }
      let uiEvidence = option("--ui-evidence")
      if args.contains("--ui-input-evidence") {
        guard let statePath = option("--state"), option("--smb-fixture") == nil else {
          throw ShelfError.message("鼠标验收必须显式指定隔离配置和两侧目录")
        }
        let root = URL(fileURLWithPath: statePath).standardizedFileURL.deletingLastPathComponent()
        guard root.path.hasPrefix(FileManager.default.currentDirectoryPath + "/.test-data/ui-mouse-v017/run-"),
          root.resolvingSymlinksInPath() == root,
          ["--state", "--local", "--remote"].allSatisfy({ flag in
            guard let path = option(flag) else { return false }
            let url = URL(fileURLWithPath: path).standardizedFileURL
            return url.path.hasPrefix(root.path + "/") && url.resolvingSymlinksInPath() == url
          }) else {
          throw ShelfError.message("鼠标验收只允许项目隔离合成目录，不读取默认配置")
        }
        let fixture = try SafeRoot(path: root.path)
        guard try fixture.volume().type == "apfs",
          try fixture.read("SYNTHETIC_UI_MOUSE_EVIDENCE", limit: 128)
            == Data("ModelShelf synthetic mouse interaction evidence v017\n".utf8) else {
          throw ShelfError.message("缺少本地合成鼠标验收标记")
        }
        for flag in ["--state", "--local", "--remote"] {
          guard try SafeRoot(path: option(flag)!).volume().type == "apfs" else {
            throw ShelfError.message("鼠标验收拒绝非本地卷")
          }
        }
      }
      if let uiEvidence {
        let root = URL(fileURLWithPath: uiEvidence).standardizedFileURL
        guard root.path.hasPrefix(FileManager.default.currentDirectoryPath + "/.test-data/ui-v017/run-"),
          root.resolvingSymlinksInPath() == root,
          ["--state", "--local", "--remote"].allSatisfy({ flag in
            guard let path = option(flag) else { return false }
            let url = URL(fileURLWithPath: path).standardizedFileURL
            return url.path.hasPrefix(root.path + "/") && url.resolvingSymlinksInPath() == url
          }), option("--smb-fixture") == nil else {
          throw ShelfError.message("UI 渲染验收必须显式指定项目隔离合成目录和配置；不会读取默认配置")
        }
      }
      let synthetic = try option("--smb-fixture").map { try SMBSyntheticSession.load($0) }
      let state = synthetic.map { join($0.fixtureRoot, "state") } ??
        option("--state")
        ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
          "Library/Application Support/ModelShelf"
        ).path
      let store = try JournalStore(path: state)
      if args.contains("--ui-input-evidence") {
        let roots = [option("--local")!, option("--remote")!]
        for job in try store.jobs() {
          guard job.smb == nil, roots.contains(job.source.path),
            roots.contains(job.destination.path), job.source.path != job.destination.path else {
            throw ShelfError.message("鼠标验收拒绝夹具以外的任务记录")
          }
        }
      }
      lockFD = open(join(state, "instance.lock"), O_CREAT | O_RDWR, 0o600)
      guard lockFD >= 0, flock(lockFD, LOCK_EX | LOCK_NB) == 0 else {
        throw ShelfError.message("该配置目录已有 ModelShelf 实例运行。")
      }
      if let local = option("--local"), let remote = option("--remote") {
        var cfg = try store.loadConfig()
        cfg.local = try LibraryRoot.capture(local, id: cfg.local?.id ?? UUID().uuidString)
        cfg.remote = try LibraryRoot.capture(remote, id: cfg.remote?.id ?? UUID().uuidString)
        cfg.smbEndpoint = nil; cfg.smbNamespace = nil
        try LibraryRoot.validatePair(cfg.local!, cfg.remote!)
        try store.saveConfig(cfg)
      }
      let smbFactory: SMBTransportFactory
      if let synthetic {
        let cfg = try synthetic.configure(store)
        smbFactory = synthetic.factory(expected: cfg.smbNamespace)
      } else { smbFactory = { _ in throw ShelfError.message("本次运行没有提供 SMB 身份配置") } }
      let coordinator = try Coordinator(store: store, smbFactory: smbFactory)
      self.coordinator = coordinator
      let main = MainWindow(model: coordinator)
      self.main = main
      if args.contains("--ui-input-evidence") {
        inputEvidence = try UIInputEvidence(main: main)
      }
      main.showWindow(nil)
      NSApp.activate(ignoringOtherApps: true)
      if let uiEvidence {
        DispatchQueue.main.async {
          runUIEvidence(main: main, outputRoot: uiEvidence) { result in
            switch result {
            case .success(let report): print("APPKIT_VIEW_RENDER: \(report.path)")
            case .failure(let error): fputs("UI_EVIDENCE_FAILED: \(error.localizedDescription)\n", stderr)
            }
            NSApp.terminate(nil)
          }
        }
      } else { coordinator.refresh() }
      if synthetic != nil {
        main.notice.stringValue = "合成夹具 · 真实隔离 SMB 协议 · 尚未验证真实 NAS · 校验完整目标后清理源"
      }
      if option("--local") != nil {
        main.notice.stringValue = "合成夹具验证 · 本地目录不是 SMB 实测 · 目标完整校验并发布后清理源"
      }
      let menu = NSMenu()
      let appItem = NSMenuItem()
      let appMenu = NSMenu()
      appItem.submenu = appMenu
      menu.addItem(appItem)
      appMenu.addItem(
        ActionItem("关于 ModelShelf") { [weak main] in
          main?.alert(
            "ModelShelf 0.2.0 · Apple Silicon · macOS 14+\n本地免费工具，无云账号。使用 SHA-256 验证登记成员，不验证模型推理。\n原文件权限/ACL/xattr 不保证保留；NAS 使用 macOS 已挂载的 SMB 共享。"
          )
        })
      appMenu.addItem(
        NSMenuItem(
          title: "退出 ModelShelf", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"
        ))
      NSApp.mainMenu = menu
      // Standard responder-chain actions keep auxiliary windows and editable
      // fields usable from the keyboard, including when macOS hides title buttons.
      let fileItem = NSMenuItem()
      let fileMenu = NSMenu(title: "文件")
      fileItem.submenu = fileMenu
      fileMenu.addItem(
        NSMenuItem(title: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
      menu.addItem(fileItem)
      let editItem = NSMenuItem()
      let editMenu = NSMenu(title: "编辑")
      editItem.submenu = editMenu
      for (title, action, key) in [
        ("剪切", "cut:", "x"), ("拷贝", "copy:", "c"),
        ("粘贴", "paste:", "v"), ("全选", "selectAll:", "a"),
      ] {
        editMenu.addItem(NSMenuItem(title: title, action: Selector(action), keyEquivalent: key))
      }
      menu.addItem(editItem)
      let windowItem = NSMenuItem()
      let windowMenu = NSMenu(title: "窗口")
      windowItem.submenu = windowMenu
      windowMenu.addItem(
        NSMenuItem(
          title: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m"))
      windowMenu.addItem(
        NSMenuItem(title: "缩放", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: ""))
      windowMenu.addItem(
        ActionItem("紧凑窗口") { [weak main] in
          guard let window = NSApp.keyWindow ?? main?.window, window.styleMask.contains(.resizable)
          else { return }
          var frame = window.frame
          frame.origin.y += frame.height - window.minSize.height
          frame.size = window.minSize
          window.setFrame(frame, display: true)
        })
      windowMenu.addItem(
        ActionItem("默认窗口大小") { [weak main] in
          guard let window = NSApp.keyWindow ?? main?.window, window.styleMask.contains(.resizable)
          else { return }
          window.setContentSize(
            window === main?.window
              ? NSSize(width: 1440, height: 960) : NSSize(width: 800, height: 680))
        })
      menu.addItem(windowItem)
      NSApp.windowsMenu = windowMenu
    } catch {
      let a = NSAlert()
      a.messageText = "无法启动 ModelShelf"
      a.informativeText = error.localizedDescription
      a.runModal()
      NSApp.terminate(nil)
    }
  }
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    guard let c = coordinator, c.activeID != nil else { return .terminateNow }
    let a = NSAlert()
    a.messageText = "安全暂停任务并退出？"
    a.informativeText = "任务和已完成文件会保留。再次打开后核对实际状态再恢复，当前未完成文件可能重传。"
    a.addButton(withTitle: "暂停并退出")
    a.addButton(withTitle: "继续运行")
    guard a.runModal() == .alertFirstButtonReturn else { return .terminateCancel }
    c.control?.pause()
    c.work.async { DispatchQueue.main.async { NSApp.reply(toApplicationShouldTerminate: true) } }
    return .terminateLater
  }
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
let app = NSApplication.shared
app.setActivationPolicy(.regular)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
