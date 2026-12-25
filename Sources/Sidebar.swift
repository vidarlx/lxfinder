import AppKit

final class TreeNode {
    let url: URL, name: String
    var children: [TreeNode]?
    init(_ u: URL, _ n: String) { url = u; name = n }
}

final class EjectButton: NSButton { var volume: URL? }

/// Left side: shortcuts ("Places") or the folder tree ("Folders").
final class SidebarController: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSOutlineViewDataSource, NSOutlineViewDelegate, NSMenuDelegate {
    var onPick: ((URL) -> Void)?
    var onEject: ((URL) -> Void)?
    var onDrop: (([URL], URL, Bool) -> Void)?
    private var places: [(name: String, url: URL)] = []
    private var roots: [TreeNode] = []
    private var current = FileManager.default.homeDirectoryForCurrentUser
    private var revealToken = 0

    private let table = NSTableView()
    let tree = NSOutlineView()
    private let placesScroll = NSScrollView(), treeScroll = NSScrollView()
    private let back = SkinView(), panel = SkinView()
    private let picker = NSSegmentedControl(labels: ["Places", "Folders"], trackingMode: .selectOne, target: nil, action: nil)
    var showsTree = UserDefaults.standard.bool(forKey: "tree") {
        didSet { UserDefaults.standard.set(showsTree, forKey: "tree"); update() }
    }

    override func loadView() {
        for t in [table, tree] {
            t.headerView = nil; t.refusesFirstResponder = true; t.backgroundColor = .clear; t.rowHeight = 24
        }
        table.addTableColumn(NSTableColumn(identifier: .init("place")))
        table.dataSource = self; table.delegate = self; table.target = self; table.action = #selector(clickedPlace)
        table.setAccessibilityLabel("Places")
        let col = NSTableColumn(identifier: .init("folder")); tree.addTableColumn(col); tree.outlineTableColumn = col
        tree.rowHeight = 20; tree.indentationPerLevel = 14
        tree.dataSource = self; tree.delegate = self; tree.target = self; tree.action = #selector(clickedFolder)
        tree.registerForDraggedTypes([.fileURL]); tree.setAccessibilityLabel("Folders")
        for (s, d) in [(placesScroll, table), (treeScroll, tree as NSTableView)] {
            s.documentView = d; s.drawsBackground = false; s.hasVerticalScroller = true; s.autohidesScrollers = true
            s.automaticallyAdjustsContentInsets = false
        }
        for t in [table, tree] { let m = NSMenu(); m.delegate = self; t.menu = m }
        picker.target = self; picker.action = #selector(picked); picker.segmentDistribution = .fillEqually; picker.controlSize = .small
        picker.refusesFirstResponder = true
        for v in [panel, placesScroll, treeScroll, picker] as [NSView] { back.addSubview(v) }
        view = back
        for n in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification, NSWorkspace.didRenameVolumeNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(load), name: n, object: nil)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(update), name: .skinChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(hiddenChanged), name: .reloadAll, object: nil)
        load(); update()
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        let b = back.bounds, inset: CGFloat = Skin.current.placesPanel == nil || (showsTree && Skin.current.style == .xp) ? 0 : 8
        picker.frame = NSRect(x: 10, y: b.maxY - 30, width: max(0, b.width - 20), height: 22)
        var area = NSRect(x: inset, y: inset, width: b.width - 2 * inset, height: max(0, b.height - 38 - inset))
        if !showsTree, inset > 0, Skin.current.style == .xp {
            let h = min(area.height, CGFloat(places.count) * (table.rowHeight + table.intercellSpacing.height) + 8)
            area = NSRect(x: inset, y: area.maxY - h, width: area.width, height: h)
        }
        panel.frame = area
        placesScroll.frame = inset > 0 ? area.insetBy(dx: 2, dy: 4) : area
        treeScroll.frame = inset > 0 ? area.insetBy(dx: 2, dy: 2) : area
        table.sizeLastColumnToFit()
    }

    @objc private func update() {
        let s = Skin.current
        picker.selectedSegment = showsTree ? 1 : 0
        placesScroll.isHidden = showsTree; treeScroll.isHidden = !showsTree
        back.colors = s.sidebar
        panel.colors = [showsTree ? s.treePanel : s.placesPanel].compactMap { $0 }; panel.radius = s.style == .xp && !showsTree ? 5 : 0
        for t in [table, tree] { t.style = s.isSystem ? .sourceList : .fullWidth; t.backgroundColor = .clear }
        table.reloadData()
        let open = tree.selectedRowIndexes
        tree.reloadData(); tree.selectRowIndexes(open, byExtendingSelection: false)
        view.needsLayout = true
        if showsTree { reveal(current) }
    }
    @objc private func picked() { showsTree = picker.selectedSegment == 1 }

    @objc private func load() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let disks = (FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: [.volumeNameKey], options: .skipHiddenVolumes) ?? [])
            .map { (name: (try? $0.resourceValues(forKeys: [.volumeNameKey]))?.volumeName ?? $0.lastPathComponent, url: $0) }
        Volumes.refresh(disks.map(\.url))
        places = [("Home", home)] + ["Desktop", "Documents", "Downloads"].map { ($0, home.appendingPathComponent($0)) }
            + [("Applications", URL(fileURLWithPath: "/Applications"))] + disks
        let old = roots
        roots = ([("Home", home)] + disks).map { p in old.first { $0.url.path == p.1.path } ?? TreeNode(p.1, p.0) }
        table.reloadData(); tree.reloadData(); view.needsLayout = true
        if showsTree { reveal(current) }
    }

    @objc private func clickedPlace() {
        if places.indices.contains(table.clickedRow) { onPick?(places[table.clickedRow].url) }
        table.deselectAll(nil)
    }
    @objc private func clickedFolder() {
        if let n = tree.item(atRow: tree.clickedRow) as? TreeNode { current = n.url; onPick?(n.url) }
    }

    // MARK: Eject

    /// Right-click on a disk.
    func menuNeedsUpdate(_ m: NSMenu) {
        m.removeAllItems()
        let url = m === tree.menu ? (tree.item(atRow: tree.clickedRow) as? TreeNode)?.url
            : places.indices.contains(table.clickedRow) ? places[table.clickedRow].url : nil
        guard let url, isEjectable(url) else { return }
        let i = m.addItem(withTitle: "Eject “\(url.lastPathComponent)”", action: #selector(ejectFromMenu), keyEquivalent: "")
        i.target = self; i.representedObject = url
    }
    @objc private func ejectFromMenu(_ i: NSMenuItem) { if let u = i.representedObject as? URL { onEject?(u) } }
    @objc private func ejectClicked(_ b: EjectButton) { if let u = b.volume { onEject?(u) } }
    private func isEjectable(_ u: URL) -> Bool { Volumes.ejectable.contains { $0.path == u.path } }

    // MARK: Tree

    /// Reads a folder's subfolders in the background, keeping the nodes (and what is expanded) that are still there.
    private func read(_ node: TreeNode, then done: @escaping () -> Void = {}) {
        let hidden = PaneController.showHidden
        DispatchQueue.global(qos: .userInitiated).async {
            let list = (try? FileManager.default.contentsOfDirectory(at: node.url.resolvingSymlinksInPath(), includingPropertiesForKeys: Item.keys,
                                                                     options: hidden ? [] : [.skipsHiddenFiles])) ?? []
            let names = list.map { Item($0, in: node.url) }.filter(\.isFolder).map(\.name)
            DispatchQueue.main.async { [weak self] in self?.merge(names, into: node); done() }
        }
    }
    private func merge(_ names: [String], into node: TreeNode) {
        let names = names.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        if let c = node.children, c.map(\.name) == names { return }
        let old = Dictionary((node.children ?? []).map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        let selected = tree.item(atRow: tree.selectedRow) as? TreeNode
        node.children = names.map { old[$0] ?? TreeNode(node.url.appendingPathComponent($0), $0) }
        tree.reloadItem(node, reloadChildren: true)
        if let selected { select(selected, scroll: false) }
    }
    private func select(_ n: TreeNode, scroll: Bool = true) {
        let r = tree.row(forItem: n)
        guard r >= 0 else { tree.deselectAll(nil); return }
        tree.selectRowIndexes([r], byExtendingSelection: false)
        if scroll { tree.scrollRowToVisible(r) }
    }

    /// Opens the tree down to the folder on show and selects it.
    func reveal(_ url: URL) {
        current = url
        guard showsTree else { return }
        revealToken += 1
        let token = revealToken, path = url.path
        if let n = tree.item(atRow: tree.selectedRow) as? TreeNode, n.url.path == path { return }
        func holds(_ r: String) -> Bool { path == r || path.hasPrefix(r == "/" ? r : r + "/") }
        guard let root = roots.filter({ holds($0.url.path) }).max(by: { $0.url.path.count < $1.url.path.count }) else { tree.deselectAll(nil); return }
        func step(_ n: TreeNode, _ rest: ArraySlice<String>, fresh: Bool) {
            guard token == revealToken else { return }
            guard let next = rest.first else { select(n); return }
            if let c = n.children?.first(where: { $0.name == next }) ?? n.children?.first(where: { $0.name.lowercased() == next.lowercased() }) {
                tree.expandItem(n); step(c, rest.dropFirst(), fresh: false)
            } else if fresh { select(n) }       // hidden or unreadable: stop at the nearest folder
            else { read(n) { step(n, rest, fresh: true) } }
        }
        step(root, url.pathComponents.dropFirst(root.url.pathComponents.count), fresh: false)
    }
    /// The open folder changed on disk.
    func folderLoaded(_ url: URL, _ items: [Item]) {
        func find(_ list: [TreeNode]) {
            for n in list where n.children != nil {
                if n.url.path == url.path { merge(items.filter(\.isFolder).map(\.name), into: n) }
                else if url.path.hasPrefix(n.url.path == "/" ? "/" : n.url.path + "/") { find(n.children!) }
            }
        }
        find(roots)
    }
    @objc private func hiddenChanged() {
        func again(_ list: [TreeNode]) { for n in list { if let c = n.children { read(n); again(c) } } }
        again(roots)
    }

    func outlineView(_ o: NSOutlineView, numberOfChildrenOfItem i: Any?) -> Int { i == nil ? roots.count : (i as! TreeNode).children?.count ?? 0 }
    func outlineView(_ o: NSOutlineView, child n: Int, ofItem i: Any?) -> Any { i == nil ? roots[n] : (i as! TreeNode).children![n] }
    func outlineView(_ o: NSOutlineView, isItemExpandable i: Any) -> Bool { (i as! TreeNode).children?.isEmpty != true }
    func outlineView(_ o: NSOutlineView, shouldExpandItem i: Any) -> Bool {
        let n = i as! TreeNode
        if n.children != nil { return true }
        read(n) { [weak self] in if n.children?.isEmpty == false { self?.tree.expandItem(n) } }
        return false
    }
    func outlineViewItemDidExpand(_ n: Notification) { if let i = n.userInfo?["NSObject"] as? TreeNode { read(i) } }
    func outlineView(_ o: NSOutlineView, rowViewForItem i: Any) -> NSTableRowView? { SkinRow() }
    func outlineView(_ o: NSOutlineView, viewFor c: NSTableColumn?, item: Any) -> NSView? {
        let n = item as! TreeNode, s = Skin.current
        let c = cell(nil, n.name, s.treeText ?? s.sidebarText, n.url)
        if roots.contains(where: { $0 === n }) { Icons.set(c.imageView!, path: n.url.path, isFolder: true) } else { s.setFolderIcon(c.imageView!, n.url) }
        return c
    }
    func outlineView(_ o: NSOutlineView, validateDrop i: NSDraggingInfo, proposedItem item: Any?, proposedChildIndex n: Int) -> NSDragOperation {
        guard let node = item as? TreeNode else { return [] }
        o.setDropItem(node, dropChildIndex: NSOutlineViewDropOnItemIndex)
        return PaneController.operation(for: PaneController.draggedFiles(i), to: node.url, allowed: i.draggingSourceOperationMask)
    }
    func outlineView(_ o: NSOutlineView, acceptDrop i: NSDraggingInfo, item: Any?, childIndex: Int) -> Bool {
        guard let node = item as? TreeNode else { return false }
        let urls = PaneController.draggedFiles(i), op = PaneController.operation(for: urls, to: node.url, allowed: i.draggingSourceOperationMask)
        guard !op.isEmpty else { return false }
        DispatchQueue.main.async { self.onDrop?(urls, node.url, op == .move) }
        return true
    }

    // MARK: Places

    func numberOfRows(in t: NSTableView) -> Int { places.count }
    func tableView(_ t: NSTableView, rowViewForRow r: Int) -> NSTableRowView? { SkinRow() }
    func tableView(_ t: NSTableView, viewFor c: NSTableColumn?, row: Int) -> NSView? {
        let symbols = ["house", "menubar.dock.rectangle", "doc", "arrow.down.circle", "square.grid.2x2"], s = Skin.current
        let icon = s.style == .mac ? NSImage(systemSymbolName: row < symbols.count ? symbols[row] : "externaldrive", accessibilityDescription: nil)!
            : row < symbols.count ? Skin.yellowFolder : nil
        let c = cell(icon, places[row].name, s.sidebarText, places[row].url)
        if icon == nil { Icons.set(c.imageView!, path: places[row].url.path, isFolder: true) }
        return c
    }
    private func cell(_ icon: NSImage?, _ name: String, _ color: NSColor, _ url: URL) -> SkinCell {
        let c = SkinCell(), img = NSImageView(), text = NSTextField(labelWithString: name)
        img.image = icon; c.imageView = img
        img.imageScaling = .scaleProportionallyUpOrDown; img.contentTintColor = color; img.unregisterDraggedTypes()
        text.lineBreakMode = .byTruncatingTail; text.font = Skin.current.font(13)
        text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        for v in [img, text] { v.translatesAutoresizingMaskIntoConstraints = false; c.addSubview(v) }
        c.textField = text; c.color = color
        NSLayoutConstraint.activate([
            img.leadingAnchor.constraint(equalTo: c.leadingAnchor, constant: 4), img.centerYAnchor.constraint(equalTo: c.centerYAnchor),
            img.widthAnchor.constraint(equalToConstant: 17), img.heightAnchor.constraint(equalToConstant: 17),
            text.leadingAnchor.constraint(equalTo: img.trailingAnchor, constant: 6), text.centerYAnchor.constraint(equalTo: c.centerYAnchor),
            text.trailingAnchor.constraint(equalTo: c.trailingAnchor, constant: isEjectable(url) ? -26 : -2)])
        if isEjectable(url) {
            let b = EjectButton(image: NSImage(systemSymbolName: "eject.fill", accessibilityDescription: "Eject \(name)")!, target: self, action: #selector(ejectClicked))
            b.volume = url; b.isBordered = false; b.refusesFirstResponder = true; b.contentTintColor = color; b.toolTip = "Eject “\(name)”"
            b.symbolConfiguration = .init(pointSize: 10, weight: .regular)
            b.translatesAutoresizingMaskIntoConstraints = false; c.addSubview(b)
            NSLayoutConstraint.activate([b.trailingAnchor.constraint(equalTo: c.trailingAnchor, constant: -2), b.centerYAnchor.constraint(equalTo: c.centerYAnchor),
                                         b.widthAnchor.constraint(equalToConstant: 22), b.heightAnchor.constraint(equalToConstant: 20)])
        }
        return c
    }
}
