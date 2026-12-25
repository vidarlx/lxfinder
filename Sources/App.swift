import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    @objc func pickSkin(_ m: NSMenuItem) { Skin.use(Skin.all[m.tag].id) }
    func validateMenuItem(_ m: NSMenuItem) -> Bool {
        if m.action == #selector(pickSkin) { m.state = Skin.all[m.tag].id == Skin.current.id ? .on : .off }
        return true
    }
    func applicationDidFinishLaunching(_ n: Notification) {
        // Set directly as well, because the Dock can hold on to an old cached icon.
        if let u = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"), let i = NSImage(contentsOf: u) { NSApp.applicationIconImage = i }
        Skin.applyAppearance()
        NSApp.mainMenu = AppDelegate.menu()
        newWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    @objc func newWindow(_ s: Any?) {
        if let c = (NSApp.keyWindow ?? NSApp.mainWindow)?.windowController as? BrowserWindowController { c.newWindowHere(nil); return }
        let home = FileManager.default.homeDirectoryForCurrentUser
        let saved = (UserDefaults.standard.stringArray(forKey: "folders") ?? []).map { path -> URL in
            FileManager.default.fileExists(atPath: path) ? URL(fileURLWithPath: path) : home
        }
        BrowserWindowController(left: saved.first ?? home, right: saved.count > 1 ? saved[1] : home).showWindow(nil)
    }
    func applicationShouldHandleReopen(_ a: NSApplication, hasVisibleWindows v: Bool) -> Bool { if !v { newWindow(nil) }; return true }
    func applicationDockMenu(_ a: NSApplication) -> NSMenu? {
        let m = NSMenu(); m.addItem(withTitle: "New Window", action: #selector(newWindow), keyEquivalent: "").target = self; return m
    }
    func applicationShouldTerminate(_ a: NSApplication) -> NSApplication.TerminateReply {
        guard Operations.running > 0 else { return .terminateNow }
        let q = NSAlert(); q.messageText = "Files are still being copied or moved."
        q.informativeText = "Quitting now stops partway through."
        q.addButton(withTitle: "Keep Going"); q.addButton(withTitle: "Quit Anyway")
        return q.runModal() == .alertFirstButtonReturn ? .terminateCancel : .terminateNow
    }

    static func menu() -> NSMenu {
        let main = NSMenu()
        func add(_ title: String, _ items: [(String, Selector, String, NSEvent.ModifierFlags)?]) {
            let m = NSMenu(title: title)
            for i in items {
                guard let (t, a, k, f) = i else { m.addItem(.separator()); continue }
                m.addItem(withTitle: t, action: a, keyEquivalent: k).keyEquivalentModifierMask = f
            }
            let top = NSMenuItem(); top.submenu = m; main.addItem(top)
        }
        typealias P = PaneController
        add("lxplore", [("About lxplore", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), "", .command), nil,
                      ("Hide lxplore", #selector(NSApplication.hide(_:)), "h", .command),
                      ("Quit lxplore", #selector(NSApplication.terminate(_:)), "q", .command)])
        add("File", [("New Window", #selector(AppDelegate.newWindow), "n", .command),
                     ("New Folder", #selector(P.newFolder), "n", [.command, .shift]), nil,
                     ("Open", #selector(P.openSelection), "o", .command),
                     ("Rename", #selector(P.renameSelection), "r", .command),
                     ("Delete", #selector(P.deleteSelection), "", .command),
                     ("Properties", #selector(P.showProperties), "i", .command), nil,
                     ("Eject", #selector(BrowserWindowController.ejectDisk), "e", .command),
                     ("Close Window", #selector(NSWindow.performClose(_:)), "w", .command)])
        add("Edit", [("Cut", #selector(NSText.cut(_:)), "x", .command), ("Copy", #selector(NSText.copy(_:)), "c", .command),
                     ("Paste", #selector(NSText.paste(_:)), "v", .command), ("Select All", #selector(NSText.selectAll(_:)), "a", .command)])
        add("View", [("Icons", #selector(P.showIcons), "1", .command), ("List", #selector(P.showList), "2", .command), nil,
                     ("Sort by Name", #selector(P.sortBy), "", .command), ("Sort by Size", #selector(P.sortBy), "", .command),
                     ("Sort by Type", #selector(P.sortBy), "", .command), ("Sort by Date Modified", #selector(P.sortBy), "", .command), nil,
                     ("Folder Tree", #selector(BrowserWindowController.toggleTree), "t", .command),
                     ("Two Panes", #selector(BrowserWindowController.toggleSecondPane), "d", .command),
                     ("Show Hidden Files", #selector(P.toggleHidden), ".", [.command, .shift]),
                     ("Refresh", #selector(P.refresh), "", .command)])
        for (n, m) in main.items.last!.submenu!.items.filter({ $0.action == #selector(P.sortBy) }).enumerated() { m.tag = n }
        let skins = NSMenu(title: "Skin")
        for (n, s) in Skin.all.enumerated() { skins.addItem(withTitle: s.name, action: #selector(AppDelegate.pickSkin), keyEquivalent: "").tag = n }
        let skinItem = NSMenuItem(title: "Skin", action: nil, keyEquivalent: ""); skinItem.submenu = skins
        main.items.last!.submenu!.addItem(.separator()); main.items.last!.submenu!.addItem(skinItem)
        add("Go", [("Back", #selector(P.goBack), "[", .command), ("Forward", #selector(P.goForward), "]", .command),
                   ("Up", #selector(P.goUp), "", .command), ("Edit Path", #selector(P.editPath), "l", .command)])
        add("Window", [("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m", .command)])
        NSApp.windowsMenu = main.items.last?.submenu
        return main
    }
}
