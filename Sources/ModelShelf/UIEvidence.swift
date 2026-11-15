import AppKit
import CryptoKit
import Darwin
import ModelShelfCore

/// Captures actual AppKit view rendering in the running .app. This is not a
/// desktop/screen screenshot, a mouse interaction test, or NAS acceptance.
/// The caller must select the isolated local fixture before invoking this.
func runUIEvidence(main: MainWindow, outputRoot: String,
                   completion: @escaping (Result<URL, Error>) -> Void) {
  DispatchQueue.main.async {
    UIEvidenceRecorder(main: main, outputRoot: outputRoot, completion: completion).start()
  }
}

// UIEVIDENCE_COMPOSITOR_BEGIN
// Kept AppKit-only so an isolated bitmap fixture can compile this exact helper
// and verify opacity, orientation, and retained source pixels without a window.
private func compositeUIEvidenceBitmap(_ bitmap: NSBitmapImageRep, background: NSColor) throws -> NSBitmapImageRep {
  guard bitmap.pixelsWide > 0, bitmap.pixelsHigh > 0,
    let source = bitmap.cgImage,
    let color = background.usingColorSpace(.deviceRGB)?.withAlphaComponent(1),
    let rendered = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: bitmap.pixelsWide,
      pixelsHigh: bitmap.pixelsHigh, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
      isPlanar: false, colorSpaceName: .deviceRGB, bitmapFormat: [], bytesPerRow: 0, bitsPerPixel: 32),
    let context = NSGraphicsContext(bitmapImageRep: rendered) else {
    throw NSError(domain: "ModelShelf.UIEvidence.Composite", code: 1,
      userInfo: [NSLocalizedDescriptionKey: "Unable to allocate the actual-view background composite"])
  }
  let graphics = context.cgContext
  let bounds = CGRect(x: 0, y: 0, width: bitmap.pixelsWide, height: bitmap.pixelsHigh)
  graphics.setFillColor(color.cgColor)
  graphics.fill(bounds)
  graphics.setBlendMode(.normal)
  graphics.interpolationQuality = .none
  // NSImageRep.draw(in:) may use copy compositing internally and replace the
  // already opaque background with transparent source pixels. Direct Quartz
  // drawing preserves the explicitly selected source-over blend operation.
  graphics.draw(source, in: bounds)
  graphics.flush()
  rendered.size = bitmap.size
  return rendered
}
// UIEVIDENCE_COMPOSITOR_END

private final class UIEvidenceRecorder {
  private let main: MainWindow
  private let outputRoot: String
  private let completion: (Result<URL, Error>) -> Void
  private var output: SafeRoot?
  private var report: [String: Any] = [:]
  private var snapshots = [[String: Any]]()
  private var allChecks = [[String: Any]]()
  private var deadline: TimeInterval = 0
  private var originalFrame: NSRect?
  private var details: NSWindowController?
  private var finished = false

  init(main: MainWindow, outputRoot: String,
       completion: @escaping (Result<URL, Error>) -> Void) {
    self.main = main; self.outputRoot = outputRoot; self.completion = completion
  }
  func start() {
    do {
      try validate()
      report = [
        "schema_version": "modelshelf.ui-appkit-render/v1",
        "evidence_kind": "ACTUAL_APPKIT_VIEW_RENDER",
        "capture_method": "Actual NSView.cacheDisplay composited over the window's appearance-resolved background in NSGraphicsContext",
        "screen_capture": false, "real_mouse_drag_verified": false,
        "real_transfer_verified": false, "nas_tested": false, "model_inference_tested": false,
        "synthetic_data_only": true, "changes_model_files": false,
        "generated_at": ISO8601DateFormatter().string(from: Date()),
        "bundle_path": Bundle.main.bundleURL.path,
        "bundle_version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown",
        "process_id": ProcessInfo.processInfo.processIdentifier,
        "os_version": ProcessInfo.processInfo.operatingSystemVersionString,
        "configuration_store": main.model.store.path,
        "local_root": main.model.config.local?.path ?? "",
        "remote_label_root": main.model.config.remote?.path ?? "",
        "scope": "Both columns read local synthetic APFS fixtures. NAS is a UI label in this run. Window content may extend beyond the physical screen. Actual AppKit cached view pixels are composited over the actual window's appearance-resolved background to reproduce transparent content correctly; this is not a display-compositor screen capture.",
      ]
      originalFrame = main.window?.frame
      deadline = ProcessInfo.processInfo.systemUptime + 30
      main.model.refresh()
      waitForScan()
    } catch { finish(error) }
  }
  private func validate() throws {
    guard Thread.isMainThread, Bundle.main.bundleURL.pathExtension == "app",
      let window = main.window, window.isVisible,
      main.model.config.smbEndpoint == nil, main.model.config.smbNamespace == nil,
      main.model.activeID == nil, !main.model.operationBusy,
      main.model.finishingJobs.isEmpty
    else { throw ShelfError.message("UI evidence needs the visible .app and an idle local synthetic configuration") }
    let prefix = "/Users/user/Projects/Model_Switch/.test-data/ui-v017/run-"
    let url = URL(fileURLWithPath: outputRoot).standardizedFileURL
    guard outputRoot.hasPrefix(prefix), url.path == outputRoot,
      url.resolvingSymlinksInPath() == url else {
      throw ShelfError.message("UI evidence output must be a canonical project ui-v017/run directory")
    }
    let suffix = String(outputRoot.dropFirst(prefix.count))
    guard !suffix.isEmpty, suffix.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }) else {
      throw ShelfError.message("UI evidence run identifier is invalid")
    }
    let root = try SafeRoot(path: outputRoot)
    let marker = try root.stamp("SYNTHETIC_UI_EVIDENCE")
    let owner = try FileManager.default.attributesOfItem(atPath: outputRoot)[.ownerAccountID] as? NSNumber
    guard owner?.uint32Value == getuid(), try root.volume().type == "apfs",
      marker.regular, marker.links == 1,
      try root.read("SYNTHETIC_UI_EVIDENCE", limit: 128)
        == Data("ModelShelf synthetic AppKit UI evidence v017\n".utf8),
      let local = main.model.config.local, let remote = main.model.config.remote
    else { throw ShelfError.message("Owned APFS synthetic UI marker or configured roots missing") }
    for path in [local.path, remote.path, main.model.store.path] {
      let child = URL(fileURLWithPath: path).standardizedFileURL
      guard path.hasPrefix(outputRoot + "/"), child.path == path,
        child.resolvingSymlinksInPath() == child, try SafeRoot(path: path).volume().type == "apfs"
      else { throw ShelfError.message("UI evidence refuses a nonlocal or out-of-fixture library/state path") }
    }
    _ = try local.openVerified(); _ = try remote.openVerified()
    try LibraryRoot.validatePair(local, remote)
    for job in main.model.jobs {
      guard job.smb == nil,
        [local.path, remote.path].contains(job.source.path),
        [local.path, remote.path].contains(job.destination.path),
        job.source.path != job.destination.path else {
        throw ShelfError.message("UI evidence journal contains an out-of-fixture task")
      }
    }
    output = root
  }
  private func waitForScan() {
    guard !finished else { return }
    if main.model.online == [true, true] {
      main.refreshUI()
      guard !main.panels.flatMap(\.cards).isEmpty else {
        finish(ShelfError.message("UI evidence needs real scanned synthetic cards; an empty view is insufficient")); return
      }
      mainSnapshot(0)
    } else if ProcessInfo.processInfo.systemUptime >= deadline {
      finish(ShelfError.message("Synthetic directory scan did not finish in 30 seconds: " + main.model.status.joined(separator: " | ")))
    } else {
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { self.waitForScan() }
    }
  }
  private func positionForCapture(_ window: NSWindow, requested: NSSize, isContentSize: Bool) {
    // Build the full frame explicitly instead of resizing content at a stale
    // off-screen origin. Anchor its title bar to the actual screen's visible
    // top edge; a large cached view may legitimately extend below that screen.
    var frame = isContentSize
      ? window.frameRect(forContentRect: NSRect(origin: .zero, size: requested))
      : NSRect(origin: .zero, size: requested)
    if let visible = (window.screen ?? NSScreen.main)?.visibleFrame {
      frame.origin.x = visible.minX
      frame.origin.y = visible.maxY - frame.height
    } else {
      frame.origin.x = window.frame.minX
      frame.origin.y = window.frame.maxY - frame.height
    }
    window.setFrame(frame, display: true, animate: false)
  }
  private func mainSnapshot(_ index: Int) {
    guard let window = main.window else { finish(ShelfError.message("Main window disappeared")); return }
    if index >= 3 { openDetails(); return }
    let names = ["main-minimum", "main-default", "main-wide"]
    let requested: NSSize
    if index == 0 {
      requested = window.minSize
      positionForCapture(window, requested: requested, isContentSize: false)
    } else {
      if index == 1 {
        requested = NSSize(width: 1440, height: 960)
      } else {
        // AppKit constrains a visible window to the current screen height.
        // Render the actual usable large window, not a fabricated 1800×1100
        // canvas or a silently accepted mismatch after the system resizes it.
        let available = (window.screen ?? NSScreen.main).map {
          window.contentRect(forFrameRect: $0.visibleFrame).size
        } ?? NSSize(width: 1800, height: 1100)
        requested = NSSize(width: min(1800, available.width), height: min(1100, available.height))
        report["main_wide_size_policy"] = [
          "preferred_content_width": 1800, "preferred_content_height": 1100,
          "available_content_width": Double(available.width),
          "available_content_height": Double(available.height),
          "policy": "Fit the actual screen visible frame before requesting the wide snapshot",
        ]
      }
      positionForCapture(window, requested: requested, isContentSize: true)
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
      do {
        self.main.layout(); self.main.rootView.layoutSubtreeIfNeeded(); window.displayIfNeeded()
        var checks = [[String: Any]]()
        let data = self.inspectMain(checks: &checks)
        try self.capture(name: names[index], window: window, view: self.main.rootView,
          requested: requested, requestedKind: index == 0 ? "window-frame" : "content", measurements: data, checks: checks)
        self.mainSnapshot(index + 1)
      } catch { self.finish(error) }
    }
  }
  private func openDetails() {
    let candidates = main.model.localPackages.map { (0, $0) } + main.model.remotePackages.map { (1, $0) }
    guard let chosen = candidates.max(by: { $0.1.members.count < $1.1.members.count }) else {
      finish(ShelfError.message("No scanned package available for actual member details")); return
    }
    main.details(chosen.1, side: chosen.0)
    guard let controller = main.detailsWindows.last,
      controller.window?.contentView is MemberDetailsView else {
      finish(ShelfError.message("Actual member details window failed to open")); return
    }
    details = controller
    detailSnapshot(0)
  }
  private func detailSnapshot(_ index: Int) {
    guard let window = details?.window, let view = window.contentView as? MemberDetailsView else {
      finish(ShelfError.message("Member details window disappeared")); return
    }
    if index >= 3 { finish(nil); return }
    let requested: NSSize
    if index == 0 {
      requested = window.minSize
      positionForCapture(window, requested: requested, isContentSize: false)
    } else {
      requested = index == 1 ? NSSize(width: 800, height: 680) : NSSize(width: 1100, height: 800)
      positionForCapture(window, requested: requested, isContentSize: true)
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
      do {
        view.needsLayout = true; view.layoutSubtreeIfNeeded(); window.displayIfNeeded()
        var checks = [[String: Any]]()
        let data = self.inspectDetails(view, checks: &checks)
        try self.capture(name: ["members-minimum", "members-default", "members-wide"][index],
          window: window, view: view, requested: requested,
          requestedKind: index == 0 ? "window-frame" : "content", measurements: data, checks: checks)
        self.detailSnapshot(index + 1)
      } catch { self.finish(error) }
    }
  }
  private func check(_ name: String, _ value: Bool, _ detail: String = "", into checks: inout [[String: Any]]) {
    checks.append(["name": name, "passed": value, "detail": detail])
  }
  private func rect(_ value: NSRect) -> [String: Double] {
    ["x": Double(value.minX), "y": Double(value.minY), "width": Double(value.width), "height": Double(value.height)]
  }
  private func equal(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) <= 0.5 }
  private func sameRect(_ a: NSRect, _ b: NSRect) -> Bool {
    equal(a.minX, b.minX) && equal(a.minY, b.minY) && equal(a.width, b.width) && equal(a.height, b.height)
  }
  private func contained(_ child: NSView, in parent: NSView) -> Bool {
    let r = parent.convert(child.bounds, from: child), b = parent.bounds.insetBy(dx: -0.5, dy: -0.5)
    return r.width.isFinite && r.height.isFinite && r.minX.isFinite && r.minY.isFinite &&
      r.width >= 0 && r.height >= 0 && r.minX >= b.minX && r.minY >= b.minY && r.maxX <= b.maxX && r.maxY <= b.maxY
  }
  private func font(_ value: NSFont?) -> [String: Any] {
    guard let value else { return ["missing": true] }
    let traits = value.fontDescriptor.object(forKey: .traits) as? [NSFontDescriptor.TraitKey: Any]
    return ["name": value.fontName, "point_size": Double(value.pointSize),
      "symbolic_traits": value.fontDescriptor.symbolicTraits.rawValue,
      "weight": (traits?[.weight] as? NSNumber)?.doubleValue ?? 0]
  }
  private func sameFont(_ a: NSFont?, _ b: NSFont?) -> Bool {
    guard let a, let b else { return false }
    return a.fontName == b.fontName && equal(a.pointSize, b.pointSize)
  }
  private func resolvedColor(_ value: NSColor?, appearance: NSAppearance) -> [String: Double] {
    var color: NSColor?
    appearance.performAsCurrentDrawingAppearance { color = value?.usingColorSpace(.deviceRGB) }
    guard let color else { return [:] }
    return ["red": Double(color.redComponent), "green": Double(color.greenComponent),
      "blue": Double(color.blueComponent), "alpha": Double(color.alphaComponent)]
  }
  private func field(_ role: String, _ value: NSTextField) -> [String: Any] {
    ["role": role, "text": value.stringValue, "frame": rect(value.frame), "font": font(value.font),
      "alignment": value.alignment.rawValue, "line_break_mode": value.lineBreakMode.rawValue,
      "maximum_lines": value.maximumNumberOfLines, "hidden": value.isHidden,
      "resolved_text_color_rgba": resolvedColor(value.textColor, appearance: value.effectiveAppearance)]
  }
  private func button(_ role: String, _ value: NSButton) -> [String: Any] {
    ["role": role, "title": value.title, "frame": rect(value.frame), "font": font(value.font),
      "hidden": value.isHidden, "enabled": value.isEnabled]
  }
  private func inspectMain(checks: inout [[String: Any]]) -> [String: Any] {
    let root = main.rootView
    let edgeViews: [(String, NSView)] = [
      ("heading", main.heading), ("search", main.search), ("refresh", main.refreshButton),
      ("settings", main.settingsButton), ("connect", main.connectButton),
      ("mac-panel", main.panels[0]), ("nas-panel", main.panels[1]),
      ("task-heading", main.taskHeading), ("task-hint", main.taskHint),
      ("task-divider", main.taskDivider), ("task-scroll", main.taskScroll), ("footer", main.notice),
    ]
    for (role, view) in edgeViews { check("root-contained-" + role, contained(view, in: root), into: &checks) }
    check("mac-left-nas-right", main.panels[0].frame.minX < main.panels[1].frame.minX, into: &checks)
    check("equal-panel-widths", equal(main.panels[0].bounds.width, main.panels[1].bounds.width), into: &checks)
    let leftFields = [main.panels[0].titleField, main.panels[0].statusField, main.panels[0].pathField,
      main.panels[0].capacityField, main.panels[0].dropField]
    let rightFields = [main.panels[1].titleField, main.panels[1].statusField, main.panels[1].pathField,
      main.panels[1].capacityField, main.panels[1].dropField]
    for index in leftFields.indices {
      check("panel-equivalent-field-\(index)", sameRect(leftFields[index].frame, rightFields[index].frame)
        && sameFont(leftFields[index].font, rightFields[index].font), into: &checks)
    }
    check("heading-search-separated", main.heading.frame.maxX + 12 <= main.search.frame.minX, into: &checks)
    check("top-controls-separated", main.search.frame.maxX + 12 <= main.connectButton.frame.minX
      && main.connectButton.frame.maxX + 12 <= main.refreshButton.frame.minX
      && main.refreshButton.frame.maxX + 12 <= main.settingsButton.frame.minX, into: &checks)
    check("panels-above-task-strip", main.panels.allSatisfy { $0.frame.maxY <= main.taskDivider.frame.minY }, into: &checks)
    check("task-strip-above-footer", main.taskScroll.frame.maxY + 4 <= main.notice.frame.minY, into: &checks)
    check("main-top-and-bottom-inset-20", equal(main.heading.frame.minY, 20)
      && equal(root.bounds.height - main.notice.frame.maxY, 20), into: &checks)
    check("main-left-and-right-inset-28", equal(main.heading.frame.minX, 28)
      && equal(root.bounds.width - main.settingsButton.frame.maxX, 28)
      && equal(main.notice.frame.minX, 28)
      && equal(root.bounds.width - main.notice.frame.maxX, 28), into: &checks)
    let cards = main.panels.flatMap(\.cards)
    var cardRecords = [[String: Any]](), panelRecords = [[String: Any]]()
    let baseline = cards.first
    for panel in main.panels {
      let panelParts: [(String, NSView)] = [("title", panel.titleField), ("status", panel.statusField),
        ("path", panel.pathField), ("capacity", panel.capacityField), ("drop", panel.dropField),
        ("scroll", panel.scroll), ("choose", panel.chooseButton), ("register", panel.registerButton)]
      for (role, view) in panelParts { check("panel-\(panel.side)-contained-\(role)", contained(view, in: panel), into: &checks) }
      check("panel-\(panel.side)-compact-header-108", equal(panel.scroll.frame.minY, 108), into: &checks)
      check("panel-\(panel.side)-drop-slot-stable", sameRect(panel.capacityField.frame, panel.dropField.frame)
        && panel.capacityField.isHidden != panel.dropField.isHidden, into: &checks)
      panelRecords.append(["side": panel.side, "frame": rect(panel.frame),
        "scroll_frame": rect(panel.scroll.frame), "scroll_content_size": rect(NSRect(origin: .zero, size: panel.scroll.contentSize)),
        "document_bounds": rect(panel.document.bounds), "card_count": panel.cards.count,
        "fields": [field("title", panel.titleField), field("status", panel.statusField),
          field("path", panel.pathField), field("capacity", panel.capacityField), field("drop", panel.dropField)],
        "buttons": [button("choose", panel.chooseButton), button("register", panel.registerButton)]])
      for (index, card) in panel.cards.enumerated() {
        let prefix = "card-\(panel.side)-\(index)-"
        let roles: [(String, NSTextField)] = [("title", card.titleField), ("metadata", card.metadata),
          ("date", card.dateField), ("state", card.stateField)]
        check(prefix + "height-160", equal(card.bounds.height, ShelfStyle.cardHeight), into: &checks)
        check(prefix + "within-document", contained(card, in: panel.document), into: &checks)
        if let baseline {
          check(prefix + "same-size-all-cards", equal(card.bounds.width, baseline.bounds.width) && equal(card.bounds.height, baseline.bounds.height), into: &checks)
          let reference = [baseline.titleField, baseline.metadata, baseline.dateField, baseline.stateField]
          for (offset, pair) in roles.enumerated() {
            check(prefix + pair.0 + "-alignment", sameRect(pair.1.frame, reference[offset].frame) && equal(pair.1.frame.minX, 88), into: &checks)
            check(prefix + pair.0 + "-font-consistent", sameFont(pair.1.font, reference[offset].font), into: &checks)
          }
        }
        for (role, value) in roles { check(prefix + "contained-" + role, contained(value, in: card), into: &checks) }
        for (role, value) in [("icon", card.icon as NSView), ("details", card.detailsButton), ("menu", card.menuButton)] {
          check(prefix + "contained-" + role, contained(value, in: card), into: &checks)
        }
        check(prefix + "fonts-18-13-12", equal(card.titleField.font?.pointSize ?? 0, ShelfStyle.cardTitleSize)
          && equal(card.metadata.font?.pointSize ?? 0, ShelfStyle.bodySize)
          && equal(card.dateField.font?.pointSize ?? 0, ShelfStyle.captionSize)
          && equal(card.stateField.font?.pointSize ?? 0, ShelfStyle.captionSize), into: &checks)
        check(prefix + "title-weight-consistent", sameFont(card.titleField.font,
          .systemFont(ofSize: ShelfStyle.cardTitleSize, weight: .semibold)), into: &checks)
        cardRecords.append(["side": panel.side, "index": index, "package_id": card.package.id,
          "frame": rect(card.frame), "visible_rect": rect(card.visibleRect),
          "fields": roles.map { field($0.0, $0.1) },
          "buttons": [button("details", card.detailsButton), button("menu", card.menuButton)]])
      }
    }
    let pending = main.model.jobs.filter { !$0.state.terminal }.sorted { $0.created < $1.created }
    let recent = main.model.jobs.filter { $0.state.terminal }.sorted { $0.updated > $1.updated }.prefix(3)
    let jobs = pending + recent
    let rows = main.taskDocument.subviews.compactMap { $0 as? TaskRowView }
    check("task-row-count-matches-journals", rows.count == jobs.count, into: &checks)
    if rows.count == 1 {
      check("single-task-no-unused-height", equal(main.taskScroll.bounds.height, ShelfStyle.taskRowHeight), into: &checks)
    } else if rows.isEmpty {
      check("empty-task-compact-height-48", equal(main.taskScroll.bounds.height, 48), into: &checks)
    }
    var taskRecords = [[String: Any]]()
    for (index, row) in rows.enumerated() {
      let prefix = "task-\(index)-"
      check(prefix + "height-124", equal(row.bounds.height, ShelfStyle.taskRowHeight), into: &checks)
      check(prefix + "within-document", contained(row, in: main.taskDocument), into: &checks)
      for child in row.subviews { check(prefix + "child-contained-\(String(describing: type(of: child)))", contained(child, in: row), into: &checks) }
      check(prefix + "name-before-button-slots", row.nameField.frame.maxX + 12 <= row.renameButton.frame.minX, into: &checks)
      check(prefix + "button-gaps-8", equal(row.pauseButton.frame.minX - row.renameButton.frame.maxX, 8)
        && equal(row.cancelButton.frame.minX - row.pauseButton.frame.maxX, 8)
        && equal(row.infoButton.frame.minX - row.cancelButton.frame.maxX, 8), into: &checks)
      check(prefix + "fonts-consistent", sameFont(row.nameField.font, .systemFont(ofSize: ShelfStyle.bodySize, weight: .semibold))
        && equal(row.progressField.font?.pointSize ?? 0, ShelfStyle.captionSize)
        && equal(row.messageField.font?.pointSize ?? 0, ShelfStyle.captionSize)
        && [row.infoButton, row.pauseButton, row.cancelButton, row.renameButton].allSatisfy { equal($0.font?.pointSize ?? 0, ShelfStyle.bodySize) }, into: &checks)
      if let first = rows.first {
        check(prefix + "fixed-action-slots", sameRect(row.pauseButton.frame, first.pauseButton.frame) && sameRect(row.infoButton.frame, first.infoButton.frame), into: &checks)
      }
      if index < jobs.count {
        let job = jobs[index], active = main.model.activeID == jobs[index].id, finishing = main.model.finishingJobs.contains(jobs[index].id)
        let actualColor = resolvedColor(row.messageField.textColor, appearance: row.effectiveAppearance)
        if job.state == .paused && !job.published && !TaskRowView.publicationUncertain(job) {
          check(prefix + "ordinary-pause-informational", row.messageTone == .information
            && actualColor == resolvedColor(.secondaryLabelColor, appearance: row.effectiveAppearance), into: &checks)
        }
        if (job.state == .failed || job.state == .sourceChanged) && !job.published
          && !TaskRowView.publicationUncertain(job) {
          check(prefix + "failure-message-red", row.messageTone == .error
            && actualColor == resolvedColor(.systemRed, appearance: row.effectiveAppearance), into: &checks)
        }
        if TaskRowView.publicationUncertain(job) {
          check(prefix + "unknown-safe-actions", row.cancelButton.isHidden && row.renameButton.isHidden
            && row.pauseButton.title == (active || finishing ? "正在核对…" : "核对发布结果")
            && (!(active || finishing) || !row.pauseButton.isEnabled), into: &checks)
        } else if job.published && !job.state.terminal {
          check(prefix + "cleanup-actions", row.cancelButton.isHidden && row.renameButton.isHidden
            && row.pauseButton.title == (finishing ? "正在处理…" : active ? "暂停清理" : "继续清理源"), into: &checks)
        }
      }
      taskRecords.append(["index": index, "frame": rect(row.frame), "message_tone": row.messageTone.rawValue,
        "fields": [field("name", row.nameField), field("progress", row.progressField), field("message", row.messageField)],
        "buttons": [button("details", row.infoButton), button("primary", row.pauseButton),
          button("cancel", row.cancelButton), button("rename", row.renameButton)]])
    }
    return ["root_bounds": rect(root.bounds), "edge_views": edgeViews.map { ["role": $0.0, "frame": rect($0.1.frame)] },
      "panels": panelRecords, "cards": cardRecords, "task_rows": taskRecords]
  }
  private func inspectDetails(_ view: MemberDetailsView, checks: inout [[String: Any]]) -> [String: Any] {
    for child in view.subviews { check("details-contained-\(String(describing: type(of: child)))", contained(child, in: view), into: &checks) }
    check("details-top-and-bottom-inset-20", equal(view.heading.frame.minY, 20)
      && equal(view.bounds.height - view.moveButton.frame.maxY, 20)
      && equal(view.bounds.height - view.deleteButton.frame.maxY, 20), into: &checks)
    check("details-left-and-right-inset-24", equal(view.heading.frame.minX, 24)
      && equal(view.scroll.frame.minX, 24) && equal(view.bounds.width - view.scroll.frame.maxX, 24)
      && equal(view.deleteButton.frame.minX, 24) && equal(view.bounds.width - view.moveButton.frame.maxX, 24), into: &checks)
    check("details-information-fields-separated", view.heading.frame.maxY + 8 <= view.summary.frame.minY
      && view.summary.frame.maxY + 8 <= view.location.frame.minY
      && view.location.frame.maxY + 8 <= view.integrity.frame.minY
      && view.integrity.frame.maxY + 12 <= view.scroll.frame.minY, into: &checks)
    check("details-table-has-six-row-space", view.scroll.contentSize.height >= view.table.rowHeight * 6, into: &checks)
    check("details-member-count", view.table.numberOfRows == view.package.members.count, into: &checks)
    check("details-table-columns-fit", view.table.tableColumns.reduce(0) { $0 + $1.width } <= view.scroll.contentSize.width + 0.5, into: &checks)
    check("details-actions-below-table", view.scroll.frame.maxY + 8 <= view.moveButton.frame.minY && view.scroll.frame.maxY + 8 <= view.deleteButton.frame.minY, into: &checks)
    for column in view.table.tableColumns {
      check("member-header-\(column.identifier.rawValue)-font-12-semibold",
        sameFont(column.headerCell.font,
          .systemFont(ofSize: ShelfStyle.captionSize, weight: .semibold)), into: &checks)
    }
    let columns: [[String: Any]] = view.table.tableColumns.map {
      ["identifier": $0.identifier.rawValue, "width": Double($0.width), "header_font": font($0.headerCell.font)]
    }
    var cells = [[String: Any]]()
    for row in 0..<view.table.numberOfRows {
      for column in 0..<view.table.tableColumns.count {
        if let cell = view.table.view(atColumn: column, row: row, makeIfNecessary: false) as? NSTableCellView,
          let text = cell.textField {
          check("member-cell-\(row)-\(column)-font", equal(text.font?.pointSize ?? 0, ShelfStyle.captionSize), into: &checks)
          check("member-cell-\(row)-\(column)-contained", contained(text, in: cell), into: &checks)
          cells.append(["row": row, "column": column, "field": field("member", text)])
        }
      }
    }
    return ["bounds": rect(view.bounds), "scroll_frame": rect(view.scroll.frame),
      "scroll_content_size": rect(NSRect(origin: .zero, size: view.scroll.contentSize)), "package_id": view.package.id, "member_count": view.package.members.count,
      "fields": [field("heading", view.heading), field("summary", view.summary), field("location", view.location), field("integrity", view.integrity)],
      "buttons": [button("move", view.moveButton), button("delete", view.deleteButton)], "table_columns": columns, "visible_cells": cells]
  }
  private func capture(name: String, window: NSWindow, view: NSView, requested: NSSize,
                       requestedKind: String, measurements: [String: Any], checks initial: [[String: Any]]) throws {
    guard let output, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
      throw ShelfError.message("AppKit could not allocate the actual view render")
    }
    view.cacheDisplay(in: view.bounds, to: bitmap)
    // cacheDisplay captures the content view alone. In particular, a member
    // details view intentionally relies on NSWindow to draw its background.
    // Preserve that product behavior: composite its real cached pixels over
    // the actual window background, rather than changing the product view or
    // pretending the transparent cache was a screen screenshot.
    var background: NSColor?
    window.effectiveAppearance.performAsCurrentDrawingAppearance {
      background = window.backgroundColor.usingColorSpace(.deviceRGB)?.withAlphaComponent(1)
    }
    guard let background else {
      throw ShelfError.message("Unable to composite the actual window background with its cached view")
    }
    let rendered = try compositeUIEvidenceBitmap(bitmap, background: background)
    guard let png = rendered.representation(using: .png, properties: [:]) else {
      throw ShelfError.message("AppKit view render PNG encoding failed")
    }
    var colors = Set<String>()
    var transparentSourceSamples = 0
    for y in stride(from: 0, to: bitmap.pixelsHigh, by: max(1, bitmap.pixelsHigh / 64)) {
      for x in stride(from: 0, to: bitmap.pixelsWide, by: max(1, bitmap.pixelsWide / 64)) {
        if let source = bitmap.colorAt(x: x, y: y), source.alphaComponent < 0.999 { transparentSourceSamples += 1 }
        if let color = rendered.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) {
          colors.insert("\(Int(color.redComponent * 255)),\(Int(color.greenComponent * 255)),\(Int(color.blueComponent * 255)),\(Int(color.alphaComponent * 255))")
        }
      }
    }
    // The newly allocated bitmap is explicitly 8-bit RGBA, alpha last. Inspect
    // every output pixel, not a sparse sample that could miss transparent text
    // surroundings or edges.
    guard let pixels = rendered.bitmapData, rendered.bitsPerPixel == 32,
      rendered.bitsPerSample == 8, rendered.samplesPerPixel == 4,
      !rendered.bitmapFormat.contains(.alphaFirst) else {
      throw ShelfError.message("Unexpected composite bitmap format for opacity verification")
    }
    var minimumAlpha = 255, nonOpaquePixels = 0
    for y in 0..<rendered.pixelsHigh {
      for x in 0..<rendered.pixelsWide {
        let alpha = Int(pixels[y * rendered.bytesPerRow + x * 4 + 3])
        minimumAlpha = min(minimumAlpha, alpha)
        if alpha != 255 { nonOpaquePixels += 1 }
      }
    }
    guard let sampledBackground = rendered.colorAt(x: min(2, rendered.pixelsWide - 1),
      y: min(2, rendered.pixelsHigh - 1))?.usingColorSpace(.deviceRGB) else {
      throw ShelfError.message("Unable to inspect the composited window background")
    }
    let titleColor = (view as? MemberDetailsView)?.heading.textColor ?? main.heading.textColor ?? .labelColor
    var resolvedTitle: NSColor?
    window.effectiveAppearance.performAsCurrentDrawingAppearance {
      resolvedTitle = titleColor.usingColorSpace(.deviceRGB)
    }
    guard let resolvedTitle else { throw ShelfError.message("Unable to resolve actual title text color") }
    func luminance(_ color: NSColor) -> Double {
      func channel(_ value: CGFloat) -> Double {
        let value = Double(value)
        return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
      }
      return channel(color.redComponent) * 0.2126 + channel(color.greenComponent) * 0.7152
        + channel(color.blueComponent) * 0.0722
    }
    let titleLuminance = luminance(resolvedTitle), backgroundLuminance = luminance(sampledBackground)
    let contrast = (max(titleLuminance, backgroundLuminance) + 0.05)
      / (min(titleLuminance, backgroundLuminance) + 0.05)
    var checks = initial
    var postRenderHeaderFonts = [[String: Any]]()
    if let details = view as? MemberDetailsView {
      // cacheDisplay performs another native header draw after inspectDetails.
      // Observe its stored fonts without repairing them in the evidence path.
      for column in details.table.tableColumns {
        check("member-header-\(column.identifier.rawValue)-post-render-font-12-semibold",
          sameFont(column.headerCell.font,
            .systemFont(ofSize: ShelfStyle.captionSize, weight: .semibold)), into: &checks)
        postRenderHeaderFonts.append([
          "identifier": column.identifier.rawValue, "header_font": font(column.headerCell.font),
        ])
      }
    }
    let actualSize = requestedKind == "window-frame" ? window.frame.size : view.bounds.size
    check("requested-window-size-observed", equal(actualSize.width, requested.width)
      && equal(actualSize.height, requested.height), "Requested dimensions must match actual AppKit dimensions", into: &checks)
    check("render-has-pixel-variation", colors.count > 8, "sampled distinct colors: \(colors.count)", into: &checks)
    check("render-every-pixel-opaque", nonOpaquePixels == 0 && minimumAlpha == 255,
      "nonopaque pixels: \(nonOpaquePixels); minimum alpha: \(minimumAlpha)", into: &checks)
    check("primary-title-readable-on-rendered-background", contrast >= 4.5,
      "Actual title color contrast against sampled empty background: \(contrast); visual review is still required", into: &checks)
    check("window-visible-flag", window.isVisible, "This flag does not establish screen-capture or mouse acceptance", into: &checks)
    let filename = name + "-appkit-view.png"
    try output.write(filename, data: png)
    let snapshot: [String: Any] = ["name": name, "png": join(outputRoot, filename),
      "png_sha256": SHA256.hash(data: png).map { String(format: "%02x", $0) }.joined(),
      "capture_method": "NSView.cacheDisplay + NSGraphicsContext actual window-background composite", "screen_capture": false,
      "source_cache_transparent_samples": transparentSourceSamples,
      "window_background_rgb": [Double(background.redComponent), Double(background.greenComponent), Double(background.blueComponent)],
      "sampled_render_background_rgb": [Double(sampledBackground.redComponent), Double(sampledBackground.greenComponent), Double(sampledBackground.blueComponent)],
      "output_nonopaque_pixels": nonOpaquePixels, "output_minimum_alpha": minimumAlpha,
      "primary_title_background_contrast": contrast,
      "resize_method": "Explicit frameRect(forContentRect:) positioned at actual visible screen top; requested dimensions remain mandatory",
      "screen_visible_frame_at_capture": window.screen.map { rect($0.visibleFrame) } ?? [:],
      "requested_size_kind": requestedKind, "requested_width": Double(requested.width), "requested_height": Double(requested.height),
      "actual_window_frame": rect(window.frame), "actual_view_bounds": rect(view.bounds),
      "window_visible": window.isVisible, "window_occlusion_visible": window.occlusionState.contains(.visible),
      "pixel_width": bitmap.pixelsWide, "pixel_height": bitmap.pixelsHigh,
      "measurements": measurements, "post_render_header_fonts": postRenderHeaderFonts, "checks": checks]
    try output.write(name + "-layout.json", data: JSONSerialization.data(withJSONObject: snapshot, options: [.prettyPrinted, .sortedKeys]))
    snapshots.append(snapshot)
    allChecks.append(contentsOf: checks.map { var c = $0; c["snapshot"] = name; return c })
  }
  private func finish(_ error: Error?) {
    guard !finished else { return }
    finished = true
    if let frame = originalFrame { main.window?.setFrame(frame, display: true); main.layout() }
    details?.close()
    do {
      if let error { report["error"] = error.localizedDescription }
      report["snapshots"] = snapshots
      report["checks"] = allChecks
      let failed = allChecks.filter { ($0["passed"] as? Bool) != true }
      report["status"] = error == nil && failed.isEmpty && snapshots.count == 6 ? "PASS_APPKIT_LAYOUT_ONLY" : "FAIL"
      report["failed_check_count"] = failed.count
      report["snapshot_count"] = snapshots.count
      guard let output else { completion(.failure(error ?? ShelfError.message("UI evidence output was not validated"))); return }
      try output.write("ui-evidence.json", data: JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]))
      if let error { completion(.failure(error)) }
      else { completion(.success(URL(fileURLWithPath: join(outputRoot, "ui-evidence.json")))) }
    } catch { completion(.failure(error)) }
  }
}

// Read-only measurements of a real visible window; no resizing or input synthesis.
func inspectLiveUILayout(main: MainWindow, window: NSWindow) -> [String: Any] {
  UIEvidenceRecorder(main: main, outputRoot: "", completion: { _ in }).inspectLive(window)
}
extension UIEvidenceRecorder {
  func inspectLive(_ window: NSWindow) -> [String: Any] {
    window.contentView?.layoutSubtreeIfNeeded()
    var checks = [[String: Any]]()
    let measurements: [String: Any]
    if window === main.window { measurements = inspectMain(checks: &checks) }
    else if let details = window.contentView as? MemberDetailsView {
      measurements = inspectDetails(details, checks: &checks)
    } else { return [:] }
    // Keep live-resize logging compact; record every failed invariant and the
    // total evaluated, without serializing thousands of repeated passing rows.
    var summary = measurements
    if window === main.window {
      let cards = main.panels.flatMap(\.cards)
      summary = ["bounds": rect(main.rootView.bounds), "card_count": cards.count,
        "card_sizes": Array(Set(cards.map { "\($0.bounds.width)x\($0.bounds.height)" })).sorted(),
        "panel_frames": main.panels.map { rect($0.frame) },
        "footer": rect(main.notice.frame), "task_scroll": rect(main.taskScroll.frame)]
    }
    return ["measurements": summary, "checks_count": checks.count,
      "failures": checks.filter { ($0["passed"] as? Bool) != true }]
  }
}
