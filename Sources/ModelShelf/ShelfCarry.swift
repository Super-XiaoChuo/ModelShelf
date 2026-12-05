import AppKit

/// Draws carried modules above everything else in the window.
final class CarryOverlay: FlippedView {
  override func hitTest(_ point: NSPoint) -> NSView? { nil }
  /// The window's overlay, created on first use and kept in front.
  static func on(_ window: NSWindow) -> CarryOverlay? {
    guard let content = window.contentView else { return nil }
    let overlay = content.subviews.lazy.compactMap { $0 as? CarryOverlay }.first ?? {
      let made = CarryOverlay()
      made.wantsLayer = true
      made.autoresizingMask = [.width, .height]
      return made
    }()
    overlay.frame = content.bounds
    if content.subviews.last !== overlay { content.addSubview(overlay, positioned: .above, relativeTo: nil) }
    return overlay
  }
}

/// A module taken off its shelf by hand. A picture of it is carried in an
/// overlay over the whole window; the module itself stays on the shelf,
/// hidden while the picture stands over its slot and drawn as an outline
/// while the picture is away.
///
/// A book tips forward, top towards you, as soon as it is pressed. Let go
/// over the other shelf, it flies to the place where it will lie open while
/// it is copied; let go anywhere else, it flies back and is pushed into its
/// slot.
final class ShelfCarry {
  enum State { case held, away }
  private(set) static var current: ShelfCarry?
  /// A book that has just been let go over a shelf. That shelf waits for it
  /// to land before it shows the book open.
  private(set) static var landing: (name: String, side: Int)?

  let side: Int, id: String, name: String, books: Bool
  private(set) var state = State.held
  private let proxy: BookProxy
  private let overlay: CarryOverlay
  private weak var window: NSWindow?
  /// From the bottom middle of the module to the pointer.
  private let grab: CGPoint
  private weak var hovered: LibraryPanel?
  private var accepted = false
  /// The open book this one is flying to; shown at once if the flight is cut short.
  private weak var awaiting: BookStage?
  private var token: String { "\(side)|\(id)" }
  private static let lift: CGFloat = 16

  /// How the module `card` looks while this carry lasts, or nil if it is another module.
  func state(of card: CardView) -> State? {
    card.side == side && card.package.id == id && !card.receiving ? state : nil
  }

  /// Takes a picture of `card` into the hand at the pointer position `point`
  /// (window coordinates). `tip` tips a book forward right away.
  static func begin(with card: CardView, at point: NSPoint, tip: Bool) -> ShelfCarry? {
    // One still settling from a moment ago gives way at once.
    current?.finish()
    guard let window = card.window, let overlay = CarryOverlay.on(window) else { return nil }
    let carry = ShelfCarry(card: card, overlay: overlay, window: window, point: point)
    current = carry
    carry.refresh()
    if tip { carry.proxy.move(to: carry.home(of: card), angle: -Book.tilt, duration: 0.2) }
    return carry
  }

  private init(card: CardView, overlay: CarryOverlay, window: NSWindow, point: NSPoint) {
    side = card.side
    id = card.package.id
    name = card.package.name
    books = card.skin == .books
    self.overlay = overlay
    self.window = window
    let picture = card.picture()
    let top = books ? BookArt.top(card.bookLook(spine: picture)) : nil
    proxy = BookProxy(
      picture: picture, top: top, size: card.bounds.size, outline: card.outlinePath,
      scale: window.backingScaleFactor)
    let home = overlay.convert(NSPoint(x: card.bounds.midX, y: card.bounds.maxY), from: card)
    // It starts where the module is drawn now, raised under the pointer or not.
    let shown = card.layer?.presentation()?.transform ?? card.layer?.transform ?? CATransform3DIdentity
    overlay.layer?.addSublayer(proxy.root)
    proxy.move(to: CGPoint(x: home.x, y: home.y + shown.m42))
    let pointer = overlay.convert(point, from: nil)
    grab = CGPoint(x: pointer.x - home.x, y: pointer.y - home.y)
  }

  private func home(of card: CardView) -> CGPoint {
    let point = overlay.convert(NSPoint(x: card.bounds.midX, y: card.bounds.maxY), from: card)
    return CGPoint(x: point.x, y: point.y)
  }
  private var card: CardView? { LibraryPanel.card(side: side, id: id, in: window) }
  private func refresh() {
    for panel in LibraryPanel.panels(in: window) where panel.side == side {
      for card in panel.cards where card.package.id == id { card.restyle() }
    }
  }
  private func later(_ delay: Double, _ step: @escaping () -> Void) {
    DispatchQueue.main.asyncAfter(deadline: .now() + (Book.motion ? delay : 0)) { [weak self] in
      guard let self, ShelfCarry.current === self else { return }
      step()
    }
  }

  /// The pointer has moved far enough: the module leaves its slot.
  func pickUp() {
    state = .away
    CardView.pulledID = id
    refresh()
    Clack.play(.eject)
    card?.sparks?(0, true)
    proxy.lifted(true)
    proxy.move(
      to: CGPoint(x: proxy.bottom.x, y: proxy.bottom.y - ShelfCarry.lift), angle: books && Book.motion ? -Book.tilt : nil,
      duration: 0.2)
  }
  /// Follows the pointer and tells the shelf under it.
  func follow(_ point: NSPoint) {
    let p = overlay.convert(point, from: nil)
    proxy.move(to: CGPoint(x: p.x - grab.x, y: p.y - grab.y - ShelfCarry.lift))
    let panel = LibraryPanel.panel(at: point, in: window, except: side)
    if panel !== hovered {
      hovered?.dragLeave()
      hovered = panel
    }
    accepted = panel?.dragHover(token) ?? false
  }
  /// Let go after a drag.
  func release(at point: NSPoint) {
    follow(point)
    let target = hovered
    hovered?.dragLeave()
    hovered = nil
    guard let target, accepted else { return goHome() }
    ShelfCarry.landing = (name, target.side)
    target.drop?(token, target.side)
    ShelfCarry.landing = nil
    guard ShelfCarry.current === self else { return }
    target.layoutSubtreeIfNeeded()
    if books, let stage = target.stages[name], !stage.shown {
      land(on: stage, in: target)
    } else if target.cards.contains(where: { $0.receiving && $0.package.name == name }) {
      vanish()
    } else {
      // Not moved after all (declined, or refused): back into its slot.
      goHome()
    }
  }
  /// Let go without having moved: a click. The book stands up again.
  func putBack() {
    guard let card, card.window != nil else { return finish() }
    let home = home(of: card)
    let rest = card.layer?.transform.m42 ?? 0
    proxy.move(to: CGPoint(x: home.x, y: home.y + rest), angle: 0, duration: 0.2, timing: CAMediaTimingFunction(name: .easeOut))
    later(0.2) { [self] in finish() }
  }
  /// Flies to the place where the book will lie open, and becomes it.
  private func land(on stage: BookStage, in panel: LibraryPanel) {
    awaiting = stage
    let rect = overlay.convert(stage.landing, from: panel.stageHost)
    proxy.lifted(false)
    proxy.move(to: CGPoint(x: rect.midX, y: rect.maxY), angle: 0, duration: 0.44, timing: Book.curve(0.25, 0.8, 0.25, 1))
    later(0.46) { [self] in finish() }
  }
  /// The move is on its way and the shelf shows it its own way.
  private func vanish() {
    Book.fade(proxy.root, to: 0, duration: Book.motion ? 0.15 : 0)
    later(0.16) { [self] in finish() }
  }
  /// Back over its slot, still tipped, and pushed in.
  private func goHome() {
    guard let card, card.window != nil else { return vanish() }
    card.superview?.layoutSubtreeIfNeeded()
    let home = home(of: card)
    let raise: CGFloat = 14
    proxy.lifted(false)
    proxy.move(to: CGPoint(x: home.x, y: home.y - raise), duration: 0.3, timing: Book.curve(0.3, 0.7, 0.3, 1))
    later(0.32) { [self] in
      guard books else {
        finish()
        card.insert(from: raise, appearing: false)
        return
      }
      state = .held
      refresh()
      proxy.seat(from: raise, impact: { Clack.play(.insert) }) { [weak self] in
        guard let self, ShelfCarry.current === self else { return }
        self.finish()
      }
    }
  }
  /// The picture goes and the module on the shelf is drawn as itself again.
  func finish() {
    proxy.remove()
    awaiting?.appear(landed: true)
    awaiting = nil
    hovered?.dragLeave()
    guard ShelfCarry.current === self else { return }
    ShelfCarry.current = nil
    if CardView.pulledID == id { CardView.pulledID = nil }
    refresh()
  }
}
