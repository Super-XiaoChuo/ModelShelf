import AppKit
import ModelShelfCore
import ModelShelfDesktop

/// Asks the user, one request at a time, whether an AI tool may move a model
/// to the NAS. The panel floats without taking the keyboard from the terminal
/// the user is typing in, has no default button (Return does nothing), and
/// its buttons work only after a short moment, so a stray key press or click
/// cannot answer it. No answer within two minutes counts as no.
final class ApprovalPanels: NSObject, NSWindowDelegate {
  static let lifetime = ControlService.approvalLifetime
  private struct Pending {
    var approval: MoveApproval
    var answer: (Bool?) -> Void
    var deadline: Date
  }
  private var queue = [Pending]()
  private var shown: Pending?
  private var panel: NSPanel?
  private var countdown: NSTextField?
  private var buttons = [NSButton]()
  private var timer: Timer?

  func present(_ approval: MoveApproval, _ answer: @escaping (Bool?) -> Void) {
    DispatchQueue.main.async {
      self.queue.append(Pending(approval: approval, answer: answer, deadline: Date().addingTimeInterval(Self.lifetime)))
      self.showNext()
    }
  }

  private func showNext() {
    guard shown == nil else { return }
    // Requests that ran out while waiting in line are answered "no answer".
    while let first = queue.first, first.deadline <= Date() {
      queue.removeFirst()
      first.answer(nil)
    }
    guard !queue.isEmpty else { return }
    let next = queue.removeFirst()
    shown = next
    show(next.approval)
    NSApp.requestUserAttention(.informationalRequest)
    // Common modes: the countdown goes on while another dialog of the app is open.
    let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
    RunLoop.main.add(timer, forMode: .common)
    self.timer = timer
    tick()
  }

  private func show(_ approval: MoveApproval) {
    let panel = NSPanel(
      contentRect: NSRect(x: 0, y: 0, width: 420, height: 200),
      styleMask: [.titled, .closable, .nonactivatingPanel, .utilityWindow], backing: .buffered, defer: false)
    panel.title = "ModelShelf"
    panel.level = .floating
    panel.isFloatingPanel = true
    panel.hidesOnDeactivate = false
    panel.becomesKeyOnlyIfNeeded = true
    panel.isReleasedWhenClosed = false
    // Answerable while another dialog of the app is open.
    panel.worksWhenModal = true
    panel.delegate = self
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

    let title = NSTextField(wrappingLabelWithString: L(
      "\(approval.client) 想把“\(approval.model)”搬到 NAS", "\(approval.client) wants to move “\(approval.model)” to the NAS"))
    title.font = .boldSystemFont(ofSize: 13)
    var text = L(
      approval.alreadyOnNAS
        ? "\(approval.location) 上已经有同一份（搬回时保留的），不会复制：核对 NAS 上那份完好后，只删除 Mac 上的 \(bytesText(Int64(approval.size)))。删掉后 Mac 上的程序就找不到它了，需要时可以再搬回来。"
        : "\(bytesText(Int64(approval.size)))，搬到 \(approval.location)。搬走后 Mac 上的程序就找不到它了，需要时可以再搬回来。",
      approval.alreadyOnNAS
        ? "\(approval.location) already has the same files (kept when it was brought back), so nothing is copied: once the NAS copy is checked, only the \(bytesText(Int64(approval.size))) on the Mac is deleted. Programs on this Mac will not find it then; it can be brought back when needed."
        : "\(bytesText(Int64(approval.size))), to \(approval.location). Programs on this Mac will not find it there; it can be brought back when needed.")
    if !approval.maybeLoadedBy.isEmpty {
      text += "\n" + L(
        "\(approval.maybeLoadedBy.joined(separator: "、")) 可能正在使用它。",
        "\(approval.maybeLoadedBy.joined(separator: ", ")) may be using it.")
    }
    let body = NSTextField(wrappingLabelWithString: tilde(text))
    body.font = .systemFont(ofSize: 12)
    let countdown = NSTextField(labelWithString: "")
    countdown.font = .systemFont(ofSize: 11)
    countdown.textColor = .secondaryLabelColor
    self.countdown = countdown

    let deny = NSButton(title: L("拒绝", "Don't Allow"), target: self, action: #selector(denyPressed))
    let allow = NSButton(title: L("允许", "Allow"), target: self, action: #selector(allowPressed))
    for button in [deny, allow] {
      button.bezelStyle = .rounded
      button.keyEquivalent = ""
      button.isEnabled = false
    }
    buttons = [deny, allow]
    let row = NSStackView(views: [countdown, NSView(), deny, allow])
    row.orientation = .horizontal
    row.spacing = 8
    let stack = NSStackView(views: [title, body, row])
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 10
    stack.edgeInsets = NSEdgeInsets(top: 16, left: 18, bottom: 14, right: 18)
    stack.translatesAutoresizingMaskIntoConstraints = false
    let content = NSView()
    content.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
      stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
      stack.topAnchor.constraint(equalTo: content.topAnchor),
      stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
      stack.widthAnchor.constraint(equalToConstant: 420),
      title.widthAnchor.constraint(equalToConstant: 384),
      body.widthAnchor.constraint(equalToConstant: 384),
      row.widthAnchor.constraint(equalToConstant: 384),
    ])
    panel.contentView = content
    panel.setContentSize(content.fittingSize)
    // Top right of the screen with the mouse, where notifications appear.
    let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
    if let area = screen?.visibleFrame {
      panel.setFrameTopLeftPoint(NSPoint(x: area.maxX - panel.frame.width - 16, y: area.maxY - 16))
    }
    panel.orderFrontRegardless()
    self.panel = panel
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self, weak panel] in
      guard let self, let panel, self.panel === panel else { return }
      self.buttons.forEach { $0.isEnabled = true }
    }
  }

  private func tick() {
    guard let shown else { return }
    let left = Int(shown.deadline.timeIntervalSinceNow.rounded(.up))
    if left <= 0 { return finish(nil) }
    countdown?.stringValue = L("\(left) 秒后自动拒绝", "Declined in \(left) s")
  }
  @objc private func denyPressed() { finish(false) }
  @objc private func allowPressed() { finish(true) }
  func windowWillClose(_ notification: Notification) {
    // Closing the panel is a no, unless an answer closed it.
    if shown != nil, (notification.object as? NSPanel) === panel { finish(false, closing: true) }
  }
  private func finish(_ allowed: Bool?, closing: Bool = false) {
    guard let current = shown else { return }
    shown = nil
    timer?.invalidate()
    timer = nil
    let old = panel
    panel = nil
    countdown = nil
    buttons = []
    if !closing { old?.close() }
    current.answer(allowed)
    showNext()
  }
}
