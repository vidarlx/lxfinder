import AppKit

extension Notification.Name { static let skinChanged = Notification.Name("lxploreSkinChanged") }

private func rgb(_ h: Int) -> NSColor {
    NSColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: 1)
}

/// One look for the whole app. To add a skin, add an entry to `all`.
struct Skin {
    /// `xp` puts the window buttons on the right and uses yellow folders and green arrows.
    enum Style { case mac, xp }
    var id: String, name: String
    var style = Style.mac
    var appearance: NSAppearance.Name?
    var content = NSColor.textBackgroundColor, text = NSColor.labelColor, secondary = NSColor.secondaryLabelColor
    var selection = NSColor.selectedContentBackgroundColor, selectionText = NSColor.alternateSelectedControlTextColor
    var accent = NSColor.controlAccentColor
    var title: [NSColor] = [], titleText = NSColor.labelColor, titleAngle: CGFloat = -90
    var bar: [NSColor] = []
    var sidebar: [NSColor] = [], sidebarText = NSColor.labelColor
    /// Boxes drawn behind the shortcuts and the tree.
    var placesPanel: NSColor?, treePanel: NSColor?, treeText: NSColor?
    var fontName: String?

    var isSystem: Bool { id == "system" }
    func font(_ size: CGFloat) -> NSFont { fontName.flatMap { NSFont(name: $0, size: size) } ?? .systemFont(ofSize: size) }

    static let all: [Skin] = [
        Skin(id: "system", name: "System", title: [.windowBackgroundColor]),
        Skin(id: "xpdark", name: "XP Dark", style: .xp, appearance: .darkAqua,
             content: rgb(0x1A1D25), text: rgb(0xE9EDF5), secondary: rgb(0x98A2B8), selection: rgb(0x2C62C8), selectionText: .white, accent: rgb(0x4C8DFF),
             title: [rgb(0x2F5FBF), rgb(0x1F428F), rgb(0x1A3678)], titleText: .white,
             bar: [rgb(0x2A2F3B), rgb(0x222630)], sidebar: [rgb(0x22376B), rgb(0x1A2036)], sidebarText: rgb(0xC9DAFF),
             placesPanel: rgb(0x2B3A63), treePanel: rgb(0x1E222C), treeText: rgb(0xE9EDF5)),
        Skin(id: "midnight", name: "Midnight", appearance: .darkAqua,
             content: rgb(0x10131F), text: rgb(0xDDE3F5), secondary: rgb(0x8C96B5), selection: rgb(0x3B4C8C), selectionText: .white, accent: rgb(0x7C9CFF),
             title: [rgb(0x1A1F33)], titleText: rgb(0xDDE3F5), bar: [rgb(0x1A1F33)], sidebar: [rgb(0x151929)], sidebarText: rgb(0xC3CCE8)),
        Skin(id: "paper", name: "Paper", appearance: .aqua,
             content: rgb(0xFBF6EA), text: rgb(0x3B3226), secondary: rgb(0x7A6D58), selection: rgb(0xE5C9A0), selectionText: rgb(0x3B3226), accent: rgb(0xB5651D),
             title: [rgb(0xEFE5CF)], titleText: rgb(0x3B3226), bar: [rgb(0xEFE5CF)], sidebar: [rgb(0xF4ECDA)], sidebarText: rgb(0x3B3226), fontName: "Georgia")
    ]

    static var current: Skin = {
        var id = UserDefaults.standard.string(forKey: "skin")
        if id == "xp" || id == "classic" { id = "xpdark" }      // the two skins it replaced
        return all.first { $0.id == id } ?? all[0]
    }()
    static func use(_ id: String) {
        guard let s = all.first(where: { $0.id == id }) else { return }
        current = s
        UserDefaults.standard.set(id, forKey: "skin")
        applyAppearance()
        NotificationCenter.default.post(name: .skinChanged, object: nil)
    }
    static func applyAppearance() { NSApp.appearance = current.appearance.flatMap { NSAppearance(named: $0) } }

    // MARK: Icons

    func setIcon(_ view: NSImageView?, for item: Item) {
        guard let view else { return }
        if item.isFolder { setFolderIcon(view, item.url) } else { Icons.set(view, path: item.url.path, isFolder: false, stamp: item.modified) }
    }
    func setFolderIcon(_ view: NSImageView, _ url: URL) {
        if style == .mac { Icons.set(view, path: url.path, isFolder: true) } else { view.identifier = nil; view.image = Skin.yellowFolder }
    }

    /// Our own drawing of a yellow folder.
    static let yellowFolder = NSImage(size: NSSize(width: 48, height: 48), flipped: false) { _ in
        let edge = rgb(0xB8860B)
        func fill(_ p: NSBezierPath, _ a: Int, _ b: Int) {
            NSGradient(starting: rgb(a), ending: rgb(b))!.draw(in: p, angle: -90); edge.setStroke(); p.lineWidth = 1.2; p.stroke()
        }
        let back = NSBezierPath()
        back.move(to: NSPoint(x: 4, y: 9)); back.line(to: NSPoint(x: 4, y: 38)); back.line(to: NSPoint(x: 7, y: 41))
        back.line(to: NSPoint(x: 18, y: 41)); back.line(to: NSPoint(x: 22, y: 37)); back.line(to: NSPoint(x: 43, y: 37))
        back.line(to: NSPoint(x: 43, y: 9)); back.close()
        fill(back, 0xFBE08A, 0xE9B93A)
        fill(NSBezierPath(roundedRect: NSRect(x: 4, y: 7, width: 40, height: 25), xRadius: 2, yRadius: 2), 0xFFF3B5, 0xF6CD55)
        return true
    }

    /// An open folder with a sheet of paper in it: the app icon and the title bar icon.
    static let openFolder = NSImage(size: NSSize(width: 48, height: 48), flipped: false) { _ in
        func shape(_ pts: [(CGFloat, CGFloat)], _ r: CGFloat, _ a: Int, _ b: Int, _ edge: Int) {
            let p = NSBezierPath(), n = pts.count
            let at = pts.map { NSPoint(x: $0.0, y: $0.1) }
            p.move(to: NSPoint(x: (at[n - 1].x + at[0].x) / 2, y: (at[n - 1].y + at[0].y) / 2))
            for i in 0..<n { p.appendArc(from: at[i], to: at[(i + 1) % n], radius: r) }
            p.close()
            NSGradient(starting: rgb(a), ending: rgb(b))!.draw(in: p, angle: -90)
            rgb(edge).setStroke(); p.lineWidth = 0.9; p.stroke()
        }
        shape([(4, 8), (4, 40), (18, 40), (22, 36), (40, 36), (40, 8)], 2, 0xF2C94F, 0xD99A1C, 0xA8740F)
        shape([(10, 12), (10, 33.5), (36, 33.5), (36, 12)], 1, 0xFFFFFF, 0xE4ECF7, 0x9FB0C8)
        rgb(0xA9BBD6).setFill()
        NSRect(x: 14, y: 30, width: 18, height: 1).fill()
        shape([(4, 8), (11.5, 28), (46, 28), (39.5, 8)], 2, 0xFFEFA6, 0xF5C544, 0xA8740F)
        return true
    }

    func navIcon(_ symbol: String) -> NSImage {
        let plain = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)!
        guard style == .xp else { return plain }
        return NSImage(size: NSSize(width: 22, height: 22), flipped: false) { r in
            let circle = NSBezierPath(ovalIn: r.insetBy(dx: 1, dy: 1))
            NSGradient(starting: rgb(0x4DBB52), ending: rgb(0x2F9440))!.draw(in: circle, angle: -90)
            let conf = NSImage.SymbolConfiguration(pointSize: 11, weight: .heavy).applying(.init(paletteColors: [.white]))
            let arrow = ["chevron.left": "arrow.left", "chevron.right": "arrow.right"][symbol] ?? symbol
            if let g = NSImage(systemSymbolName: arrow, accessibilityDescription: nil)?.withSymbolConfiguration(conf) {
                g.draw(in: NSRect(x: r.midX - g.size.width / 2, y: r.midY - g.size.height / 2, width: g.size.width, height: g.size.height))
            }
            return true
        }
    }
}

/// Flat or gradient background. Draws nothing when it has no colours, so the normal macOS look shows through.
final class SkinView: NSView {
    var colors: [NSColor] = [] { didSet { needsDisplay = true } }
    var angle: CGFloat = -90, radius: CGFloat = 0
    override func draw(_ r: NSRect) {
        let path = NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius)
        if colors.count > 1 { NSGradient(colors: colors)?.draw(in: path, angle: angle) }
        else if let c = colors.first { c.setFill(); path.fill() }
    }
}

/// Selected rows in the skin's colours.
final class SkinRow: NSTableRowView {
    override var isSelected: Bool { didSet { recolor() } }
    override var interiorBackgroundStyle: NSView.BackgroundStyle { Skin.current.isSystem ? super.interiorBackgroundStyle : .normal }
    override func didAddSubview(_ v: NSView) { super.didAddSubview(v); recolor() }
    override func drawSelection(in r: NSRect) {
        if Skin.current.isSystem { super.drawSelection(in: r); return }
        Skin.current.selection.setFill(); bounds.fill()
    }
    private func recolor() {
        guard !Skin.current.isSystem else { return }
        for case let c as SkinCell in subviews { c.textField?.textColor = isSelected ? Skin.current.selectionText : c.color }
    }
}
final class SkinCell: NSTableCellView {
    var color = NSColor.labelColor { didSet { textField?.textColor = color } }
}

/// The skin's title bar, drawn under the real (see-through) one.
final class TitleBar: NSView {
    override func draw(_ r: NSRect) {
        let s = Skin.current
        guard !s.title.isEmpty, let w = window else { return }
        if s.title.count > 1 { NSGradient(colors: s.title)?.draw(in: bounds, angle: s.titleAngle) } else { s.title[0].setFill(); bounds.fill() }
        let windows = s.style != .mac
        let attr: [NSAttributedString.Key: Any] = [.font: NSFontManager.shared.convert(s.font(13), toHaveTrait: .boldFontMask),
                                                   .foregroundColor: s.titleText]
        let text = w.title as NSString, size = text.size(withAttributes: attr)
        let room = bounds.width - (windows ? 182 : 180)
        var x = windows ? 30 : max(100, (bounds.width - size.width) / 2)
        if !windows, size.width > room { x = 100 }
        text.draw(with: NSRect(x: x, y: (bounds.height - size.height) / 2, width: min(size.width + 2, room), height: size.height),
                  options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: attr)
        Skin.openFolder.draw(in: NSRect(x: windows ? 7 : x - 24, y: (bounds.height - 19) / 2, width: 19, height: 19))
        if !w.isKeyWindow { (windows ? NSColor.black.withAlphaComponent(0.35) : NSColor.white.withAlphaComponent(0.08)).setFill(); bounds.fill(using: .sourceOver) }
    }
}

/// Windows-style minimise, maximise and close buttons.
final class CaptionButton: NSButton {
    enum Kind: String { case minimize = "Minimize", maximize = "Zoom", close = "Close" }
    private var kind = Kind.close
    convenience init(_ k: Kind, target: AnyObject, action: Selector) {
        self.init(frame: NSRect(x: 0, y: 0, width: 21, height: 21))
        kind = k; self.target = target; self.action = action; title = ""; isBordered = false; toolTip = k.rawValue; refusesFirstResponder = true
        setAccessibilityLabel(k.rawValue)
        widthAnchor.constraint(equalToConstant: 21).isActive = true; heightAnchor.constraint(equalToConstant: 21).isActive = true
    }
    override var isFlipped: Bool { false }
    override func draw(_ r: NSRect) {
        let box = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 5, yRadius: 5)
        (kind == .close ? rgb(0xE0503A) : rgb(0x4C83E6)).setFill(); box.fill()
        if isHighlighted { NSColor.black.withAlphaComponent(0.3).setFill(); box.fill() }
        NSColor.white.set()
        let g = NSBezierPath(); g.lineWidth = 1.6; g.lineCapStyle = .round
        switch kind {
        case .minimize: g.move(to: NSPoint(x: 6, y: 7)); g.line(to: NSPoint(x: 15, y: 7))
        case .maximize: g.appendRoundedRect(NSRect(x: 6, y: 6, width: 9, height: 9), xRadius: 1.5, yRadius: 1.5)
        case .close: g.move(to: NSPoint(x: 6, y: 6)); g.line(to: NSPoint(x: 15, y: 15)); g.move(to: NSPoint(x: 15, y: 6)); g.line(to: NSPoint(x: 6, y: 15))
        }
        g.stroke()
    }
}
