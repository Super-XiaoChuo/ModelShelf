import AppKit
import ModelShelfCore

final class MemberHeaderCell: NSTableHeaderCell {
  // AppKit can reapply its small native header font during table layout.
  // Constrain the stored NSCell font, not just drawing or the reported value,
  // so text metrics and rendered headers keep the same typography after resize.
  override var font: NSFont? {
    get { super.font }
    set { super.font = .systemFont(ofSize: ShelfStyle.captionSize, weight: .semibold) }
  }
  override func drawInterior(withFrame cellFrame: NSRect, in controlView: NSView) {
    super.drawInterior(withFrame: cellFrame.insetBy(dx: 8, dy: 0), in: controlView)
  }
}

final class MemberDetailsView: FlippedView, NSTableViewDataSource, NSTableViewDelegate {
  let package: ModelPackage
  let heading: NSTextField, summary: NSTextField, location: NSTextField, integrity: NSTextField, source: NSTextField
  let scroll = NSScrollView(), table = NSTableView()
  let moveButton: ActionButton, deleteButton: ActionButton, sourceButton: ActionButton?, recheckButton: ActionButton?
  let dateFormatter = DateFormatter()

  init(
    package: ModelPackage, locationText: String, side: Int, enabled: Bool,
    sourceText: String = "", setSource: (() -> Void)? = nil, recheck: (() -> Void)? = nil,
    move: @escaping () -> Void, delete: @escaping () -> Void
  ) {
    source = multilineLabel(sourceText, size: ShelfStyle.captionSize, lines: 2, color: .secondaryLabelColor)
    source.isSelectable = true
    source.toolTip = sourceText
    sourceButton = setSource.map { ActionButton(L("设置来源…", "Set Source…"), symbol: "link", look: .bare, $0) }
    recheckButton = recheck.map { ActionButton(L("核对两边", "Check Both Sides"), symbol: "checkmark.shield", look: .bare, $0) }
    recheckButton?.toolTip = L("把 Mac 和 NAS 上的每个文件都算一遍 SHA-256，一致的话就重新当作同一份。", "Hashes every file on the Mac and on the NAS; if they match, they count as the same copy again.")
    self.package = package
    heading = multilineLabel(package.name, size: ShelfStyle.sectionSize, lines: 2, bold: true)
    heading.toolTip = package.name
    summary = multilineLabel(
      L("\(package.kind) · \(bytesText(Int64(package.size))) · \(package.members.count) 个文件", "\(coreText(package.kind)) · \(bytesText(Int64(package.size))) · \(package.members.count) files"),
      size: ShelfStyle.bodySize, lines: 2, color: .secondaryLabelColor)
    location = multilineLabel(
      locationText, size: ShelfStyle.captionSize, lines: 2,
      color: .secondaryLabelColor)
    location.isSelectable = true
    location.toolTip = locationText
    let issue =
      package.issues.isEmpty ? L("✓ 文件完整", "✓ Files complete") : "✕ " + package.issues.map(coreText).joined(separator: L("；", "; "))
    integrity = multilineLabel(
      issue, size: ShelfStyle.captionSize, lines: 2,
      color: package.issues.isEmpty ? .systemGreen : .systemRed)
    integrity.toolTip = issue
    moveButton = ActionButton(side == 0 ? L("移到 NAS", "Move to NAS") : L("移到 Mac", "Move to Mac"), symbol: side == 0 ? "arrow.right" : "arrow.left", look: .accent, move)
    deleteButton = ActionButton(L("删除…", "Delete…"), symbol: "trash", look: .danger, delete)
    super.init(frame: .zero)
    for view in [heading, summary, location, integrity, source, scroll, moveButton, deleteButton] + [sourceButton, recheckButton].compactMap({ $0 }) as [NSView] {
      addSubview(view)
    }
    moveButton.isEnabled = enabled
    deleteButton.isEnabled = enabled
    dateFormatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
    for (id, title, width) in [
      ("path", L("路径", "Path"), 440.0), ("size", L("大小", "Size"), 112.0),
      ("modified", L("修改时间", "Modified"), 176.0),
    ] {
      let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
      column.headerCell = MemberHeaderCell(textCell: title)
      column.width = width
      column.minWidth = id == "path" ? 240 : width
      column.maxWidth = id == "path" ? 10000 : width
      column.resizingMask = id == "path" ? .autoresizingMask : []
      column.headerCell.font = .systemFont(ofSize: ShelfStyle.captionSize, weight: .semibold)
      if id == "size" { column.headerCell.alignment = .right }
      table.addTableColumn(column)
    }
    table.rowHeight = 28
    table.intercellSpacing = NSSize(width: 0, height: 0)
    table.usesAlternatingRowBackgroundColors = true
    table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
    table.allowsColumnReordering = false
    table.allowsColumnResizing = false
    table.dataSource = self
    table.delegate = self
    ShelfStyle.configureScroll(scroll)
    scroll.borderType = .lineBorder
    scroll.documentView = table
    table.reloadData()
  }
  required init?(coder: NSCoder) { fatalError() }
  override func layout() {
    super.layout()
    let w = bounds.width
    let h = bounds.height
    let inset: CGFloat = 24
    let contentWidth = w - 2 * inset
    var nextY: CGFloat = 20
    // Reserve a second line only when its text needs one. The original line
    // limits and maximum heights remain available for long names and paths.
    for (field, minimum, maximum) in [
      (heading, CGFloat(28), CGFloat(52)),
      (summary, CGFloat(38), CGFloat(38)),
      (location, CGFloat(18), CGFloat(36)),
      (integrity, CGFloat(18), CGFloat(32)),
      (source, CGFloat(source.stringValue.isEmpty ? 0 : 18), CGFloat(source.stringValue.isEmpty ? 0 : 32)),
    ] {
      field.preferredMaxLayoutWidth = contentWidth
      let measured = field.cell?.cellSize(forBounds:
        NSRect(x: 0, y: 0, width: contentWidth, height: 10000)).height ?? maximum
      let height = min(maximum, max(minimum, ceil(measured)))
      field.frame = NSRect(x: inset, y: nextY, width: contentWidth, height: height)
      nextY += height + 8
    }
    let tableTop = nextY + 4
    let buttonY = h - 20 - ShelfStyle.buttonHeight
    scroll.frame = NSRect(x: inset, y: tableTop, width: contentWidth,
      height: max(100, buttonY - 16 - tableTop))
    table.tableColumns[0].width = max(240, scroll.contentSize.width - 288)
    deleteButton.frame = NSRect(x: inset, y: buttonY, width: 190, height: ShelfStyle.buttonHeight)
    var extraX = deleteButton.frame.maxX + 8
    for button in [sourceButton, recheckButton].compactMap({ $0 }) {
      button.frame = NSRect(x: extraX, y: buttonY, width: button.fittingWidth, height: ShelfStyle.buttonHeight)
      extraX += button.fittingWidth + 4
    }
    moveButton.frame = NSRect(
      x: w - inset - 144, y: buttonY, width: 144, height: ShelfStyle.buttonHeight)
  }
  func numberOfRows(in tableView: NSTableView) -> Int { package.members.count }
  func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView?
  {
    guard let column = tableColumn else { return nil }
    let cell = NSTableCellView(frame: NSRect(x: 0, y: 0, width: column.width, height: 28))
    let member = package.members[row]
    let value: String
    switch column.identifier.rawValue {
    case "size": value = bytesText(Int64(member.stamp.size))
    case "modified": value = dateFormatter.string(from: member.stamp.date)
    default: value = member.relative
    }
    let field = label(value, size: ShelfStyle.captionSize)
    field.font = .monospacedDigitSystemFont(ofSize: ShelfStyle.captionSize, weight: .regular)
    field.alignment = column.identifier.rawValue == "size" ? .right : .left
    field.lineBreakMode =
      column.identifier.rawValue == "path" ? .byTruncatingMiddle : .byTruncatingTail
    field.toolTip = value
    field.isSelectable = true
    field.frame = NSRect(x: 8, y: 5, width: column.width - 16, height: 18)
    field.autoresizingMask = [.width]
    cell.addSubview(field)
    cell.textField = field
    return cell
  }
}
