import AppKit
import UniformTypeIdentifiers

/// Real file icons are read in the background: asking a sleeping disk for one can take many seconds.
enum Icons {
    private static let cache: NSCache<NSString, NSImage> = { let c = NSCache<NSString, NSImage>(); c.countLimit = 3000; return c }()
    private static let queue: OperationQueue = { let q = OperationQueue(); q.maxConcurrentOperationCount = 4; q.qualityOfService = .userInitiated; return q }()

    /// Shows a standard icon at once, then the real one when it arrives (unless the view has moved on to another file).
    static func set(_ view: NSImageView, path: String, isFolder: Bool, stamp: Date = .distantPast) {
        let key = "\(path)|\(stamp.timeIntervalSince1970)"
        view.identifier = .init(key)
        if let i = cache.object(forKey: key as NSString) { view.image = i; return }
        let type = isFolder ? UTType.folder : UTType(filenameExtension: (path as NSString).pathExtension) ?? .data
        view.image = NSWorkspace.shared.icon(for: type)
        queue.addOperation { [weak view] in
            let icon = NSWorkspace.shared.icon(forFile: path)
            DispatchQueue.main.async {
                cache.setObject(icon, forKey: key as NSString)
                if let view, view.identifier?.rawValue == key { view.image = icon }
            }
        }
    }
}
