import AppKit
import ModelShelfCore

/// The details of one move, in a window of fixed size whose content scrolls:
/// it always fits on the screen and can always be closed. (The system alert
/// it replaces grew with the list of files past the bottom of the screen and
/// held up the whole app while it was open.) It follows the task while open.
final class TaskDetailsWindow: NSWindowController, NSWindowDelegate {
  /// A window that Esc closes.
  private final class Window: NSWindow {
    override func cancelOperation(_ sender: Any?) { close() }
  }
  static let size = NSSize(width: 600, height: 400)
  let jobID: String
  var onClose: (() -> Void)?
  private var job: TransferJob
  private let scroll = NSScrollView(), page = FlippedView()
  private let summary = NSTextField(wrappingLabelWithString: "")
  private var rows = [(name: NSTextField, value: NSTextField)]()
  private var listOpen = false
  private let listButton: ActionButton, revealButton: ActionButton, okButton: ActionButton
  private let list = NSTextField(wrappingLabelWithString: "")

  init(job: TransferJob) {
    jobID = job.id
    self.job = job
    listButton = ActionButton(L("显示清单", "Show List"), look: .bare, {})
    revealButton = ActionButton(L("在访达中显示", "Show in Finder"), {})
    okButton = ActionButton(L("好", "OK"), look: .accent, {})
    let window = Window(
      contentRect: NSRect(origin: .zero, size: Self.size), styleMask: [.titled, .closable],
      backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    super.init(window: window)
    window.delegate = self
    let content = FlippedView(frame: NSRect(origin: .zero, size: Self.size))
    window.contentView = content
    scroll.drawsBackground = false
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.documentView = page
    content.addSubview(scroll)
    summary.font = .systemFont(ofSize: 13, weight: .semibold)
    summary.isSelectable = true
    list.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
    list.textColor = .secondaryLabelColor
    list.isSelectable = true
    for view in [summary, list, listButton] as [NSView] { page.addSubview(view) }
    let line = NSBox()
    line.boxType = .separator
    line.frame = NSRect(x: 0, y: Self.size.height - 53, width: Self.size.width, height: 1)
    content.addSubview(line)
    for button in [revealButton, okButton] { content.addSubview(button) }
    okButton.keyEquivalent = "\r"
    okButton.actionBlock = { [weak window] in window?.close() }
    revealButton.actionBlock = { [weak self] in self?.reveal() }
    listButton.actionBlock = { [weak self] in
      guard let self else { return }
      listOpen.toggle()
      layout()
    }
    okButton.frame = NSRect(x: Self.size.width - 20 - max(72, okButton.fittingWidth), y: Self.size.height - 42, width: max(72, okButton.fittingWidth), height: 28)
    revealButton.frame = NSRect(x: okButton.frame.minX - 10 - revealButton.fittingWidth, y: okButton.frame.minY, width: revealButton.fittingWidth, height: 28)
    scroll.frame = NSRect(x: 0, y: 0, width: Self.size.width, height: Self.size.height - 53)
  }
  required init?(coder: NSCoder) { fatalError() }

  func windowWillClose(_ notification: Notification) { onClose?() }

  /// Shows the task as it is now, bringing the window up if it is not.
  func show(_ job: TransferJob, active: Bool, direction: String) {
    update(job, active: active, direction: direction)
    if window?.isVisible != true {
      window?.center()
      showWindow(nil)
    }
  }
  /// Fills in the task as it is now.
  func update(_ job: TransferJob, active: Bool, direction: String) {
    self.job = job
    window?.title = job.package.name
    let size = Int64(job.package.size)
    var state = job.displayStateLabel(active: active)
    if job.state == .verifying, let checked = job.verifiedBytes {
      state += L(" · 已校验 \(bytesText(Int64(checked))) / \(bytesText(size))", " · checked \(bytesText(Int64(checked))) / \(bytesText(size))")
      if job.rate > 0 {
        state += L(" · 剩余约 ", " · about ") + durationText(Double(job.package.size - min(checked, job.package.size)) / job.rate) + L("", " left")
      }
    } else if job.state == .copying {
      state += " · \(bytesText(Int64(job.completedBytes))) / \(bytesText(size))"
      if job.rate > 0 {
        state += L(" · 剩余约 ", " · about ") + durationText(Double(job.package.size - min(job.completedBytes, job.package.size)) / job.rate) + L("", " left")
      }
    }
    summary.stringValue = state

    var lines = [(String, String)]()
    lines.append((L("方向", "Direction"), direction))
    lines.append((L("大小", "Size"), L("\(bytesText(size)) · \(job.package.members.count) 个文件", "\(bytesText(size)) · \(job.package.members.count) files")))
    lines.append((L("目标", "Destination"), tilde(job.finalPath)))
    if !job.published && !job.state.terminal {
      lines.append((L("临时文件", "Temporary files"), tilde(join(job.destination.path, job.incoming))))
    }
    var times = L("复制 \(durationText(job.copySeconds)) · 校验 \(durationText(job.verifySeconds))", "copy \(durationText(job.copySeconds)) · verify \(durationText(job.verifySeconds))")
    if job.readBack == false {
      times += L("（快速搬运：只核对了大小和修改时间，没有读回校验）", " (fast move: only sizes and modification times were checked, nothing was read back)")
    }
    lines.append((L("用时", "Time"), times))
    if let member = job.currentMember {
      let amount = job.currentMemberBytes.map { bytesText(Int64(clamping: $0)) } ?? L("未记录", "unknown")
      lines.append((L("当前文件", "Current file"), L("\(member) · 已复制 \(amount)", "\(member) · \(amount) copied")))
    }
    let left = remaining
    let originals: String
    if job.keepsSource || job.keptSource == true {
      originals = L("保留，不删除", "Kept, not deleted")
    } else if job.state == .completed {
      originals = L("已删除", "Deleted")
    } else if !job.published {
      originals = L("\(job.package.members.count) 个，入库后再删除", "\(job.package.members.count), deleted once the model is in place")
    } else {
      originals = L("还剩 \(left.count) 个待删除", "\(left.count) left to delete")
    }
    lines.append((L("原文件", "Originals"), originals + L("（在 \(tilde(job.source.path))）", " (in \(tilde(job.source.path)))")))
    if let error = job.error, !error.isEmpty { lines.append((L("提示", "Note"), tilde(error))) }

    while rows.count < lines.count {
      let name = label("", size: 12, color: .secondaryLabelColor)
      name.alignment = .right
      let value = NSTextField(wrappingLabelWithString: "")
      value.font = .systemFont(ofSize: 12)
      value.isSelectable = true
      page.addSubview(name)
      page.addSubview(value)
      rows.append((name, value))
    }
    for (i, row) in rows.enumerated() {
      row.name.isHidden = i >= lines.count
      row.value.isHidden = i >= lines.count
      guard i < lines.count else { continue }
      row.name.stringValue = lines[i].0
      row.value.stringValue = lines[i].1
      row.value.textColor = lines[i].0 == L("提示", "Note") ? .systemOrange : .labelColor
    }
    listButton.isHidden = left.isEmpty || job.state.terminal
    list.stringValue = left.joined(separator: "\n")
    layout()
  }

  /// Originals not deleted yet.
  private var remaining: [String] {
    job.package.members.filter { !job.cleaned.contains($0.relative) }.map(\.relative)
  }

  private func layout() {
    let width = Self.size.width - 48
    let nameWidth = min(130, max(56, rows.filter { !$0.name.isHidden }.map { ceil($0.name.intrinsicContentSize.width) + 6 }.max() ?? 56))
    var y: CGFloat = 18
    func place(_ field: NSTextField, x: CGFloat, width: CGFloat) -> CGFloat {
      field.preferredMaxLayoutWidth = width
      let height = ceil(field.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: 10_000)).height ?? 16)
      field.frame = NSRect(x: x, y: y, width: width, height: height)
      return height
    }
    y += place(summary, x: 24, width: width) + 14
    for row in rows where !row.value.isHidden {
      let height = place(row.value, x: 24 + nameWidth + 12, width: width - nameWidth - 12)
      row.name.frame = NSRect(x: 24, y: y, width: nameWidth, height: 16)
      y += max(16, height) + 8
    }
    if !listButton.isHidden {
      listButton.title = listOpen ? L("▾ 收起清单", "▾ Hide List") : L("▸ 显示清单（\(remaining.count) 个）", "▸ Show List (\(remaining.count))")
      listButton.frame = NSRect(x: 24 + nameWidth + 6, y: y, width: listButton.fittingWidth, height: 24)
      y += 30
    }
    list.isHidden = listButton.isHidden || !listOpen
    if !list.isHidden { y += place(list, x: 24 + nameWidth + 12, width: width - nameWidth - 12) + 8 }
    page.frame = NSRect(x: 0, y: 0, width: scroll.contentSize.width, height: max(scroll.contentSize.height, y + 12))
  }

  private func reveal() {
    let target = URL(fileURLWithPath: job.finalPath)
    if FileManager.default.fileExists(atPath: target.path) {
      NSWorkspace.shared.activateFileViewerSelecting([target])
    } else {
      NSWorkspace.shared.open(URL(fileURLWithPath: job.destination.path))
    }
  }
}
