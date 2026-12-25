import AppKit
import UniformTypeIdentifiers

struct Item: Equatable {
    let url: URL, name: String, isFolder: Bool, size: Int64, modified: Date, kind: String, hidden: Bool

    static let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .fileSizeKey,
                                         .contentModificationDateKey, .localizedTypeDescriptionKey, .isHiddenKey]
    /// `source` is the same item as listed by the system, with its details already loaded.
    init(_ source: URL, in dir: URL) {
        let url = dir.appendingPathComponent(source.lastPathComponent)
        let v = try? source.resourceValues(forKeys: Set(Item.keys))
        var folder = v?.isDirectory == true && v?.isPackage != true
        if v?.isSymbolicLink == true {
            var d: ObjCBool = false
            folder = FileManager.default.fileExists(atPath: url.path, isDirectory: &d) && d.boolValue
                && (try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.isPackageKey]))?.isPackage != true
        }
        self.url = url; name = url.lastPathComponent; isFolder = folder
        size = v?.isDirectory == true ? -1 : Int64(v?.fileSize ?? 0)
        modified = v?.contentModificationDate ?? .distantPast
        kind = v?.localizedTypeDescription ?? ""
        hidden = v?.isHidden == true || name.hasPrefix(".")
    }
}

/// File list with Explorer keys.
final class FileTable: NSTableView {
    weak var pane: PaneController?
    override func becomeFirstResponder() -> Bool { pane?.becameActive(); return super.becomeFirstResponder() }
    override func keyDown(with e: NSEvent) {
        if pane?.handleKey(e) != true { super.keyDown(with: e) }
    }
    override func menu(for event: NSEvent) -> NSMenu? {
        window?.makeFirstResponder(self)
        let r = row(at: convert(event.locationInWindow, from: nil))
        pane?.selectForMenu(row: r < 0 ? nil : r)
        return super.menu(for: event)
    }
}

final class PaneController: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate,
                            NSMenuItemValidation, NSMenuDelegate, NSCollectionViewDataSource, NSCollectionViewDelegate {
    private(set) var folder: URL
    private(set) var items: [Item] = []
    var focusOther: (() -> Void)?
    var onActive: ((PaneController) -> Void)?
    var onNavigate: (() -> Void)?
    var onLoad: ((URL, [Item]) -> Void)?
    private let topBack = SkinView(), bottomBack = SkinView(), address = NSTextField(labelWithString: "Address")

    let table = FileTable()
    let grid = IconGrid()
    private let tableScroll = NSScrollView(), gridScroll = NSScrollView()
    /// Icons or list, for every window.
    static var icons: Bool {
        get { UserDefaults.standard.object(forKey: "icons") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "icons"); NotificationCenter.default.post(name: .viewChanged, object: nil) }
    }
    private var icons = PaneController.icons
    var fileView: NSView { icons ? grid : table }
    var openInNewWindow: ((URL) -> Void)?
    let pathField = NSTextField()
    let statusLabel = NSTextField(labelWithString: "")
    private let bar = NSView()
    private var buttons: [NSButton] = []
    private var back: [URL] = [], forward: [URL] = []
    private var loadToken = 0
    private var watcher: DispatchSourceFileSystemObject?
    private var reloadPending = false
    private var renaming: URL?
    var busy: String? { didSet { updateStatus() } }
    static var showHidden = false
    /// Lists a folder. Replaceable so tests can play a slow disk.
    static var list: (URL, Bool) throws -> [URL] = { dir, hidden in
        try FileManager.default.contentsOfDirectory(at: dir.resolvingSymlinksInPath(), includingPropertiesForKeys: Item.keys, options: hidden ? [] : [.skipsHiddenFiles])
    }
    private var loading = false

    init(folder: URL) { self.folder = folder; super.init(nibName: nil, bundle: nil) }
    required init?(coder: NSCoder) { fatalError() }
    deinit { watcher?.cancel() }

    // MARK: Layout

    override func loadView() {
        func button(_ symbol: String, _ tip: String, _ action: Selector) -> NSButton {
            let b = NSButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: tip)!, target: self, action: action)
            b.isBordered = false; b.toolTip = tip; b.refusesFirstResponder = true
            b.widthAnchor.constraint(equalToConstant: 24).isActive = true
            return b
        }
        buttons = [button("chevron.left", "Back (⌥←)", #selector(goBack)), button("chevron.right", "Forward (⌥→)", #selector(goForward)),
                   button("arrow.up", "Up (⌥↑)", #selector(goUp))]
        pathField.delegate = self
        pathField.target = self; pathField.action = #selector(pathEntered)
        pathField.cell?.sendsActionOnEndEditing = false
        pathField.cell?.isScrollable = true
        pathField.bezelStyle = .roundedBezel
        pathField.setAccessibilityLabel("Folder path")
        let row = NSStackView(views: buttons + [address, pathField]); row.spacing = 4
        row.edgeInsets = NSEdgeInsets(top: 6, left: 8, bottom: 6, right: 8)

        for (id, title, width, key) in [("name", "Name", 190.0, "name"), ("size", "Size", 75, "size"),
                                        ("kind", "Type", 110, "kind"), ("date", "Date modified", 135, "date")] {
            let c = NSTableColumn(identifier: .init(id)); c.title = title; c.width = width; c.minWidth = 50
            c.sortDescriptorPrototype = NSSortDescriptor(key: key, ascending: true)
            if id == "size" { c.headerCell.alignment = .right }
            table.addTableColumn(c)
        }
        table.sortDescriptors = [NSSortDescriptor(key: "name", ascending: true)]
        table.pane = self
        table.dataSource = self; table.delegate = self
        table.style = .fullWidth
        table.rowHeight = 22
        table.usesAlternatingRowBackgroundColors = false
        table.allowsMultipleSelection = true
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        table.target = self; table.doubleAction = #selector(doubleClicked)
        table.registerForDraggedTypes([.fileURL])
        table.setDraggingSourceOperationMask([.copy, .move], forLocal: true)
        table.setDraggingSourceOperationMask([.copy, .move], forLocal: false)
        table.setAccessibilityLabel("Files")
        let menu = NSMenu(); menu.delegate = self; table.menu = menu

        let flow = NSCollectionViewFlowLayout()
        flow.itemSize = NSSize(width: 104, height: 92); flow.minimumInteritemSpacing = 6; flow.minimumLineSpacing = 6
        flow.sectionInset = NSEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
        grid.collectionViewLayout = flow
        grid.register(IconItem.self, forItemWithIdentifier: IconItem.id)
        grid.pane = self; grid.dataSource = self; grid.delegate = self; grid.menu = menu
        grid.isSelectable = true; grid.allowsMultipleSelection = true; grid.allowsEmptySelection = true
        grid.registerForDraggedTypes([.fileURL])
        grid.setDraggingSourceOperationMask([.copy, .move], forLocal: true)
        grid.setDraggingSourceOperationMask([.copy, .move], forLocal: false)
        grid.setAccessibilityLabel("Files")

        let scroll = NSView()
        for (sv, doc) in [(tableScroll, table as NSView), (gridScroll, grid)] {
            sv.documentView = doc; sv.hasVerticalScroller = true; sv.hasHorizontalScroller = doc === table; sv.autohidesScrollers = true
            sv.frame = scroll.bounds; sv.autoresizingMask = [.width, .height]; scroll.addSubview(sv)
        }
        tableScroll.isHidden = icons; gridScroll.isHidden = !icons
        statusLabel.font = .systemFont(ofSize: 11); statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        bar.wantsLayer = true

        let v = NSView()
        for s in [topBack, bottomBack, bar, row, scroll, statusLabel] { s.translatesAutoresizingMaskIntoConstraints = false; v.addSubview(s) }
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: v.safeAreaLayoutGuide.topAnchor),
            row.leadingAnchor.constraint(equalTo: v.leadingAnchor), row.trailingAnchor.constraint(equalTo: v.trailingAnchor),
            bar.topAnchor.constraint(equalTo: row.bottomAnchor), bar.heightAnchor.constraint(equalToConstant: 2),
            bar.leadingAnchor.constraint(equalTo: v.leadingAnchor), bar.trailingAnchor.constraint(equalTo: v.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: bar.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: v.leadingAnchor), scroll.trailingAnchor.constraint(equalTo: v.trailingAnchor),
            statusLabel.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: 4),
            statusLabel.bottomAnchor.constraint(equalTo: v.bottomAnchor, constant: -5),
            statusLabel.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 10),
            statusLabel.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -10),
            topBack.topAnchor.constraint(equalTo: v.topAnchor), topBack.bottomAnchor.constraint(equalTo: scroll.topAnchor),
            bottomBack.topAnchor.constraint(equalTo: scroll.bottomAnchor), bottomBack.bottomAnchor.constraint(equalTo: v.bottomAnchor),
            topBack.leadingAnchor.constraint(equalTo: v.leadingAnchor), topBack.trailingAnchor.constraint(equalTo: v.trailingAnchor),
            bottomBack.leadingAnchor.constraint(equalTo: v.leadingAnchor), bottomBack.trailingAnchor.constraint(equalTo: v.trailingAnchor),
            v.widthAnchor.constraint(greaterThanOrEqualToConstant: 240)
        ])
        view = v
        NotificationCenter.default.addObserver(self, selector: #selector(redrawRows), name: .cutChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(viewChanged), name: .viewChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(applySkin), name: .skinChanged, object: nil)
        applySkin()
        show(folder)
    }
    @objc private func applySkin() {
        let s = Skin.current
        topBack.colors = s.bar; bottomBack.colors = s.bar
        for (b, n) in zip(buttons, ["chevron.left", "chevron.right", "arrow.up"]) { b.image = s.navIcon(n); b.contentTintColor = s.isSystem ? nil : s.text }
        address.isHidden = s.style == .mac; address.font = s.font(12); address.textColor = s.secondary
        pathField.font = s.font(13)
        statusLabel.font = s.font(11); statusLabel.textColor = s.secondary
        table.backgroundColor = s.content; grid.backgroundColors = [s.content]
        setActive(barOn)
        if renaming == nil { reloadRows(selecting: selectedRows) }
    }
    private var barOn = false
    @objc private func viewChanged() {
        guard icons != PaneController.icons else { return }
        let rows = selectedRows, focused = view.window?.firstResponder === fileView
        icons = PaneController.icons
        tableScroll.isHidden = icons; gridScroll.isHidden = !icons
        reloadRows(selecting: rows)
        if focused { view.window?.makeFirstResponder(fileView) }
    }
    private func reloadRows(selecting rows: IndexSet) {
        if icons { grid.reloadData() } else { table.reloadData() }
        selectedRows = rows
    }
    var selectedRows: IndexSet {
        get { icons ? IndexSet(grid.selectionIndexPaths.map(\.item)) : table.selectedRowIndexes }
        set {
            if icons { grid.selectionIndexPaths = Set(newValue.map { IndexPath(item: $0, section: 0) }) }
            else { table.selectRowIndexes(newValue, byExtendingSelection: false) }
            updateStatus()
        }
    }
    private func reveal(_ row: Int) {
        if icons { grid.layoutSubtreeIfNeeded(); grid.scrollToItems(at: [IndexPath(item: row, section: 0)], scrollPosition: .nearestHorizontalEdge) }
        else { table.scrollRowToVisible(row) }
    }
    func selectForMenu(row: Int?) {
        guard let row else { selectedRows = []; return }
        if !selectedRows.contains(row) { selectedRows = [row] }
    }
    func selectByPrefix(_ p: String) {
        guard let r = items.firstIndex(where: { $0.name.range(of: p, options: [.caseInsensitive, .anchored, .diacriticInsensitive]) != nil }) else { return }
        selectedRows = [r]; reveal(r)
    }

    func becameActive() { onActive?(self) }
    func setActive(_ on: Bool) { barOn = on; bar.layer?.backgroundColor = (on ? Skin.current.accent : .clear).cgColor }
    @objc private func redrawRows() {
        guard renaming == nil else { return }
        if icons {
            for case let c as IconItem in grid.visibleItems() {
                if let r = grid.indexPath(for: c)?.item, items.indices.contains(r) { c.view.alphaValue = opacity(items[r]) }
            }
            return
        }
        table.enumerateAvailableRowViews { _, r in
            guard self.items.indices.contains(r) else { return }
            (self.table.view(atColumn: 0, row: r, makeIfNecessary: false))?.alphaValue = self.opacity(self.items[r])
        }
    }
    private func opacity(_ i: Item) -> CGFloat { Clipboard.isCut(i.url) || i.hidden ? 0.5 : 1 }

    /// Explorer keys, the same in both views. Returns false for anything else.
    func handleKey(_ e: NSEvent) -> Bool {
        let mods = e.modifierFlags.intersection([.command, .option, .control, .shift])
        switch (e.keyCode, mods) {
        case (36, []), (76, []): openSelection(nil)                 // Enter
        case (51, []), (117, []), (51, .command): deleteSelection(nil) // Del, Backspace
        case (120, []): renameSelection(nil)                        // F2
        case (96, []): refresh(nil)                                 // F5
        case (36, .option), (76, .option): showProperties(nil)      // Alt+Enter
        case (126, .option), (126, .command): goUp(nil)             // Alt+Up
        case (123, .option): goBack(nil)
        case (124, .option): goForward(nil)
        case (48, []), (48, .shift): focusOther?()                  // Tab
        default: return false
        }
        return true
    }

    // MARK: Navigation

    func go(to url: URL) {
        let url = url.standardizedFileURL
        guard url.path != folder.path else { refresh(nil); return }
        back.append(folder); forward = []
        show(url)
    }
    @objc func goBack(_ s: Any?) { if let u = back.popLast() { forward.append(folder); show(u, select: [folder]) } }
    @objc func goForward(_ s: Any?) { if let u = forward.popLast() { back.append(folder); show(u) } }
    @objc func goUp(_ s: Any?) {
        guard folder.path != "/" else { return }
        let child = folder
        back.append(folder); forward = []
        show(folder.deletingLastPathComponent(), select: [child])
    }
    /// The disk is gone: show the home folder, and forget its folders in Back and Forward.
    func leave(_ volume: URL) {
        back.removeAll { Volumes.holds(volume, $0) }; forward.removeAll { Volumes.holds(volume, $0) }
        if Volumes.holds(volume, folder) { renaming = nil; show(FileManager.default.homeDirectoryForCurrentUser) }
        else { buttons[0].isEnabled = !back.isEmpty; buttons[1].isEnabled = !forward.isEmpty }
    }
    @objc func refresh(_ s: Any?) { reload() }
    @objc func editPath(_ s: Any?) { view.window?.makeFirstResponder(pathField) }

    @objc private func pathEntered() {
        let path = (pathField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).expandingTildeInPath
        DispatchQueue.global(qos: .userInitiated).async {
            var d: ObjCBool = false
            let found = path.hasPrefix("/") && FileManager.default.fileExists(atPath: path, isDirectory: &d), isFolder = d.boolValue
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                guard found else { Operations.show("Can't find that folder.", path.isEmpty ? "Type a path." : path); return }
                let url = URL(fileURLWithPath: path)
                if isFolder { self.go(to: url) } else { self.go(to: url.deletingLastPathComponent()); self.reload(select: [url]) }
                self.view.window?.makeFirstResponder(self.fileView)
            }
        }
    }

    private func show(_ url: URL, select: [URL] = []) {
        folder = url
        pendingSelect = []; pendingRename = false
        items = []; loadError = nil; loaded = false; loading = false; reloadRows(selecting: [])
        pathField.stringValue = url.path
        buttons[0].isEnabled = !back.isEmpty; buttons[1].isEnabled = !forward.isEmpty; buttons[2].isEnabled = url.path != "/"
        watch(url)
        reload(select: select)
        onNavigate?()
    }

    private func watch(_ url: URL) {
        watcher?.cancel(); watcher = nil
        // Opening can wait on a sleeping disk, so not on the main thread.
        DispatchQueue.global(qos: .userInitiated).async {
            let fd = open(url.path, O_EVTONLY)
            guard fd >= 0 else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.folder == url, self.watcher == nil else { close(fd); return }
                self.startWatching(fd)
            }
        }
    }
    private func startWatching(_ fd: Int32) {
        let w = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .delete, .rename], queue: .main)
        w.setEventHandler { [weak self] in
            guard let self, !self.reloadPending else { return }
            self.reloadPending = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { self.reloadPending = false; self.reload() }
        }
        w.setCancelHandler { close(fd) }
        w.resume(); watcher = w
    }

    /// Reads the folder in the background. Keeps the selection unless `select` names something else.
    func reload(select: [URL] = [], thenRename: Bool = false) {
        guard renaming == nil else { return }
        // A later refresh must not lose a selection that is still waiting to be shown.
        if !select.isEmpty { pendingSelect = select }
        if thenRename { pendingRename = true }
        loadToken += 1
        let token = loadToken, dir = folder, hidden = PaneController.showHidden
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self, token == self.loadToken, self.items.isEmpty, !self.loaded else { return }
            self.loading = true; self.updateStatus()
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let read = Result { try PaneController.list(dir, hidden).map { Item($0, in: dir) } }
            DispatchQueue.main.async { [weak self] in
                guard let self, token == self.loadToken else { return }
                self.loading = false; self.loaded = true
                guard self.renaming == nil else { return }
                let before = self.items
                let select = self.pendingSelect, thenRename = self.pendingRename
                self.pendingSelect = []; self.pendingRename = false
                let keep = Set((select.isEmpty ? self.selection.map(\.url) : select).map(\.path))
                switch read {
                case .success(let list): self.items = self.sorted(list); self.loadError = nil
                case .failure(let e): self.items = []; self.loadError = e.localizedDescription
                }
                let rows = IndexSet(self.items.indices.filter { keep.contains(self.items[$0].url.path) })
                // Nothing changed: leave the view alone, so a click or drag in progress isn't disturbed.
                if before != self.items || before.isEmpty { self.reloadRows(selecting: rows) }
                else if rows != self.selectedRows { self.selectedRows = rows } else { self.updateStatus() }
                if !select.isEmpty, let r = rows.first { self.reveal(r) }
                if self.loadError == nil { self.onLoad?(dir, self.items) }
                if thenRename { self.renameSelection(nil) }
            }
        }
    }
    private var loadError: String?
    private var loaded = false
    private var pendingSelect: [URL] = [], pendingRename = false

    private func sorted(_ list: [Item]) -> [Item] {
        let d = table.sortDescriptors.first, up = d?.ascending ?? true
        func order(_ a: Item, _ b: Item) -> ComparisonResult {
            switch d?.key {
            case "size": return a.size == b.size ? .orderedSame : a.size < b.size ? .orderedAscending : .orderedDescending
            case "date": return a.modified.compare(b.modified)
            case "kind": return a.kind.localizedStandardCompare(b.kind)
            default: return .orderedSame
            }
        }
        return list.sorted { a, b in
            if a.isFolder != b.isFolder { return a.isFolder }
            var o = order(a, b)
            if o == .orderedSame { o = a.name.localizedStandardCompare(b.name) }
            return o == (up ? .orderedAscending : .orderedDescending)
        }
    }

    private func updateStatus() {
        if let busy { statusLabel.stringValue = busy; return }
        if loading { statusLabel.stringValue = "Reading “\(folder.lastPathComponent)”… the disk may be waking up"; return }
        if !loaded { statusLabel.stringValue = ""; return }
        if let loadError { statusLabel.stringValue = loadError; return }
        let sel = selection
        let list = sel.isEmpty ? items : sel
        let bytes = list.reduce(Int64(0)) { $0 + max(0, $1.size) }
        statusLabel.stringValue = "\(list.count) \(list.count == 1 ? "item" : "items")\(sel.isEmpty ? "" : " selected")"
            + (bytes > 0 ? " · \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))" : "")
    }

    // MARK: Actions

    var selection: [Item] { selectedRows.compactMap { items.indices.contains($0) ? items[$0] : nil } }

    @objc private func doubleClicked() { if table.clickedRow >= 0 { openSelection(nil) } }
    @objc func openSelection(_ s: Any?) {
        let sel = selection
        if sel.count == 1, sel[0].isFolder { go(to: sel[0].url); return }
        for i in sel where !i.isFolder { NSWorkspace.shared.open(i.url) }
    }
    @objc func copy(_ s: Any?) { if !selection.isEmpty { Clipboard.write(selection.map(\.url), cut: false) } }
    @objc func cut(_ s: Any?) { if !selection.isEmpty { Clipboard.write(selection.map(\.url), cut: true) } }
    @objc func paste(_ s: Any?) {
        let urls = Clipboard.files, cut = Clipboard.isCut, stamp = Clipboard.stamp
        guard !urls.isEmpty else { return }
        transfer(urls, to: folder, move: cut) { r in
            if cut && r.errors.isEmpty && !r.cancelled { Clipboard.finishCut(stamp: stamp) }
        }
    }
    func transfer(_ urls: [URL], to dir: URL, move: Bool, done: @escaping (TransferResult) -> Void = { _ in }) {
        Operations.transfer(urls, to: dir, move: move, status: { [weak self] in self?.busy = $0 }) { [weak self] r in
            done(r)
            guard let self else { return }
            self.reload(select: dir.path == self.folder.path ? r.created : [])
        }
    }
    @objc func deleteSelection(_ s: Any?) {
        let urls = selection.map(\.url)
        guard !urls.isEmpty else { return }
        let next = selectedRows.first ?? 0
        Operations.trash(urls) { [weak self] in
            guard let self else { return }
            let gone = Set(urls.map(\.path)), left = self.items.filter { !gone.contains($0.url.path) }
            self.reload(select: left.isEmpty ? [] : [left[min(next, left.count - 1)].url])
        }
    }
    @objc func newFolder(_ s: Any?) {
        do { reload(select: [try FileOps.newFolder(in: folder)], thenRename: true) }
        catch { Operations.show("Couldn't make a folder here.", error.localizedDescription) }
    }
    @objc func showProperties(_ s: Any?) {
        let urls = selection.map(\.url)
        PropertiesPanel.show(urls.isEmpty ? [folder] : urls)
    }
    @objc func revealInFinder(_ s: Any?) {
        let urls = selection.map(\.url)
        NSWorkspace.shared.activateFileViewerSelecting(urls.isEmpty ? [folder] : urls)
    }
    @objc func toggleHidden(_ s: Any?) { PaneController.showHidden.toggle(); NotificationCenter.default.post(name: .reloadAll, object: nil) }

    func validateMenuItem(_ m: NSMenuItem) -> Bool {
        switch m.action {
        case #selector(copy(_:)), #selector(cut(_:)), #selector(deleteSelection), #selector(openSelection): return !selection.isEmpty
        case #selector(openNewWindow): return selection.contains { $0.isFolder }
        case #selector(showIcons): m.state = icons ? .on : .off; return true
        case #selector(showList): m.state = icons ? .off : .on; return true
        case #selector(sortBy): m.state = table.sortDescriptors.first?.key == PaneController.sortKeys[m.tag] ? .on : .off; return true
        case #selector(renameSelection): return selection.count == 1
        case #selector(paste(_:)): return !Clipboard.files.isEmpty
        case #selector(goBack): return !back.isEmpty
        case #selector(goForward): return !forward.isEmpty
        case #selector(goUp): return folder.path != "/"
        case #selector(toggleHidden): m.state = PaneController.showHidden ? .on : .off; return true
        default: return true
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ t: String, _ a: Selector) { menu.addItem(withTitle: t, action: a, keyEquivalent: "").target = self }
        if !selection.isEmpty {
            add("Open", #selector(openSelection))
            if selection.contains(where: \.isFolder) { add("Open in New Window", #selector(openNewWindow)) }
            menu.addItem(.separator())
            add("Cut", #selector(cut(_:))); add("Copy", #selector(copy(_:)))
        }
        add("Paste", #selector(paste(_:))); menu.addItem(.separator())
        if selection.isEmpty { add("New Folder", #selector(newFolder)) }
        else { add("Rename", #selector(renameSelection)); add("Delete", #selector(deleteSelection)) }
        add("Show in Finder", #selector(revealInFinder)); menu.addItem(.separator())
        add("Properties", #selector(showProperties))
    }

    // MARK: Rename

    @objc func renameSelection(_ s: Any?) {
        guard selection.count == 1, let row = selectedRows.first else { return }
        reveal(row)
        if icons { grid.layoutSubtreeIfNeeded() }
        guard let field = icons ? grid.item(at: row)?.textField
            : (table.view(atColumn: 0, row: row, makeIfNecessary: true) as? NSTableCellView)?.textField else { return }
        renaming = items[row].url
        if !Skin.current.isSystem { field.textColor = Skin.current.text; field.backgroundColor = Skin.current.content; field.drawsBackground = true }
        field.isEditable = true; field.delegate = self
        guard view.window?.makeFirstResponder(field) == true else { renaming = nil; field.isEditable = false; return }
        let name = items[row].name as NSString
        let stem = items[row].isFolder ? name.length : (name.deletingPathExtension as NSString).length
        field.currentEditor()?.selectedRange = NSRange(location: 0, length: stem)
    }

    func control(_ c: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        guard sel == #selector(NSResponder.cancelOperation(_:)) else { return false }
        if c === pathField { c.abortEditing(); pathField.stringValue = folder.path }
        else if let url = renaming {
            renaming = nil; c.abortEditing()
            (c as? NSTextField)?.stringValue = url.lastPathComponent; (c as? NSTextField)?.isEditable = false
            reload()
        }
        view.window?.makeFirstResponder(fileView)
        return true
    }

    func controlTextDidEndEditing(_ n: Notification) {
        guard let field = n.object as? NSTextField, field !== pathField, let url = renaming else { return }
        renaming = nil; field.isEditable = false
        var result = url
        do { result = try FileOps.rename(url, to: field.stringValue) }
        catch {
            field.stringValue = url.lastPathComponent
            Operations.show("Couldn't rename “\(url.lastPathComponent)”.", error.localizedDescription)
        }
        reload(select: [result])
        if (n.userInfo?["NSTextMovement"] as? Int) == NSTextMovement.return.rawValue {
            DispatchQueue.main.async { self.view.window?.makeFirstResponder(self.fileView) }
        }
    }

    // MARK: Table

    func tableView(_ t: NSTableView, rowViewForRow r: Int) -> NSTableRowView? { SkinRow() }
    func numberOfRows(in t: NSTableView) -> Int { items.count }
    func tableView(_ t: NSTableView, sortDescriptorsDidChange old: [NSSortDescriptor]) {
        let keep = Set(selection.map(\.url.path))
        items = sorted(items)
        reloadRows(selecting: IndexSet(items.indices.filter { keep.contains(items[$0].url.path) }))
    }
    static let sortKeys = ["name", "size", "kind", "date"]
    /// View menu. Choosing the current order again reverses it.
    @objc func sortBy(_ m: NSMenuItem) {
        let key = PaneController.sortKeys[m.tag], d = table.sortDescriptors.first
        table.sortDescriptors = [NSSortDescriptor(key: key, ascending: d?.key == key ? !(d?.ascending ?? false) : true)]
    }
    @objc func showIcons(_ s: Any?) { PaneController.icons = true }
    @objc func showList(_ s: Any?) { PaneController.icons = false }
    @objc func openNewWindow(_ s: Any?) { for i in selection where i.isFolder { openInNewWindow?(i.url) } }

    // MARK: Icons

    func collectionView(_ c: NSCollectionView, numberOfItemsInSection n: Int) -> Int { icons ? items.count : 0 }
    func collectionView(_ c: NSCollectionView, itemForRepresentedObjectAt p: IndexPath) -> NSCollectionViewItem {
        let v = c.makeItem(withIdentifier: IconItem.id, for: p)
        if items.indices.contains(p.item) { (v as? IconItem)?.fill(items[p.item], opacity: opacity(items[p.item])) }
        return v
    }
    func collectionView(_ c: NSCollectionView, didSelectItemsAt p: Set<IndexPath>) { updateStatus() }
    func collectionView(_ c: NSCollectionView, didDeselectItemsAt p: Set<IndexPath>) { updateStatus() }
    func collectionView(_ c: NSCollectionView, canDragItemsAt p: Set<IndexPath>, with e: NSEvent) -> Bool { true }
    func collectionView(_ c: NSCollectionView, pasteboardWriterForItemAt p: IndexPath) -> NSPasteboardWriting? { items[p.item].url as NSURL }
    func tableViewSelectionDidChange(_ n: Notification) { updateStatus() }
    func tableView(_ t: NSTableView, typeSelectStringFor c: NSTableColumn?, row: Int) -> String? {
        c?.identifier.rawValue == "name" ? items[row].name : nil
    }

    private static let dates: DateFormatter = { let f = DateFormatter(); f.dateStyle = .short; f.timeStyle = .short; return f }()

    func tableView(_ t: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        guard let id = column?.identifier, items.indices.contains(row) else { return nil }
        let item = items[row], isName = id.rawValue == "name"
        let cell = t.makeView(withIdentifier: id, owner: nil) as? SkinCell ?? makeCell(id, icon: isName)
        let text = cell.textField!
        text.isEditable = false; text.drawsBackground = false
        text.font = Skin.current.font(isName ? 13 : 12)
        cell.color = isName ? Skin.current.text : Skin.current.secondary
        switch id.rawValue {
        case "name": text.stringValue = item.name; Skin.current.setIcon(cell.imageView, for: item)
        case "size": text.stringValue = item.size < 0 ? "" : ByteCountFormatter.string(fromByteCount: item.size, countStyle: .file)
        case "kind": text.stringValue = item.kind
        default: text.stringValue = item.modified == .distantPast ? "" : PaneController.dates.string(from: item.modified)
        }
        cell.alphaValue = isName ? opacity(item) : 1
        return cell
    }

    private func makeCell(_ id: NSUserInterfaceItemIdentifier, icon: Bool) -> SkinCell {
        let cell = SkinCell(); cell.identifier = id
        let text = NSTextField(labelWithString: ""); text.lineBreakMode = .byTruncatingMiddle
        text.translatesAutoresizingMaskIntoConstraints = false
        text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        if id.rawValue == "size" { text.alignment = .right }
        cell.addSubview(text); cell.textField = text
        var lead = cell.leadingAnchor, gap: CGFloat = 2
        if icon {
            let img = NSImageView(); img.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(img); cell.imageView = img
            NSLayoutConstraint.activate([img.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
                                         img.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                                         img.widthAnchor.constraint(equalToConstant: 16), img.heightAnchor.constraint(equalToConstant: 16)])
            lead = img.trailingAnchor; gap = 5
        }
        NSLayoutConstraint.activate([text.leadingAnchor.constraint(equalTo: lead, constant: gap),
                                     text.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -2),
                                     text.centerYAnchor.constraint(equalTo: cell.centerYAnchor)])
        return cell
    }

    // MARK: Drag and drop

    func tableView(_ t: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? { items[row].url as NSURL }

    static func draggedFiles(_ info: NSDraggingInfo) -> [URL] {
        (info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL])?
            .map { URL(fileURLWithPath: $0.path) } ?? []
    }

    /// Same disk moves, another disk copies, Option always copies.
    static func operation(for urls: [URL], to dir: URL, allowed: NSDragOperation) -> NSDragOperation {
        guard let first = urls.first else { return [] }
        if urls.contains(where: { FileOps.isInside(dir, item: $0) }) { return [] }
        let canMove = allowed.contains(.move) || allowed.contains(.generic)
        if canMove, FileOps.sameVolume(first, dir) || !allowed.contains(.copy) {
            return urls.allSatisfy { $0.deletingLastPathComponent().path == dir.path } ? [] : .move
        }
        return allowed.contains(.copy) ? .copy : []
    }

    func tableView(_ t: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int,
                   proposedDropOperation op: NSTableView.DropOperation) -> NSDragOperation {
        let target = op == .on && items.indices.contains(row) && items[row].isFolder ? row : nil
        if target == nil { t.setDropRow(-1, dropOperation: .on) }
        return dropOperation(info, row: target)
    }
    func tableView(_ t: NSTableView, acceptDrop info: NSDraggingInfo, row: Int, dropOperation: NSTableView.DropOperation) -> Bool {
        drop(info, row: row)
    }

    private func dropFolder(_ row: Int?) -> URL {
        if let row, items.indices.contains(row), items[row].isFolder { return items[row].url }
        return folder
    }
    func dropOperation(_ info: NSDraggingInfo, row: Int?) -> NSDragOperation {
        PaneController.operation(for: PaneController.draggedFiles(info), to: dropFolder(row), allowed: info.draggingSourceOperationMask)
    }
    func drop(_ info: NSDraggingInfo, row: Int?) -> Bool {
        let dir = dropFolder(row), urls = PaneController.draggedFiles(info), op = dropOperation(info, row: row)
        guard !op.isEmpty else { return false }
        DispatchQueue.main.async { self.transfer(urls, to: dir, move: op == .move) }
        return true
    }
}

extension Notification.Name { static let viewChanged = Notification.Name("lxploreViewChanged") }
extension Notification.Name { static let reloadAll = Notification.Name("lxploreReloadAll") }
