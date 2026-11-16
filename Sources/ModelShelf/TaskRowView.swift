import AppKit
import ModelShelfCore

enum TaskMessageTone: String {
  case information, attention, error
  var color: NSColor {
    switch self {
    case .information: return .secondaryLabelColor
    case .attention: return .systemOrange
    case .error: return .systemRed
    }
  }
}

/// The five stages of a move, so one progress number never hides whether the
/// task is copying, verifying or cleaning the source.
final class PhaseStrip: NSView {
  static let names = ["检查", "复制", "校验", "入库", "清理"]
  /// Index of the stage in progress; `names.count` when everything is done.
  var current = -1 { didSet { needsDisplay = true } }
  var color: NSColor = ShelfStyle.accent { didSet { needsDisplay = true } }
  override var isFlipped: Bool { true }
  override func draw(_ dirtyRect: NSRect) {
    var x: CGFloat = 0
    for (i, name) in Self.names.enumerated() {
      let done = i < current, active = i == current
      let text = (done ? "✓ " : "") + name
      let foreground: NSColor = active ? .white : (done ? color : .tertiaryLabelColor)
      let attributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 10.5, weight: active ? .semibold : .medium),
        .foregroundColor: foreground,
      ]
      let size = (text as NSString).size(withAttributes: attributes)
      let box = NSRect(x: x, y: 0, width: ceil(size.width) + 16, height: bounds.height)
      (active ? color : (done ? color.withAlphaComponent(0.14) : ShelfStyle.control)).setFill()
      NSBezierPath(roundedRect: box, xRadius: box.height / 2, yRadius: box.height / 2).fill()
      (text as NSString).draw(
        at: NSPoint(x: x + 8, y: (bounds.height - size.height) / 2 - 0.5), withAttributes: attributes)
      x = box.maxX + 4
      if i < Self.names.count - 1 {
        NSColor.quaternaryLabelColor.setFill()
        NSRect(x: x, y: bounds.midY - 0.5, width: 8, height: 1).fill()
        x += 12
      }
    }
  }
}

final class TaskRowView: SurfaceView {
  private(set) var messageTone = TaskMessageTone.information
  private(set) var jobID = ""
  /// Finished tasks use one summary line instead of the full progress layout.
  private var compact = false
  static func height(_ job: TransferJob) -> CGFloat { job.state.terminal ? 54 : ShelfStyle.taskRowHeight }
  let icon = IconTile(), statePill = Pill(), phases = PhaseStrip()
  let nameField = label("", size: 13.5, bold: true),
    progressField = label("", size: ShelfStyle.captionSize, color: .secondaryLabelColor),
    messageField = label("", size: ShelfStyle.captionSize, color: .secondaryLabelColor)
  let progress = BarView()
  let infoButton: ActionButton, pauseButton: ActionButton,
    cancelButton: ActionButton, renameButton: ActionButton
  private var details: () -> Void = {}, pauseOrResume: () -> Void = {}, cancel: () -> Void = {},
    rename: () -> Void = {}

  init() {
    infoButton = ActionButton("", symbol: "info.circle", look: .bare, {})
    pauseButton = ActionButton("", look: .accent, {})
    cancelButton = ActionButton("", {})
    renameButton = ActionButton("改名", symbol: "pencil", {})
    super.init(frame: .zero)
    radius = 14
    fill = ShelfStyle.surface
    stroke = ShelfStyle.hairline
    infoButton.toolTip = "任务详情"
    infoButton.setAccessibilityLabel("详情")
    infoButton.actionBlock = { [weak self] in self?.details() }
    pauseButton.actionBlock = { [weak self] in self?.pauseOrResume() }
    cancelButton.actionBlock = { [weak self] in self?.cancel() }
    renameButton.actionBlock = { [weak self] in self?.rename() }
    progressField.font = .monospacedDigitSystemFont(ofSize: ShelfStyle.captionSize, weight: .regular)
    for view in [
      icon, nameField, statePill, phases, progressField, messageField, progress,
      infoButton, pauseButton, cancelButton, renameButton,
    ] { addSubview(view) }
    setAccessibilityElement(true)
    setAccessibilityRole(.group)
  }
  required init?(coder: NSCoder) { fatalError() }

  func configure(
    job: TransferJob, direction: String, active: Bool, finishing: Bool = false,
    details: @escaping () -> Void, pauseOrResume: @escaping () -> Void,
    cancel: @escaping () -> Void, rename: @escaping () -> Void
  ) {
    jobID = job.id
    compact = job.state.terminal
    self.details = details
    self.pauseOrResume = pauseOrResume
    self.cancel = cancel
    self.rename = rename
    let publicationUncertain = Self.publicationUncertain(job)
    let publishing = active && job.state == .publishing
    let cleanupPending = job.published && !job.state.terminal
    let temporaryCleanup = job.state == .temporaryCleanupPending
    let stateLabel = job.displayStateLabel(active: active)
    nameField.stringValue = job.package.name
    nameField.toolTip = "\(job.package.name) · \(direction) · \(stateLabel)"
    let copied =
      job.state == .completed
      ? bytesText(Int64(job.package.size))
      : "\(bytesText(Int64(job.completedBytes))) / \(bytesText(Int64(job.package.size)))"
    let speed: String
    if job.state == .copying && job.rate > 0 {
      let seconds =
        Double(job.package.size - min(job.completedBytes, job.package.size)) / job.rate
      speed = "\(bytesText(Int64(job.rate)))/s · 剩余 \(durationText(seconds))"
    } else if publicationUncertain {
      speed = publishing ? "入库中" : active || finishing ? "核对中" : "结果待核对"
    } else if cleanupPending {
      speed = active ? "正在删除原文件" : "已入库 · 原文件待删除"
    } else if temporaryCleanup {
      speed = "临时文件待清理"
    } else if job.state == .completed {
      let total = job.copySeconds + job.verifySeconds
      speed =
        total > 0
        ? "复制 \(String(format: "%.1f", job.copySeconds)) 秒 · 校验 \(String(format: "%.1f", job.verifySeconds)) 秒"
 + (job.copySeconds > 0.05 && job.package.size >= 1 << 20
            ? " · 平均 \(bytesText(Int64(Double(job.package.size) / job.copySeconds)))/s" : "")
        : job.state.label
    } else if job.state.terminal {
      speed = job.state.label
    } else if job.state == .verifying {
      speed = "校验中"
    } else {
      speed = "等待"
    }
    progressField.stringValue =
      "\(direction) · \(copied) · \(speed)"
      + (cleanupPending ? " · 已删除 \(job.cleaned.count)/\(job.package.members.count)" : "")
    progressField.toolTip = progressField.stringValue
    let message: String
    if publicationUncertain {
      message = "两边的文件都还在，请先核对结果。"
    } else if cleanupPending {
      message = "模型已入库，原文件还没删完。继续后会先核对再删除。"
    } else {
      message = job.error ?? job.memberProgressDescription ?? "目标：\(job.finalPath)"
    }
    // A persisted message can be an ordinary pause/restart notice. Its presence
    // alone does not mean failure; retain the full reason in the text and tooltip.
    if publicationUncertain || cleanupPending || temporaryCleanup {
      messageTone = .attention
    } else if job.state == .failed || job.state == .sourceChanged {
      messageTone = .error
    } else {
      messageTone = .information
    }
    messageField.stringValue = message
    messageField.textColor = messageTone.color
    messageField.lineBreakMode = job.error == nil ? .byTruncatingMiddle : .byTruncatingTail
    messageField.toolTip = [message, job.error].compactMap { $0 }.joined(separator: "\n")

    // Stage, colors and icon.
    let accent: NSColor
    let symbol: String
    if job.state == .completed {
      accent = .systemGreen
      symbol = "checkmark"
    } else if job.state == .cancelled {
      accent = .systemGray
      symbol = "xmark"
    } else if messageTone == .error {
      accent = .systemRed
      symbol = "exclamationmark"
    } else if messageTone == .attention || job.state == .paused {
      accent = .systemOrange
      symbol = job.state == .paused ? "pause.fill" : "exclamationmark"
    } else {
      accent = ShelfStyle.accent
      symbol = direction.hasPrefix("NAS") ? "arrow.left" : "arrow.right"
    }
    icon.set(accent, accent.blended(withFraction: 0.35, of: .systemIndigo) ?? accent, symbol)
    statePill.set(stateLabel, accent)
    phases.color = accent
    phases.current = Self.stage(job)
    progress.color = accent
    progress.fraction =
      job.state == .completed
      ? 1 : Double(job.completedBytes) / Double(max(1, job.package.size))

    let primaryTitle: String
    if publicationUncertain {
      primaryTitle = publishing ? "入库中…" : active || finishing ? "核对中…" : "核对结果"
    } else if finishing {
      primaryTitle = "处理中…"
    } else if cleanupPending {
      primaryTitle = active ? "暂停" : "继续清理"
    } else if temporaryCleanup {
      primaryTitle = "清理临时文件"
    } else {
      primaryTitle = active ? "暂停" : job.state == .failed ? "重试" : "继续"
    }
    pauseButton.title = primaryTitle
    cancelButton.title = job.published ? "停止清理" : "取消"
    pauseButton.isHidden = job.state.terminal
    pauseButton.isEnabled = !finishing && !(publicationUncertain && active)
    pauseButton.toolTip =
      publicationUncertain
      ? "只核对，不会重复写入或删除"
      : cleanupPending ? "先核对目标，再删除原文件" : primaryTitle
    pauseButton.setAccessibilityLabel(primaryTitle)
    cancelButton.isHidden =
      job.state.terminal || publicationUncertain || cleanupPending || temporaryCleanup
    cancelButton.isEnabled = !finishing
    renameButton.isHidden =
      job.state.terminal || publicationUncertain || cleanupPending || active || finishing
      || temporaryCleanup
    for view in [phases, progress, messageField] as [NSView] { view.isHidden = compact }
    setAccessibilityLabel("任务 \(job.package.name)，\(direction)，\(stateLabel)")
    needsLayout = true
  }
  /// Which of the five stages a task is in (or stopped in).
  static func stage(_ job: TransferJob) -> Int {
    switch job.state {
    case .completed: return PhaseStrip.names.count
    case .preflight: return 0
    case .copying: return 1
    case .verifying: return 2
    case .publishing, .publicationUnknown: return 3
    case .cleaning, .cleanupPending: return 4
    case .queued, .paused, .failed, .sourceChanged, .cancelled, .temporaryCleanupPending:
      if job.published { return 4 }
      if job.publishIntent || job.claimStamp != nil { return 3 }
      if job.package.size > 0, job.completedBytes >= job.package.size { return 2 }
      if job.completedBytes > 0 { return 1 }
      return job.state == .queued ? -1 : 0
    }
  }
  static func publicationUncertain(_ job: TransferJob) -> Bool {
    !job.published
      && (job.state == .publicationUnknown || job.claimStamp != nil
        || (job.smb != nil
          && (job.publishIntent
            || job.smb?.phase == .intentPersisted || job.smb?.phase == .unknown)))
  }
  override func layout() {
    super.layout()
    let w = bounds.width
    icon.frame = compact
      ? NSRect(x: 14, y: 11, width: 32, height: 32) : NSRect(x: 14, y: 14, width: 34, height: 34)
    // Fixed order from the right keeps equivalent controls aligned in every row.
    var right = w - 12
    infoButton.frame = NSRect(
      x: right - 28, y: compact ? 13 : 12, width: 28, height: ShelfStyle.buttonHeight)
    right = infoButton.frame.minX - 6
    for button in [cancelButton, pauseButton, renameButton] where !button.isHidden {
      let width = max(64, button.fittingWidth)
      button.frame = NSRect(x: right - width, y: 12, width: width, height: ShelfStyle.buttonHeight)
      right -= width + 6
    }
    let textX: CGFloat = 60
    let pillWidth = statePill.fittingWidth
    let nameWidth = min(
      max(80, right - 12 - textX - pillWidth - 8),
      ceil(nameField.attributedStringValue.size().width) + 6)
    nameField.frame = NSRect(x: textX, y: compact ? 8 : 11, width: nameWidth, height: 20)
    statePill.frame = NSRect(
      x: nameField.frame.maxX + 8, y: compact ? 9 : 12, width: min(pillWidth, max(40, right - 12 - nameField.frame.maxX - 8)),
      height: 20)
    phases.frame = NSRect(x: textX, y: 37, width: w - textX - 16, height: 18)
    progress.frame = NSRect(x: textX, y: 63, width: w - textX - 16, height: 6)
    progressField.frame = NSRect(
      x: textX, y: compact ? 31 : 74, width: (compact ? right - 8 : w - 16) - textX, height: 15)
    messageField.frame = NSRect(x: textX, y: 91, width: w - textX - 16, height: 15)
  }
}
