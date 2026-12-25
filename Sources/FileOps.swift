import Foundation

/// All changes to the disk go through here. Rules:
/// - nothing is ever overwritten in place: a replaced item goes to the Trash
/// - copies are written under a temporary name, then renamed, so a failed copy leaves no half-written file
enum Conflict { case replace, keepBoth, skip, cancel }

struct OpError: LocalizedError {
    let message: String
    init(_ m: String) { message = m }
    var errorDescription: String? { message }
}

struct TransferResult {
    var created: [URL] = []
    var errors: [(url: URL, message: String)] = []
    var cancelled = false
    var skipped = 0
}

enum FileOps {
    private static let fm = FileManager.default

    /// Moves an item to the Trash and returns where it went. Replaceable so tests don't fill the real Trash.
    static var trash: (URL) throws -> URL? = { url in
        var out: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &out)
        return out as URL?
    }

    // MARK: Helpers

    private static func info(_ url: URL) -> stat? {
        var s = stat()
        return lstat(url.path, &s) == 0 ? s : nil
    }

    /// True if anything has this name, including a broken symlink.
    static func exists(_ url: URL) -> Bool { info(url) != nil }

    static func sameItem(_ a: URL, _ b: URL) -> Bool {
        guard let x = info(a), let y = info(b) else { return false }
        return x.st_ino == y.st_ino && x.st_dev == y.st_dev
    }

    static func sameVolume(_ a: URL, _ b: URL) -> Bool {
        guard let x = info(a), let y = info(b) else { return false }
        return x.st_dev == y.st_dev
    }

    /// Is `folder` the item itself, or somewhere inside it? Compares identity, so case and symlinks can't fool it.
    static func isInside(_ folder: URL, item: URL) -> Bool {
        var cur = folder.resolvingSymlinksInPath().standardizedFileURL
        while true {
            if sameItem(cur, item) { return true }
            if cur.path == "/" { return false }
            cur = cur.deletingLastPathComponent()
        }
    }

    static func freeName(for name: String, in dir: URL, isDirectory: Bool) -> URL {
        let ns = name as NSString
        let ext = isDirectory ? "" : ns.pathExtension
        let base = ext.isEmpty ? name : ns.deletingPathExtension
        var n = 1
        while true {
            let stem = n == 1 ? "\(base) copy" : "\(base) copy \(n)"
            let url = dir.appendingPathComponent(ext.isEmpty ? stem : "\(stem).\(ext)")
            if !exists(url) { return url }
            n += 1
        }
    }

    /// rename(2) that refuses to overwrite. Returns errno, or 0.
    private static func renameExclusive(_ from: URL, _ to: URL) -> Int32 {
        if renamex_np(from.path, to.path, UInt32(RENAME_EXCL)) == 0 { return 0 }
        let e = errno
        guard e == ENOTSUP || e == EINVAL else { return e }
        // File system without exclusive rename (some network and FAT drives).
        if exists(to) { return EEXIST }
        return Darwin.rename(from.path, to.path) == 0 ? 0 : errno
    }

    private static func check(_ code: Int32) throws {
        if code != 0 { throw OpError(String(cString: strerror(code))) }
    }

    // MARK: Copy and move

    static func transfer(_ sources: [URL], to dir: URL, move: Bool,
                         progress: (Int, Int) -> Void = { _, _ in },
                         resolve: (_ source: URL, _ existing: URL) -> Conflict) -> TransferResult {
        var result = TransferResult()
        for (i, src) in sources.enumerated() {
            progress(i + 1, sources.count)
            do {
                guard let s = info(src) else { throw OpError("It no longer exists.") }
                let isDir = (s.st_mode & S_IFMT) == S_IFDIR
                if isDir && isInside(dir, item: src) {
                    throw OpError("A folder can't be \(move ? "moved" : "copied") into itself.")
                }
                var target = dir.appendingPathComponent(src.lastPathComponent)
                var replace = false
                if sameItem(src.deletingLastPathComponent().resolvingSymlinksInPath(), dir.resolvingSymlinksInPath()) {
                    if move { result.skipped += 1; continue }      // already there
                    target = freeName(for: src.lastPathComponent, in: dir, isDirectory: isDir)
                } else if exists(target) {
                    switch resolve(src, target) {
                    case .skip: result.skipped += 1; continue
                    case .cancel: result.cancelled = true; return result
                    case .keepBoth: target = freeName(for: src.lastPathComponent, in: dir, isDirectory: isDir)
                    case .replace:
                        if isInside(src.deletingLastPathComponent(), item: target) {
                            throw OpError("It is inside the folder it would replace.")
                        }
                        replace = true
                    }
                }
                try place(src, at: target, move: move, replace: replace)
                result.created.append(target)
            } catch {
                result.errors.append((src, error.localizedDescription))
            }
        }
        return result
    }

    private static func place(_ src: URL, at target: URL, move: Bool, replace: Bool) throws {
        let staged = target.deletingLastPathComponent().appendingPathComponent(".lxplore-\(UUID().uuidString)")
        var copied = true
        if move {
            let e = renameExclusive(src, staged)
            if e == 0 { copied = false } else if e != EXDEV { try check(e) }
        }
        if copied {
            do { try fm.copyItem(at: src, to: staged) }
            catch { try? fm.removeItem(at: staged); throw error }
        }
        do {
            var trashed: URL?
            if replace { trashed = try trash(target) }
            let e = renameExclusive(staged, target)
            if e != 0 {
                if let t = trashed { _ = renameExclusive(t, target) }
                try check(e)
            }
        } catch {
            // Put things back as they were.
            if copied { try? fm.removeItem(at: staged) }
            else if renameExclusive(staged, src) != 0 {
                throw OpError("\(error.localizedDescription) The item is now at \(staged.path).")
            }
            throw error
        }
        if move && copied {
            do { try fm.removeItem(at: src) }
            catch { throw OpError("It was copied, but the original couldn't be removed: \(error.localizedDescription)") }
        }
    }

    // MARK: Delete, rename, new folder

    static func moveToTrash(_ urls: [URL]) -> [(url: URL, message: String)] {
        urls.compactMap { url in
            do { _ = try trash(url); return nil }
            catch { return (url, error.localizedDescription) }
        }
    }

    @discardableResult
    static func rename(_ url: URL, to name: String) throws -> URL {
        if name == url.lastPathComponent { return url }
        guard !name.trimmingCharacters(in: .whitespaces).isEmpty, name != ".", name != ".." else {
            throw OpError("Type a name.")
        }
        guard !name.contains("/") else { throw OpError("A name can't contain “/”.") }
        let target = url.deletingLastPathComponent().appendingPathComponent(name)
        let caseOnly = name.lowercased() == url.lastPathComponent.lowercased() && sameItem(url, target)
        let code = caseOnly ? (Darwin.rename(url.path, target.path) == 0 ? 0 : errno) : renameExclusive(url, target)
        if code == EEXIST { throw OpError("“\(name)” already exists in this folder.") }
        try check(code)
        return target
    }

    static func newFolder(in dir: URL) throws -> URL {
        var url = dir.appendingPathComponent("New Folder"), n = 2
        while exists(url) { url = dir.appendingPathComponent("New Folder \(n)"); n += 1 }
        try fm.createDirectory(at: url, withIntermediateDirectories: false)
        return url
    }

    // MARK: Sizes

    struct Totals { var files = 0, folders = 0; var bytes: Int64 = 0, onDisk: Int64 = 0 }

    /// Adds up everything inside the given items. Symlinks are not followed.
    static func totals(_ urls: [URL], cancelled: () -> Bool = { false }) -> Totals {
        var t = Totals()
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .fileSizeKey, .totalFileAllocatedSizeKey]
        func add(_ u: URL) {
            guard let v = try? u.resourceValues(forKeys: keys) else { return }
            if v.isDirectory == true { t.folders += 1; return }
            t.files += 1
            t.bytes += Int64(v.fileSize ?? 0)
            t.onDisk += Int64(v.totalFileAllocatedSize ?? 0)
        }
        for url in urls {
            add(url)
            guard let s = info(url), (s.st_mode & S_IFMT) == S_IFDIR,
                  let e = fm.enumerator(at: url, includingPropertiesForKeys: Array(keys), options: [],
                                        errorHandler: { _, _ in true }) else { continue }
            for case let u as URL in e {
                if cancelled() { return t }
                add(u)
            }
        }
        return t
    }
}
