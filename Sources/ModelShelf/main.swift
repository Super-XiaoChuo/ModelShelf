import AppKit
import Darwin
import ModelShelfControl
import ModelShelfCore
import ModelShelfDesktop

final class AppDelegate: NSObject, NSApplicationDelegate {
  var main: MainWindow?, coordinator: Coordinator?, lockFD: Int32 = -1, menuBar: MenuBarItem?
  /// The local interface for the `modelshelf` command and AI tools.
  var control: ControlServer?, controlService: ControlService?, approvals: ApprovalPanels?
  /// Why the control interface is not available, for the settings window.
  var controlProblem: String?
  static var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev" }
  /// Reopens the app, for a change that is read once at launch (the language).
  func relaunch() {
    if coordinator?.activeID != nil {
      main?.alert(L("有任务在进行，下次打开应用时生效。", "A task is running; the change applies the next time the app opens."))
      return
    }
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    // The user is looking at the app now: the new copy opens its window.
    task.arguments = ["-n", Bundle.main.bundlePath, "--args"] + CommandLine.arguments.dropFirst().filter { $0 != "--background" }
    // The new copy takes over the control interface; stop answering first.
    control?.stop()
    control = nil
    // The single-instance lock must be free before the new copy starts.
    if lockFD >= 0 {
      flock(lockFD, LOCK_UN)
      close(lockFD)
      lockFD = -1
    }
    try? task.run()
    NSApp.terminate(nil)
  }
  func applicationDidFinishLaunching(_ notification: Notification) {
    Lang.english = Prefs.language == "en"
    ControlLanguage.english = Lang.english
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
        throw ShelfError.message(L("该配置目录已有 ModelShelf 实例运行。", "ModelShelf is already running with this configuration."))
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
      // Started by the command line or an AI tool: stay in the background
      // (menu bar and Dock) until the user opens the window, and do not
      // reach for the NAS sign-in on its own.
      let background = args.contains("--background")
      coordinator.quietStart = background
      if !background {
        main.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        main.playLaunch()
      }
      let approvals = ApprovalPanels()
      self.approvals = approvals
      let service = ControlService(model: coordinator, version: Self.version, state: state) { approval, answer in
        approvals.present(approval, answer)
      }
      service.appPath = Bundle.main.bundlePath
      if Bundle.main.bundlePath.hasSuffix(".app") {
        DownloadMark.clear([CommandLineTool.helper, CommandLineTool.pluginMarketplace])
      }
      service.cliPath = FileManager.default.isExecutableFile(atPath: CommandLineTool.helper) ? CommandLineTool.helper : nil
      coordinator.onLibraryChange = { [weak service] in service?.libraryChanged() }
      let server = ControlServer(state: state) { request, reply in service.handle(request, reply: reply) }
      do { try server.start() } catch { controlProblem = error.localizedDescription }
      controlService = service
      control = server
      let updates = UpdateService(model: coordinator, version: Self.version)
      service.updates = updates
      updates.onChange = { [weak main] in main?.updatesChanged() }
      main.updates = updates
      updates.start()
      service.writeIndex()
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
      menuBar.openUpdates = { [weak main] in
        main?.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        main?.showUpdates()
      }
      menuBar.updateCount = { [weak updates] in updates?.newsCount ?? 0 }
      self.menuBar = menuBar
      coordinator.refresh()
      let menu = NSMenu()
      let appItem = NSMenuItem()
      let appMenu = NSMenu()
      appItem.submenu = appMenu
      menu.addItem(appItem)
      appMenu.addItem(
        ActionItem(L("关于 ModelShelf", "About ModelShelf")) { [weak main] in
          main?.alert(
            L("ModelShelf \(Self.version) · Apple Silicon · macOS 14+\n在 Mac 和 NAS 之间搬运模型，逐文件 SHA-256 校验。\nNAS 使用 macOS 已挂载的 SMB 共享。", "ModelShelf \(Self.version) · Apple Silicon · macOS 14+\nMoves models between a Mac and a NAS, verifying every file with SHA-256.\nThe NAS is an SMB share mounted by macOS.")
          )
        })
      appMenu.addItem(
        NSMenuItem(
          title: L("退出 ModelShelf", "Quit ModelShelf"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"
        ))
      NSApp.mainMenu = menu
      // Standard responder-chain actions keep auxiliary windows and editable
      // fields usable from the keyboard, including when macOS hides title buttons.
      let fileItem = NSMenuItem()
      let fileMenu = NSMenu(title: L("文件", "File"))
      fileItem.submenu = fileMenu
      fileMenu.addItem(
        NSMenuItem(title: L("关闭窗口", "Close Window"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
      menu.addItem(fileItem)
      let editItem = NSMenuItem()
      let editMenu = NSMenu(title: L("编辑", "Edit"))
      editItem.submenu = editMenu
      for (title, action, key) in [
        (L("剪切", "Cut"), "cut:", "x"), (L("拷贝", "Copy"), "copy:", "c"),
        (L("粘贴", "Paste"), "paste:", "v"), (L("全选", "Select All"), "selectAll:", "a"),
      ] {
        editMenu.addItem(NSMenuItem(title: title, action: Selector(action), keyEquivalent: key))
      }
      menu.addItem(editItem)
      let windowItem = NSMenuItem()
      let windowMenu = NSMenu(title: L("窗口", "Window"))
      windowItem.submenu = windowMenu
      windowMenu.addItem(
        NSMenuItem(
          title: L("最小化", "Minimize"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m"))
      windowMenu.addItem(
        NSMenuItem(title: L("缩放", "Zoom"), action: #selector(NSWindow.performZoom(_:)), keyEquivalent: ""))
      windowMenu.addItem(
        ActionItem(L("紧凑窗口", "Compact Window")) { [weak main] in
          guard let window = NSApp.keyWindow ?? main?.window, window.styleMask.contains(.resizable)
          else { return }
          var frame = window.frame
          frame.origin.y += frame.height - window.minSize.height
          frame.size = window.minSize
          window.setFrame(frame, display: true)
        })
      windowMenu.addItem(
        ActionItem(L("默认窗口大小", "Default Window Size")) { [weak main] in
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
      a.messageText = L("无法启动 ModelShelf", "ModelShelf cannot start")
      a.informativeText = tilde(error.localizedDescription)
      a.runModal()
      NSApp.terminate(nil)
    }
  }
  func applicationWillTerminate(_ notification: Notification) {
    control?.stop()
    coordinator?.usageLog.save()
    // Nothing moves once the app is gone; the hook must not say otherwise.
    controlService?.writeIndex(stopping: true)
  }
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    guard let c = coordinator, c.activeID != nil else { return .terminateNow }
    let a = NSAlert()
    a.messageText = L("安全暂停任务并退出？", "Pause the task and quit?")
    a.informativeText = L("任务和已完成文件会保留。再次打开后核对实际状态再恢复，当前未完成文件可能重传。", "The task and finished files are kept. It resumes after a check the next time you open the app; the file in progress may be copied again.")
    a.addButton(withTitle: L("暂停并退出", "Pause and Quit"))
    a.addButton(withTitle: L("继续运行", "Keep Running"))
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
