import AppKit

/// Folder and file icons, with the same keys, menu and drag and drop as the list.
final class IconGrid: NSCollectionView {
    weak var pane: PaneController?
    private var typed = "", typedAt = 0.0
    private var dropRow: Int? {
        didSet {
            guard dropRow != oldValue else { return }
            for (r, on) in [(oldValue, false), (dropRow, true)] { if let r { (item(at: r) as? IconItem)?.cell.dropTarget = on } }
        }
    }

    override func becomeFirstResponder() -> Bool { pane?.becameActive(); return super.becomeFirstResponder() }

    override func keyDown(with e: NSEvent) {
        if pane?.handleKey(e) == true { return }
        let mods = e.modifierFlags.intersection([.command, .option, .control])
        if mods.isEmpty, let c = e.characters, let u = c.unicodeScalars.first, u.value >= 32, !(0xF700...0xF8FF).contains(u.value) {
            // Typing a name jumps to it.
            typed = e.timestamp - typedAt < 1 ? typed + c : c
            typedAt = e.timestamp
            pane?.selectByPrefix(typed)
            return
        }
        super.keyDown(with: e)
    }
    override func mouseDown(with e: NSEvent) {
        window?.makeFirstResponder(self)
        super.mouseDown(with: e)
        if e.clickCount == 2, indexPathForItem(at: convert(e.locationInWindow, from: nil)) != nil { pane?.openSelection(nil) }
    }
    override func menu(for e: NSEvent) -> NSMenu? {
        window?.makeFirstResponder(self)
        pane?.selectForMenu(row: indexPathForItem(at: convert(e.locationInWindow, from: nil))?.item)
        return menu
    }

    // Drops: onto a folder icon, or anywhere else for the open folder.
    override func draggingEntered(_ i: NSDraggingInfo) -> NSDragOperation { draggingUpdated(i) }
    override func draggingUpdated(_ i: NSDraggingInfo) -> NSDragOperation {
        let p = convert(i.draggingLocation, from: nil)
        let row = indexPathForItem(at: p)?.item
        let op = pane?.dropOperation(i, row: row) ?? []
        dropRow = op.isEmpty ? nil : row.flatMap { pane?.items[$0].isFolder == true ? $0 : nil }
        let v = visibleRect, step: CGFloat = p.y < v.minY + 24 ? -12 : p.y > v.maxY - 24 ? 12 : 0
        if step != 0 { scrollToVisible(NSRect(x: v.minX, y: step < 0 ? v.minY + step : v.maxY + step, width: 1, height: 1)) }
        return op
    }
    override func draggingExited(_ i: NSDraggingInfo?) { dropRow = nil }
    override func draggingEnded(_ i: NSDraggingInfo) { dropRow = nil }
    override func prepareForDragOperation(_ i: NSDraggingInfo) -> Bool { true }
    override func performDragOperation(_ i: NSDraggingInfo) -> Bool {
        let row = indexPathForItem(at: convert(i.draggingLocation, from: nil))?.item
        dropRow = nil
        return pane?.drop(i, row: row) ?? false
    }
    override func concludeDragOperation(_ i: NSDraggingInfo?) {}
}

final class IconCell: NSView {
    weak var label: NSTextField?
    var selected = false { didSet { recolor() } }
    var dropTarget = false { didSet { recolor() } }
    func recolor() {
        needsDisplay = true
        let s = Skin.current
        if label?.isEditable != true { label?.textColor = !s.isSystem && (selected || dropTarget) ? s.selectionText : s.text }
    }
    override func draw(_ r: NSRect) {
        guard selected || dropTarget else { return }
        let s = Skin.current
        (s.isSystem ? s.accent.withAlphaComponent(dropTarget ? 0.45 : 0.28) : s.selection).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 2), xRadius: 6, yRadius: 6).fill()
    }
}

final class IconItem: NSCollectionViewItem {
    static let id = NSUserInterfaceItemIdentifier("icon")
    var cell: IconCell { view as! IconCell }
    override var isSelected: Bool { didSet { cell.selected = isSelected } }

    override func loadView() {
        let v = IconCell(), img = NSImageView(), text = NSTextField(wrappingLabelWithString: "")
        img.imageScaling = .scaleProportionallyUpOrDown; img.unregisterDraggedTypes()
        text.alignment = .center; text.font = .systemFont(ofSize: 12); text.isSelectable = false
        text.maximumNumberOfLines = 2; text.lineBreakMode = .byWordWrapping; text.cell?.truncatesLastVisibleLine = true
        for s in [img, text] { s.translatesAutoresizingMaskIntoConstraints = false; v.addSubview(s) }
        NSLayoutConstraint.activate([
            img.topAnchor.constraint(equalTo: v.topAnchor, constant: 6), img.centerXAnchor.constraint(equalTo: v.centerXAnchor),
            img.widthAnchor.constraint(equalToConstant: 48), img.heightAnchor.constraint(equalToConstant: 48),
            text.topAnchor.constraint(equalTo: img.bottomAnchor, constant: 3),
            text.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 4), text.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -4)
        ])
        v.label = text; view = v; imageView = img; textField = text
    }
    func fill(_ i: Item, opacity: CGFloat) {
        textField?.isEditable = false; textField?.stringValue = i.name
        textField?.drawsBackground = false; textField?.font = Skin.current.font(12); cell.recolor()
        Skin.current.setIcon(imageView, for: i)
        view.alphaValue = opacity; view.toolTip = i.name; cell.dropTarget = false
        view.setAccessibilityLabel(i.name)
    }
}
