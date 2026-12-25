import AppKit

/// Makes Ctrl+C / X / V / A / N work like their Cmd versions, for files and for text fields.
final class ExplorerWindow: NSWindow {
    override func sendEvent(_ e: NSEvent) {
        if e.type == .keyDown, e.modifierFlags.intersection([.command, .option, .control, .shift]) == .control,
           e.charactersIgnoringModifiers?.lowercased() == "n", let c = windowController as? BrowserWindowController {
            c.newWindowHere(nil); return
        }
        if e.type == .keyDown, e.modifierFlags.intersection([.command, .option, .control, .shift]) == .control,
           let sel = ["c": #selector(NSText.copy(_:)), "x": #selector(NSText.cut(_:)), "v": #selector(NSText.paste(_:)),
                      "a": #selector(NSText.selectAll(_:))][e.charactersIgnoringModifiers?.lowercased() ?? ""],
           firstResponder?.tryToPerform(sel, with: nil) == true { return }
        super.sendEvent(e)
    }
}

/// The skin's title bar on top, everything else below it.
final class RootController: NSViewController {
    let bar = TitleBar(), split: NSSplitViewController
    init(_ s: NSSplitViewController) { split = s; super.init(nibName: nil, bundle: nil) }
    required init?(coder: NSCoder) { fatalError() }
    override func loadView() {
        view = NSView(); addChild(split)
        for v in [bar, split.view] { v.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(v) }
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: view.topAnchor), bar.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            split.view.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor), split.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)]
            + [bar, split.view].flatMap { [$0.leadingAnchor.constraint(equalTo: view.leadingAnchor), $0.trailingAnchor.constraint(equalTo: view.trailingAnchor)] })
    }
}

final class BrowserWindowController: NSWindowController, NSWindowDelegate, NSMenuItemValidation {
    static var all: [BrowserWindowController] = []
    let left: PaneController, right: PaneController
    private(set) var active: PaneController
    let side = SidebarController()
    private let split = NSSplitViewController()
    private lazy var root = RootController(split)
    private let rightItem: NSSplitViewItem

    init(left l: URL, right r: URL) {
        let two = UserDefaults.standard.bool(forKey: "twoPanes"), w0: CGFloat = two ? 1240 : 800
        left = PaneController(folder: l); right = PaneController(folder: r); active = left
        rightItem = NSSplitViewItem(viewController: right)
        let w = ExplorerWindow(contentRect: NSRect(x: 0, y: 0, width: w0, height: 560),
                               styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        super.init(window: w)
        let sideItem = NSSplitViewItem(sidebarWithViewController: side)
        sideItem.minimumThickness = 140; sideItem.maximumThickness = 240
        let leftItem = NSSplitViewItem(viewController: left)
        for i in [leftItem, rightItem] { i.minimumThickness = 260 }
        rightItem.canCollapse = true
        split.splitViewItems = [sideItem, leftItem, rightItem]
        w.contentViewController = root
        w.setContentSize(NSSize(width: w0, height: 560)); w.minSize = NSSize(width: 480, height: 300)
        w.isReleasedWhenClosed = false; w.delegate = self; w.tabbingMode = .disallowed
        applySkin()
        NotificationCenter.default.addObserver(self, selector: #selector(applySkin), name: .skinChanged, object: nil)
        w.center()
        // Put a second window beside the first when there's room, so dragging between them is easy.
        if let old = (NSApp.keyWindow as? ExplorerWindow) ?? BrowserWindowController.all.last?.window, let area = old.screen?.visibleFrame {
            let f = old.frame, size = w.frame.size
            if f.maxX + size.width <= area.maxX { w.setFrameOrigin(NSPoint(x: f.maxX, y: f.maxY - size.height)) }
            else if f.minX - size.width >= area.minX { w.setFrameOrigin(NSPoint(x: f.minX - size.width, y: f.maxY - size.height)) }
            else if size.width * 2 <= area.width {
                old.setFrameOrigin(NSPoint(x: area.minX, y: f.minY)); w.setFrameOrigin(NSPoint(x: area.minX + f.width, y: f.maxY - size.height))
            } else { w.setFrameOrigin(NSPoint(x: f.minX + 28, y: f.maxY - size.height - 28)) }
        }
        side.onPick = { [weak self] in guard let self else { return }; self.active.go(to: $0); self.window?.makeFirstResponder(self.active.fileView) }
        side.onDrop = { [weak self] in self?.active.transfer($0, to: $1, move: $2) }
        side.onEject = { [weak self] in self?.eject($0) }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(diskGone), name: NSWorkspace.didUnmountNotification, object: nil)
        for p in [left, right] {
            p.openInNewWindow = { BrowserWindowController(left: $0, right: $0).showWindow(nil) }
            p.onLoad = { [weak self] in self?.side.folderLoaded($0, $1) }
            p.onActive = { [weak self] in self?.activate($0) }
            p.onNavigate = { [weak self] in self?.navigated() }
        }
        left.focusOther = { [weak self] in self?.focus(right: true) }
        right.focusOther = { [weak self] in self?.focus(right: false) }
        NotificationCenter.default.addObserver(forName: .reloadAll, object: nil, queue: .main) { [weak self] _ in self?.left.reload(); self?.right.reload() }
        split.view.layoutSubtreeIfNeeded()
        rightItem.isCollapsed = !two
        split.splitView.setPosition(170, ofDividerAt: 0)
        if two { split.splitView.setPosition(705, ofDividerAt: 1) }
        w.makeFirstResponder(left.fileView); activate(left)
        BrowserWindowController.all.append(self)
    }
    required init?(coder: NSCoder) { fatalError() }

    private func activate(_ p: PaneController) { active = p; let two = !rightItem.isCollapsed; left.setActive(two && p === left); right.setActive(two && p === right); navigated() }
    private func navigated() {
        window?.title = active.folder.path == "/" ? "/" : active.folder.lastPathComponent
        root.bar.needsDisplay = true
        side.reveal(active.folder)
        UserDefaults.standard.set([left.folder.path, right.folder.path], forKey: "folders")
    }
    private func focus(right r: Bool) {
        if r && rightItem.isCollapsed { return }
        window?.makeFirstResponder((r ? right : left).fileView)
    }
    @objc private func applySkin() {
        guard let w = window else { return }
        let s = Skin.current, windows = s.style != .mac
        w.titlebarAppearsTransparent = true; w.titleVisibility = .hidden
        for b in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { w.standardWindowButton(b)?.isHidden = windows }
        root.bar.needsDisplay = true

        let plus = NSButton(image: NSImage(systemSymbolName: "plus", accessibilityDescription: "New window")!, target: self, action: #selector(newWindowHere))
        plus.isBordered = false; plus.toolTip = "New window (⌘N or Ctrl+N)"; plus.refusesFirstResponder = true
        plus.contentTintColor = s.isSystem ? nil : s.titleText
        plus.widthAnchor.constraint(equalToConstant: 28).isActive = true
        let gear = NSButton(image: NSImage(systemSymbolName: "gearshape", accessibilityDescription: "Options")!, target: self, action: #selector(showOptions))
        gear.isBordered = false; gear.toolTip = "Options: skins and view"; gear.refusesFirstResponder = true
        gear.contentTintColor = plus.contentTintColor
        gear.widthAnchor.constraint(equalToConstant: 28).isActive = true
        var buttons: [NSView] = [plus, gear]
        if windows {
            buttons += [CaptionButton(.minimize, target: self, action: #selector(minimizeWindow)),
                        CaptionButton(.maximize, target: self, action: #selector(zoomWindow)), CaptionButton(.close, target: self, action: #selector(closeWindow))]
        }
        let row = NSStackView(views: buttons); row.spacing = 3; row.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 6)
        row.frame = NSRect(x: 0, y: 0, width: windows ? 143 : 67, height: 28)
        while !w.titlebarAccessoryViewControllers.isEmpty { w.removeTitlebarAccessoryViewController(at: 0) }
        let corner = NSTitlebarAccessoryViewController(); corner.view = row; corner.layoutAttribute = .right
        w.addTitlebarAccessoryViewController(corner)
    }
    /// The gear's menu: skins first, then how this window looks.
    func optionsMenu() -> NSMenu {
        let m = NSMenu()
        func add(_ t: String, _ target: AnyObject?, _ a: Selector, _ key: String = "", _ mods: NSEvent.ModifierFlags = .command, tag: Int = 0) {
            let i = m.addItem(withTitle: t, action: a, keyEquivalent: key); i.keyEquivalentModifierMask = mods; i.target = target; i.tag = tag
        }
        m.addItem(.sectionHeader(title: "Skin"))
        for (n, s) in Skin.all.enumerated() { add(s.name, NSApp.delegate, #selector(AppDelegate.pickSkin), tag: n) }
        m.addItem(.separator()); m.addItem(.sectionHeader(title: "View"))
        add("Icons", active, #selector(PaneController.showIcons), "1"); add("List", active, #selector(PaneController.showList), "2")
        add("Folder Tree", self, #selector(toggleTree), "t"); add("Two Panes", self, #selector(toggleSecondPane), "d")
        add("Show Hidden Files", active, #selector(PaneController.toggleHidden), ".", [.command, .shift])
        m.addItem(.separator()); m.addItem(.sectionHeader(title: "Sort by"))
        for (n, t) in ["Name", "Size", "Type", "Date Modified"].enumerated() { add(t, active, #selector(PaneController.sortBy), tag: n) }
        return m
    }
    @objc func showOptions(_ b: NSButton) { optionsMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: b.isFlipped ? b.bounds.maxY + 4 : -4), in: b) }
    @objc func minimizeWindow(_ s: Any?) { window?.miniaturize(s) }
    @objc func zoomWindow(_ s: Any?) { window?.zoom(s) }
    @objc func closeWindow(_ s: Any?) { window?.close() }
    func windowDidBecomeKey(_ n: Notification) { root.bar.needsDisplay = true }
    func windowDidResignKey(_ n: Notification) { root.bar.needsDisplay = true }
    @objc func ejectDisk(_ s: Any?) { if let v = Volumes.of(active.folder) { eject(v) } }
    private func eject(_ v: URL) {
        let pane = active, name = v.lastPathComponent
        let started = Volumes.eject(v) { problem in
            pane.busy = nil
            if let problem { Operations.show("Couldn't eject “\(name)”.", problem) }
        }
        if started { pane.busy = "Ejecting “\(name)”…" }
    }
    /// Also runs when Finder or a vault app ejects it.
    @objc private func diskGone(_ n: Notification) {
        guard let v = n.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL else { return }
        left.leave(v); right.leave(v)
    }
    @objc func toggleTree(_ s: Any?) { side.showsTree.toggle() }
    /// Opens another window on the folder you're looking at.
    @objc func newWindowHere(_ s: Any?) { BrowserWindowController(left: active.folder, right: active.folder).showWindow(nil) }
    @objc func toggleSecondPane(_ s: Any?) {
        rightItem.isCollapsed.toggle()
        let two = !rightItem.isCollapsed
        UserDefaults.standard.set(two, forKey: "twoPanes")
        if two, let w = window, w.frame.width < 1000, let area = w.screen?.visibleFrame {
            var f = w.frame; f.size.width = min(1240, area.width); f.origin.x = max(area.minX, min(f.minX, area.maxX - f.width)); w.setFrame(f, display: true)
            split.view.layoutSubtreeIfNeeded(); split.splitView.setPosition(170 + (f.width - 170) / 2, ofDividerAt: 1)
        }
        focus(right: two); activate(two ? right : left)
    }
    func validateMenuItem(_ m: NSMenuItem) -> Bool {
        if m.action == #selector(ejectDisk) {
            let v = Volumes.of(active.folder)
            m.title = v.map { "Eject “\($0.lastPathComponent)”" } ?? "Eject"; return v != nil
        }
        if m.action == #selector(toggleTree) { m.state = side.showsTree ? .on : .off }
        if m.action == #selector(toggleSecondPane) { m.state = rightItem.isCollapsed ? .off : .on }
        return true
    }
    func windowWillClose(_ n: Notification) { BrowserWindowController.all.removeAll { $0 === self } }
}
