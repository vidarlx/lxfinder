import AppKit

/// Runs copies, moves and deletes one at a time in the background and shows any questions or errors.
enum Operations {
    private static let queue = DispatchQueue(label: "lxplore.operations", qos: .userInitiated)
    private(set) static var running = 0

    /// Asks what to do about a name that already exists. Replaceable for tests. Returns (choice, apply to all).
    static var ask: (URL, URL) -> (Conflict, Bool) = { src, existing in
        let alert = NSAlert()
        alert.messageText = "“\(existing.lastPathComponent)” already exists in “\(existing.deletingLastPathComponent().lastPathComponent)”."
        alert.informativeText = "If you replace it, the existing item is moved to the Trash. Folders are replaced, not merged."
        for t in ["Keep Both", "Replace", "Skip", "Cancel"] { alert.addButton(withTitle: t) }
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = "Do this for all conflicts"
        let i = alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        let choices: [Conflict] = [.keepBoth, .replace, .skip, .cancel]
        return (choices.indices.contains(i) ? choices[i] : .cancel, alert.suppressionButton?.state == .on)
    }

    static func transfer(_ urls: [URL], to dir: URL, move: Bool,
                         status: @escaping (String?) -> Void, done: @escaping (TransferResult) -> Void) {
        running += 1
        queue.async {
            var forAll: Conflict?
            let result = FileOps.transfer(urls, to: dir, move: move, progress: { i, n in
                DispatchQueue.main.async { status("\(move ? "Moving" : "Copying") \(i) of \(n)…") }
            }, resolve: { src, existing in
                if let c = forAll { return c }
                let (choice, all) = DispatchQueue.main.sync { ask(src, existing) }
                if all { forAll = choice }
                return choice
            })
            DispatchQueue.main.async {
                running -= 1; status(nil); done(result)
                report(result.errors, verb: move ? "move" : "copy")
            }
        }
    }

    static func trash(_ urls: [URL], done: @escaping () -> Void) {
        running += 1
        queue.async {
            let errors = FileOps.moveToTrash(urls)
            DispatchQueue.main.async { running -= 1; done(); report(errors, verb: "delete") }
        }
    }

    /// Starts something that finishes by itself, once the copies and deletes already asked for are done.
    static func afterFiles<T>(_ start: @escaping (@escaping (T) -> Void) -> Void, done: @escaping (T) -> Void) {
        running += 1
        queue.async {
            let wait = DispatchSemaphore(value: 0)
            start { r in DispatchQueue.main.async { running -= 1; done(r) }; wait.signal() }
            wait.wait()
        }
    }

    static func report(_ errors: [(url: URL, message: String)], verb: String) {
        guard let first = errors.first else { return }
        let lines = errors.prefix(8).map { "\($0.url.lastPathComponent): \($0.message)" }
        show(errors.count == 1 ? "Couldn't \(verb) “\(first.url.lastPathComponent)”." : "Couldn't \(verb) \(errors.count) items.",
             errors.count == 1 ? first.message : (lines + (errors.count > 8 ? ["…"] : [])).joined(separator: "\n"))
    }

    /// Replaceable for tests.
    static var show: (String, String) -> Void = { title, text in
        let a = NSAlert(); a.alertStyle = .warning; a.messageText = title; a.informativeText = text; a.runModal()
    }
}
