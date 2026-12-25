import AppKit

/// Drives the real window with key events. Private clipboard, fake Trash, temp folders.
final class FakeDrag: NSObject, NSDraggingInfo {
    var at = NSPoint.zero
    let draggingPasteboard: NSPasteboard, draggingSourceOperationMask: NSDragOperation
    init(_ p: NSPasteboard, _ m: NSDragOperation) { draggingPasteboard = p; draggingSourceOperationMask = m }
    var draggingDestinationWindow: NSWindow? { nil }; var draggingLocation: NSPoint { at }
    var draggedImageLocation: NSPoint { .zero }; var draggedImage: NSImage? { nil }; var draggingSource: Any? { nil }
    var draggingSequenceNumber: Int { 1 }; var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false; var numberOfValidItemsForDrop = 1
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func slideDraggedImage(to p: NSPoint) {}; func resetSpringLoading() {}
    func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for v: NSView?, classes: [AnyClass],
        searchOptions: [NSPasteboard.ReadingOptionKey: Any], using b: @escaping (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
}

@main struct UITests {
    static var failures = 0
    static func expect(_ ok: Bool, _ what: String) { print(ok ? "  ok    \(what)" : "  FAIL  \(what)"); if !ok { failures += 1 } }
    static func spin(_ t: Double = 0.5) { RunLoop.main.run(until: Date(timeIntervalSinceNow: t)) }

    static func main() throws {
        let app = NSApplication.shared; app.setActivationPolicy(.accessory); app.mainMenu = AppDelegate.menu()
        let fm = FileManager.default
        let root = URL(fileURLWithPath: fm.temporaryDirectory.resolvingSymlinksInPath().path).appendingPathComponent("panes-ui-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        let a = root.appendingPathComponent("Projects"), b = root.appendingPathComponent("Backup"), bin = root.appendingPathComponent("bin")
        for d in [a.appendingPathComponent("Photos/2026"), a.appendingPathComponent("Invoices"), b, bin] { try fm.createDirectory(at: d, withIntermediateDirectories: true) }
        for (n, c) in [("notes.txt", 1200), ("report.pdf", 48000), ("budget.csv", 5300), ("todo.md", 300)] { try Data(count: c).write(to: a.appendingPathComponent(n)) }
        try Data(count: 777).write(to: a.appendingPathComponent("Photos/2026/p.jpg"))
        try fm.createSymbolicLink(at: b.appendingPathComponent("link"), withDestinationURL: a.appendingPathComponent("Photos"))
        FileOps.trash = { u in let t = bin.appendingPathComponent(UUID().uuidString); try fm.moveItem(at: u, to: t); return t }
        Clipboard.board = NSPasteboard(name: .init("panes-test-\(UUID().uuidString)"))
        func has(_ d: URL, _ n: String) -> Bool { FileOps.exists(d.appendingPathComponent(n)) }

        let d = UserDefaults.standard; for k in ["icons", "twoPanes", "tree", "skin"] { d.removeObject(forKey: k) }
        expect(PaneController.icons && !d.bool(forKey: "twoPanes"), "starts with icons and one pane")
        PaneController.icons = false; d.set(true, forKey: "twoPanes")
        let wc = BrowserWindowController(left: a, right: b); var w = wc.window!
        w.orderBack(nil); spin(1)
        func key(_ code: UInt16, _ chars: String, _ m: NSEvent.ModifierFlags = []) {
            w.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: m, timestamp: 0, windowNumber: w.windowNumber,
                                         context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)!); spin()
        }
        func pick(_ p: PaneController, _ names: String...) {
            w.makeFirstResponder(p.table)
            p.table.selectRowIndexes(IndexSet(p.items.indices.filter { names.contains(p.items[$0].name) }), byExtendingSelection: false)
        }
        func shot(_ win: NSWindow, _ name: String) {
            guard let dir = ProcessInfo.processInfo.environment["SHOTS"] else { return }
            let v = win.contentView!.superview!; v.layoutSubtreeIfNeeded()
            let r = v.bitmapImageRepForCachingDisplay(in: v.bounds)!; v.cacheDisplay(in: v.bounds, to: r)
            try! r.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
        }
        let L = wc.left, R = wc.right

        expect(L.items.map(\.name) == ["Invoices", "Photos", "budget.csv", "notes.txt", "report.pdf", "todo.md"], "folders first, then by name")
        pick(L, "notes.txt", "todo.md"); key(8, "c", .control)
        key(48, "\t"); expect(wc.active === R, "Tab switches pane")
        key(9, "v", .control)
        expect(has(b, "notes.txt") && has(b, "todo.md") && has(a, "notes.txt"), "Ctrl+C, Ctrl+V copies")
        expect(Set(R.selection.map(\.name)) == ["notes.txt", "todo.md"], "pasted files are selected")
        shot(w, "main")
        pick(L, "report.pdf"); key(7, "x", .control); expect(has(a, "report.pdf"), "Ctrl+X alone moves nothing")
        pick(R); key(9, "v", .control)
        expect(has(b, "report.pdf") && !has(a, "report.pdf") && Clipboard.files.isEmpty, "Ctrl+X, Ctrl+V moves")
        expect(!L.items.contains { $0.name == "report.pdf" }, "other pane updates by itself")
        pick(R, "todo.md"); key(117, "\u{F728}", .function); expect(!has(b, "todo.md"), "Del deletes")
        pick(R, "notes.txt"); key(51, "\u{7F}"); expect(!has(b, "notes.txt") && (try! fm.contentsOfDirectory(atPath: bin.path)).count == 2, "Backspace deletes, to the Trash")

        pick(L, "notes.txt"); key(120, "\u{F705}", .function)
        let ed = w.firstResponder as? NSTextView
        expect(ed?.selectedRange().length == 5, "F2 selects the name without extension")
        ed?.insertText("diary", replacementRange: ed!.selectedRange()); key(36, "\r")
        expect(has(a, "diary.txt") && !has(a, "notes.txt") && w.firstResponder === L.table, "rename")
        key(120, "\u{F705}", .function); (w.firstResponder as? NSTextView)?.insertText("zzz", replacementRange: NSRange(location: 0, length: 5)); key(53, "\u{1B}")
        expect(has(a, "diary.txt") && w.firstResponder === L.table, "Esc cancels rename")

        pick(L, "Photos"); key(36, "\r"); expect(L.folder.lastPathComponent == "Photos" && L.items.map(\.name) == ["2026"], "Enter opens folder")
        key(126, "\u{F700}", [.option, .function]); expect(L.folder.path == a.path && L.selection.map(\.name) == ["Photos"], "Alt+Up goes up")
        key(123, "\u{F702}", [.option, .function]); expect(L.folder.lastPathComponent == "Photos", "Alt+Left goes back")
        L.go(to: a); spin()
        pick(R, "link"); key(36, "\r"); expect(R.items.map(\.name) == ["2026"], "linked folder opens"); R.goBack(nil); spin()

        L.newFolder(nil); spin(); (w.firstResponder as? NSTextView)?.insertText("Made", replacementRange: NSRange(location: 0, length: 10)); key(36, "\r")
        expect(has(a, "Made"), "new folder can be named straight away")

        func drag(_ u: [URL], to p: PaneController, row: Int, mask: NSDragOperation = [.copy, .move]) -> NSDragOperation {
            let pb = NSPasteboard(name: .init("panes-drag-test")); pb.clearContents(); pb.writeObjects(u as [NSURL])
            let d = FakeDrag(pb, mask), op: NSTableView.DropOperation = .on
            let r = p.tableView(p.table, validateDrop: d, proposedRow: row, proposedDropOperation: op)
            if !r.isEmpty { _ = p.tableView(p.table, acceptDrop: d, row: row, dropOperation: op); spin() }
            return r
        }
        expect(drag([a.appendingPathComponent("budget.csv")], to: R, row: -1, mask: .copy) == .copy && has(a, "budget.csv") && has(b, "budget.csv"), "Option-drag copies")
        expect(drag([a.appendingPathComponent("diary.txt")], to: R, row: -1) == .move && has(b, "diary.txt") && !has(a, "diary.txt"), "drag to other pane moves")
        let inv = L.items.firstIndex { $0.name == "Invoices" }!
        expect(drag([b.appendingPathComponent("diary.txt")], to: L, row: inv) == .move && has(a, "Invoices/diary.txt"), "drop on a folder row goes inside it")
        expect(drag([a.appendingPathComponent("Invoices")], to: L, row: L.items.firstIndex { $0.name == "Invoices" }!) == [], "folder can't be dropped on itself")

        var asked = 0; Operations.ask = { _, _ in asked += 1; return (.keepBoth, true) }
        pick(L, "budget.csv"); key(8, "c", .control); pick(R); key(9, "v", .control)
        expect(asked == 1 && has(b, "budget copy.csv"), "conflict asks first")

        let p = PropertiesPanel.show([a.appendingPathComponent("Photos")]); spin()
        expect(p.value("Contains") == "1 files, 1 folders" && p.value("Size").contains("777"), "folder properties: \(p.value("Size")), \(p.value("Contains"))")
        shot(p, "props"); p.close()
        wc.toggleSecondPane(nil); spin(); expect(R.view.isHiddenOrHasHiddenAncestor || R.view.frame.width < 1, "second pane hides")

        // Every way to open another window.
        let del = AppDelegate(); app.delegate = del
        func opens(_ what: String, _ act: () -> Void) {
            let n = BrowserWindowController.all.count; act(); spin()
            let now = BrowserWindowController.all
            expect(now.count == n + 1 && now.last!.left.folder.path == wc.active.folder.path, "new window on the same folder: \(what)")
            if now.count > n { now.last!.close(); spin(0.2) }
        }
        w.makeKeyAndOrderFront(nil); spin()
        opens("Ctrl+N") { key(45, "n", .control) }
        opens("menu") { del.newWindow(nil) }
        opens("plus button") { (w.titlebarAccessoryViewControllers.first?.view.subviews.first as? NSButton)?.performClick(nil) }

        // Icon view, one pane per window, two windows.
        PaneController.icons = true
        let one = BrowserWindowController(left: a, right: a), two = BrowserWindowController(left: b, right: b)
        one.window!.orderBack(nil); two.window!.orderBack(nil); spin(1)
        let A = one.left, B = two.left
        expect(one.right.view.isHiddenOrHasHiddenAncestor || one.right.view.frame.width < 1, "one pane by default")
        expect(!one.window!.frame.intersects(two.window!.frame.insetBy(dx: 2, dy: 2)), "second window opens beside the first")
        func sel(_ p: PaneController, _ names: String...) {
            w = p.view.window!; w.makeFirstResponder(p.grid)
            p.selectedRows = IndexSet(p.items.indices.filter { names.contains(p.items[$0].name) })
        }
        try Data(count: 900).write(to: a.appendingPathComponent("letter.txt")); try Data(count: 900).write(to: a.appendingPathComponent("song.mp3")); spin(1)
        expect(A.grid.numberOfItems(inSection: 0) == A.items.count && A.items.contains { $0.name == "song.mp3" }, "icons show new files by themselves")
        sel(A, "letter.txt"); shot(w, "icons"); key(8, "c", .control); sel(B); key(9, "v", .control)
        expect(has(b, "letter.txt") && has(a, "letter.txt") && B.selection.map(\.name) == ["letter.txt"], "icons: Ctrl+C, Ctrl+V between windows")
        key(51, "\u{7F}"); expect(!has(b, "letter.txt"), "icons: Del deletes")
        sel(A, "letter.txt"); key(120, "\u{F705}", .function)
        (w.firstResponder as? NSTextView)?.insertText("memo", replacementRange: NSRange(location: 0, length: 6)); key(36, "\r")
        expect(has(a, "memo.txt") && w.firstResponder === A.grid, "icons: F2 renames")
        key(1, "s"); expect(A.selection.map(\.name) == ["song.mp3"], "icons: typing jumps to a name")
        key(0, "a", .control); expect(A.selection.count == A.items.count, "icons: Ctrl+A selects all")
        func dropAt(_ u: URL, _ p: PaneController, on name: String?) -> NSDragOperation {
            let pb = NSPasteboard(name: .init("panes-drag-test")); pb.clearContents(); pb.writeObjects([u as NSURL])
            let d = FakeDrag(pb, [.copy, .move])
            let r = name.flatMap { n in p.items.firstIndex { $0.name == n } }.map { p.grid.layoutAttributesForItem(at: IndexPath(item: $0, section: 0))!.frame }
            d.at = p.grid.convert(r.map { NSPoint(x: $0.midX, y: $0.midY) } ?? NSPoint(x: p.grid.bounds.maxX - 3, y: p.grid.bounds.maxY - 3), to: nil)
            let op = p.grid.draggingUpdated(d); if !op.isEmpty { _ = p.grid.performDragOperation(d); spin() }
            return op
        }
        expect(dropAt(a.appendingPathComponent("song.mp3"), B, on: nil) == .move && has(b, "song.mp3") && !has(a, "song.mp3"), "icons: drag to other window moves")
        expect(dropAt(a.appendingPathComponent("memo.txt"), A, on: "Made") == .move && has(a, "Made/memo.txt"), "icons: drop on a folder icon")
        sel(A, "Photos"); key(36, "\r"); expect(A.folder.lastPathComponent == "Photos", "icons: Enter opens folder")
        key(126, "\u{F700}", [.option, .function]); expect(A.selection.map(\.name) == ["Photos"], "icons: Alt+Up goes up")
        // Tree: follows the open folder, updates, navigates, takes drops.
        let T = one.side.tree
        func at() -> String? { (T.item(atRow: T.selectedRow) as? TreeNode)?.url.path }
        func node(_ u: URL) -> TreeNode? { (0..<T.numberOfRows).lazy.compactMap { T.item(atRow: $0) as? TreeNode }.first { $0.url.path == u.path } }
        // /var is hidden on the startup disk, so the test looks at a folder in a fake home's place: show hidden files.
        A.toggleHidden(nil); one.toggleTree(nil); spin(2)
        expect(at() == a.path, "tree opens to the current folder (\(at() ?? "none"))")
        A.go(to: a.appendingPathComponent("Photos/2026")); spin(1); expect(at() == a.appendingPathComponent("Photos/2026").path, "tree follows navigation")
        A.go(to: a); spin(1); expect(at() == a.path, "tree follows back")
        try fm.createDirectory(at: a.appendingPathComponent("Zed"), withIntermediateDirectories: true); spin(1)
        expect(node(a.appendingPathComponent("Zed")) != nil && at() == a.path, "new folder appears in the tree")
        let pb = NSPasteboard(name: .init("panes-drag-test")); pb.clearContents(); pb.writeObjects([a.appendingPathComponent("todo.md") as NSURL])
        let fd = FakeDrag(pb, [.copy, .move]), zed = node(a.appendingPathComponent("Zed"))
        expect(one.side.outlineView(T, validateDrop: fd, proposedItem: zed, proposedChildIndex: -1) == .move
               && one.side.outlineView(T, acceptDrop: fd, item: zed, childIndex: -1), "tree accepts a drop"); spin()
        expect(has(a, "Zed/todo.md"), "dropped file lands in that folder")
        A.toggleHidden(nil); spin(1)
        one.side.onPick?(a.appendingPathComponent("Photos")); spin(1); expect(A.folder.lastPathComponent == "Photos", "picking a folder opens it")
        A.go(to: a); spin(1)

        try Data(count: 900).write(to: a.appendingPathComponent("a rather long file name.txt")); spin(1)
        for s in Skin.all {
            Skin.use(s.id); sel(A, "budget.csv"); spin(0.6)
            one.side.showsTree = false; A.go(to: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library")); A.go(to: a); spin(0.6); sel(A, "budget.csv", "Made"); shot(one.window!, "skin-\(s.id)")
            one.side.showsTree = true; PaneController.icons = false; spin(0.8); shot(one.window!, "skin-\(s.id)-tree"); PaneController.icons = true; spin(0.2)
            expect(A.selection.count == 2, "skin \(s.name) keeps selection")
        }
        // A disk that takes 2 seconds to answer: the window must stay responsive and say what it's doing.
        let normal = PaneController.list
        PaneController.list = { u, h in Thread.sleep(forTimeInterval: 2); return try normal(u, h) }
        let t0 = Date(); A.go(to: a.appendingPathComponent("Photos"))
        expect(Date().timeIntervalSince(t0) < 0.3, "slow disk: opening a folder doesn't block")
        var worst = 0.0, last = Date()
        while Date().timeIntervalSince(t0) < 1 { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02)); worst = max(worst, -last.timeIntervalSinceNow); last = Date() }
        expect(worst < 0.3 && A.statusLabel.stringValue.hasPrefix("Reading"), "slow disk: window responsive, says it's reading")
        PaneController.list = normal
        A.go(to: a); spin(2.5); expect(A.folder.path == a.path && A.items.contains { $0.name == "Photos" }, "slow disk: late answer doesn't replace the newer folder")
        let menu = one.optionsMenu()
        func choose(_ t: String) { menu.update(); menu.performActionForItem(at: menu.indexOfItem(withTitle: t)); spin(0.3); menu.update() }
        choose("XP Dark"); expect(Skin.current.id == "xpdark" && menu.item(withTitle: "XP Dark")?.state == .on, "options menu changes the skin")
        let treeWas = one.side.showsTree; choose("Folder Tree"); expect(one.side.showsTree != treeWas, "options menu toggles the tree")
        choose("List"); expect(!PaneController.icons && menu.item(withTitle: "List")?.state == .on, "options menu changes the view"); choose("Icons")
        let extra = BrowserWindowController(left: a, right: a); extra.window!.makeKeyAndOrderFront(nil); spin()
        let count = BrowserWindowController.all.count; extra.window!.performClose(nil); spin()
        expect(BrowserWindowController.all.count == count - 1, "Cmd+W closes a window in the XP skin")
        // Eject: a throwaway encrypted image made by the test, never one of the real disks.
        func run(_ a: [String], _ input: String = "") {
            let p = Process(), i = Pipe(); p.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil"); p.arguments = a
            p.standardInput = i; p.standardOutput = FileHandle.nullDevice; try! p.run()
            i.fileHandleForWriting.write(Data(input.utf8)); try? i.fileHandleForWriting.close(); p.waitUntilExit()
        }
        func until(_ t: Double = 20, _ ok: () -> Bool) -> Bool { let end = Date() + t; while !ok() && Date() < end { spin(0.1) }; return ok() }
        let volume = URL(fileURLWithPath: "/Volumes/lxtest\(getpid())"), image = root.appendingPathComponent("v.sparseimage").path
        run(["create", "-quiet", "-size", "20m", "-fs", "exFAT", "-type", "SPARSE", "-encryption", "-stdinpass", "-volname", volume.lastPathComponent, image], "test")
        run(["attach", "-quiet", "-stdinpass", image], "test")
        expect(until { Volumes.of(volume) != nil }, "vault shows up as ejectable")
        expect(Volumes.of(URL(fileURLWithPath: "/")) == nil && Volumes.of(a) == nil, "startup disk isn't ejectable")
        func ejectButton(_ v: NSView) -> EjectButton? {
            if let b = v as? EjectButton, b.volume?.path == volume.path { return b }
            return v.subviews.lazy.compactMap { ejectButton($0) }.first
        }
        var shown: [String] = []; let realShow = Operations.show; Operations.show = { shown.append($0 + " " + $1) }
        let sub = volume.appendingPathComponent("sub"); try fm.createDirectory(at: sub, withIntermediateDirectories: true)
        try Data(count: 10).write(to: volume.appendingPathComponent("open.txt"))
        Skin.use("xpdark"); one.side.showsTree = false
        A.go(to: sub); B.go(to: volume); A.go(to: volume); spin(1); shot(one.window!, "eject-places")
        one.side.showsTree = true; spin(1); shot(one.window!, "eject-tree")
        expect(ejectButton(one.side.tree) != nil, "tree has an eject button too"); one.side.showsTree = false; spin()
        let held = try FileHandle(forReadingFrom: volume.appendingPathComponent("open.txt"))
        ejectButton(one.side.view)?.performClick(nil)
        expect(until { !shown.isEmpty } && fm.fileExists(atPath: sub.path) && A.folder.path == volume.path, "file in use: vault stays, says why: \(shown.first ?? "-")")
        try held.close(); shown = []
        one.window!.makeKeyAndOrderFront(nil); ejectButton(one.side.view)?.performClick(nil)
        let home = fm.homeDirectoryForCurrentUser.path
        expect(until { A.folder.path == home && B.folder.path == home } && !fm.fileExists(atPath: volume.path) && shown.isEmpty, "eject button unmounts; both windows go home \(shown)")
        expect(until { Volumes.of(volume) == nil && ejectButton(one.side.view) == nil }, "vault leaves the sidebar")
        A.goBack(nil); spin(); expect(!A.folder.path.hasPrefix(volume.path), "Back doesn't return to the vault")
        run(["attach", "-quiet", "-stdinpass", image], "test"); _ = until { Volumes.of(volume) != nil }
        A.go(to: volume); spin(); one.ejectDisk(nil)
        expect(until { A.folder.path == home } && !fm.fileExists(atPath: volume.path) && until { Operations.running == 0 && A.busy == nil }, "File > Eject ejects the disk you're in")
        Operations.show = realShow; A.go(to: a); spin(1)
        Skin.use("system")
        sel(A, "budget.csv"); PaneController.icons = false; spin()
        expect(A.selection.map(\.name) == ["budget.csv"] && w.firstResponder === A.table, "switching view keeps selection and focus")
        print(failures == 0 ? "All window tests passed" : "\(failures) FAILED"); if fm.fileExists(atPath: volume.path) { run(["detach", "-quiet", volume.path]) }; try? fm.removeItem(at: root); exit(failures == 0 ? 0 : 1)
    }
}
