import AppKit
import Darwin
import ModelShelfCore
import ModelShelfDesktop

final class AppDelegate: NSObject, NSApplicationDelegate {
  var main: MainWindow?, coordinator: Coordinator?, lockFD: Int32 = -1, menuBar: MenuBarItem?
  func applicationDidFinishLaunching(_ notification: Notification) {
    do {
      let args = CommandLine.arguments
      func option(_ name: String) -> String? {
        guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
        return args[i + 1]
      }
      // Testing aid: force light or dark regardless of the system setting.
      if let look = option("--appearance") {
        NSApp.appearance = NSAppearance(named: look == "dark" ? .darkAqua : .aqua)
      }
      let synthetic = try option("--smb-fixture").map { try SMBSyntheticSession.load($0) }
      let state = synthetic.map { join($0.fixtureRoot, "state") } ??
        option("--state")
        ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
          "Library/Application Support/ModelShelf"
        ).path
      let store = try JournalStore(path: state)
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
      main.showWindow(nil)
      NSApp.activate(ignoringOtherApps: true)
      main.playLaunch()
      StatsHub.shared.start()
      let menuBar = MenuBarItem(model: coordinator)
      menuBar.openShelves = { [weak main] in
        main?.hideDashboard()
        main?.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
      }
      menuBar.openDashboard = { [weak main] in
        main?.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        main?.showDashboard()
      }
      menuBar.openSettings = { [weak main] in
        NSApp.activate(ignoringOtherApps: true)
        main?.settings()
      }
      self.menuBar = menuBar
      coordinator.refresh()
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
            "ModelShelf 0.6.0 · Apple Silicon · macOS 14+\n本地免费工具，无云账号。使用 SHA-256 验证登记成员，不验证模型推理。\n原文件权限/ACL/xattr 不保证保留；NAS 使用 macOS 已挂载的 SMB 共享。"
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
  /// With the menu bar item kept, closing the window leaves the app running.
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    !(Prefs.menuBar && Prefs.keepRunning)
  }
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    if !flag { main?.showWindow(nil) }
    return true
  }
}
let app = NSApplication.shared
app.setActivationPolicy(.regular)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
