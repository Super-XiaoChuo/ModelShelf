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

final class TaskRowView: FlippedView {
  let messageTone: TaskMessageTone
  let nameField: NSTextField, progressField: NSTextField, messageField: NSTextField
  let progress = NSProgressIndicator(), separator = NSBox()
  let infoButton: ActionButton, pauseButton: ActionButton,
    cancelButton: ActionButton, renameButton: ActionButton

  init(
    job: TransferJob, direction: String, active: Bool, finishing: Bool = false,
    details: @escaping () -> Void, pauseOrResume: @escaping () -> Void,
    cancel: @escaping () -> Void, rename: @escaping () -> Void
  ) {
    let publicationUncertain = Self.publicationUncertain(job)
    let publishing = active && job.state == .publishing
    let cleanupPending = job.published && !job.state.terminal
    let temporaryCleanup = job.state == .temporaryCleanupPending
    let stateLabel = job.displayStateLabel(active: active)
    nameField = label("\(job.package.name) · \(direction) · \(stateLabel)", bold: true)
    nameField.toolTip = nameField.stringValue
    let copied = "\(bytesText(Int64(job.completedBytes))) / \(bytesText(Int64(job.package.size)))"
    let speed: String
    if job.state == .copying && job.rate > 0 {
      let seconds = Int(
        ceil(Double(job.package.size - min(job.completedBytes, job.package.size)) / job.rate))
      speed = "\(bytesText(Int64(job.rate)))/s · 剩余约 \(seconds) 秒"
    } else if publicationUncertain {
      speed = publishing ? "正在发布完整目标" : active || finishing ? "正在核对发布结果" : "等待核对发布结果"
    } else if cleanupPending {
      speed = active ? "正在核对并清理源成员" : "目标已发布 · 源待核对"
    } else if temporaryCleanup {
      speed = "复制已停止 · 临时文件待清理"
    } else if job.state.terminal {
      speed = job.state.label
    } else {
      speed = "速度与剩余时间：等待传输"
    }
    progressField = label(
      "已复制 \(copied) · \(speed) · 已清理 \(job.cleaned.count)/\(job.package.members.count)",
      size: ShelfStyle.captionSize, color: .secondaryLabelColor)
    progressField.font = .monospacedDigitSystemFont(
      ofSize: ShelfStyle.captionSize, weight: .regular)
    progressField.toolTip = progressField.stringValue
    let message: String
    if publicationUncertain {
      message = "源与目标均保留。核对发布结果后，再决定是否清理源文件。"
    } else if cleanupPending {
      message = "已发布目标与剩余源均保留。继续时会先核对目标，校验通过后才清源。"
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
    messageField = label(message, size: ShelfStyle.captionSize, color: messageTone.color)
    messageField.lineBreakMode = job.error == nil ? .byTruncatingMiddle : .byTruncatingTail
    messageField.toolTip = [message, job.error].compactMap { $0 }.joined(separator: "\n")
    infoButton = ActionButton("详情", details)
    let primaryTitle: String
    if publicationUncertain { primaryTitle = publishing ? "正在发布…" : active || finishing ? "正在核对…" : "核对发布结果" }
    else if finishing { primaryTitle = "正在处理…" }
    else if cleanupPending { primaryTitle = active ? "暂停清理" : "继续清理源" }
    else if temporaryCleanup { primaryTitle = "清理临时文件" }
    else { primaryTitle = active ? "暂停" : "继续 / 重试" }
    pauseButton = ActionButton(primaryTitle, pauseOrResume)
    cancelButton = ActionButton(job.published ? "停止清理" : "取消 / 跳过", cancel)
    renameButton = ActionButton("改名", rename)
    super.init(frame: .zero)
    for view in [
      nameField, progressField, messageField, progress,
      infoButton, pauseButton, cancelButton, renameButton, separator,
    ] { addSubview(view) }
    pauseButton.isHidden = job.state.terminal
    pauseButton.isEnabled = !finishing && !(publicationUncertain && active)
    pauseButton.toolTip = publicationUncertain
      ? "只核对已提交的发布结果；保留原目标名称，不再次发布或删除临时包。"
      : cleanupPending ? "先核对完整目标，再清理剩余源成员。" : primaryTitle
    pauseButton.setAccessibilityLabel(primaryTitle)
    cancelButton.isHidden = job.state.terminal || publicationUncertain || cleanupPending || temporaryCleanup
    cancelButton.isEnabled = !finishing
    renameButton.isHidden =
      job.state.terminal || publicationUncertain || cleanupPending || active || finishing || temporaryCleanup
    progress.isIndeterminate = false
    progress.minValue = 0
    progress.maxValue = Double(max(1, job.package.size))
    progress.doubleValue = Double(job.completedBytes)
    progress.style = .bar
    separator.boxType = .separator
    setAccessibilityElement(true)
    setAccessibilityRole(.group)
    setAccessibilityLabel("传输任务 \(job.package.name)，\(direction)，\(stateLabel)")
  }
  required init?(coder: NSCoder) { fatalError() }
  static func publicationUncertain(_ job: TransferJob) -> Bool {
    !job.published && (job.state == .publicationUnknown || job.claimStamp != nil
      || (job.smb != nil && (job.publishIntent
        || job.smb?.phase == .intentPersisted || job.smb?.phase == .unknown)))
  }
  override func layout() {
    super.layout()
    let w = bounds.width
    nameField.frame = NSRect(x: 4, y: 12, width: w - 396, height: 22)
    progressField.frame = NSRect(x: 4, y: 48, width: w - 8, height: 18)
    progress.frame = NSRect(x: 4, y: 74, width: w - 8, height: 6)
    messageField.frame = NSRect(x: 4, y: 92, width: w - 8, height: 18)
    // Fixed action slots keep equivalent controls aligned in every task state.
    infoButton.frame = NSRect(x: w - 68, y: 8, width: 64, height: ShelfStyle.buttonHeight)
    pauseButton.frame = NSRect(x: w - 308, y: 8, width: 112, height: ShelfStyle.buttonHeight)
    cancelButton.frame = NSRect(x: w - 188, y: 8, width: 112, height: ShelfStyle.buttonHeight)
    renameButton.frame = NSRect(x: w - 380, y: 8, width: 64, height: ShelfStyle.buttonHeight)
    separator.frame = NSRect(x: 4, y: bounds.height - 1, width: w - 8, height: 1)
  }
}
