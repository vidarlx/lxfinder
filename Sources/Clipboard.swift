import AppKit

extension Notification.Name { static let cutChanged = Notification.Name("lxploreCutChanged") }

/// File clipboard. Uses the normal system clipboard, so copying to and from Finder works too.
enum Clipboard {
    static var board = NSPasteboard.general
    private static var cut: Set<String> = []
    private static var cutStamp = -1

    static func write(_ urls: [URL], cut isCut: Bool) {
        board.clearContents()
        board.writeObjects(urls as [NSURL])
        cut = isCut ? Set(urls.map(\.path)) : []
        cutStamp = board.changeCount
        NotificationCenter.default.post(name: .cutChanged, object: nil)
    }
    static var files: [URL] {
        (board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL])?
            .map { URL(fileURLWithPath: $0.path) } ?? []
    }
    static var stamp: Int { board.changeCount }
    static var isCut: Bool { !cut.isEmpty && cutStamp == board.changeCount }
    static func isCut(_ url: URL) -> Bool { isCut && cut.contains(url.path) }
    /// After a cut has been pasted, so it can't be pasted twice.
    static func finishCut(stamp: Int) {
        guard stamp == board.changeCount else { return }
        board.clearContents(); cut = []
        NotificationCenter.default.post(name: .cutChanged, object: nil)
    }
}
