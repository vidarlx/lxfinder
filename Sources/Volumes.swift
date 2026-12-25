import AppKit

/// Disks, disk images and vaults that can be ejected.
enum Volumes {
    /// Kept up to date by the sidebar, so menus never have to ask a sleeping disk.
    private(set) static var ejectable: [URL] = []
    private static var ejecting: Set<String> = []

    /// Everything except the startup disk and partitions of built-in disks. Vaults and network disks don't say whether they're built in.
    static func refresh(_ mounted: [URL]) {
        ejectable = mounted.filter {
            let v = try? $0.resourceValues(forKeys: [.volumeIsInternalKey, .volumeIsRootFileSystemKey])
            return $0.path != "/" && v?.volumeIsRootFileSystem != true && v?.volumeIsInternal != true
        }
    }
    static func holds(_ volume: URL, _ u: URL) -> Bool { u.path == volume.path || u.path.hasPrefix(volume.path + "/") }
    /// The ejectable disk a folder is on.
    static func of(_ u: URL) -> URL? { ejectable.filter { holds($0, u) }.max { $0.path.count < $1.path.count } }

    /// Never forces: if a file on the disk is in use, the disk stays and `done` gets the reason.
    @discardableResult static func eject(_ volume: URL, done: @escaping (String?) -> Void) -> Bool {
        guard ejecting.insert(volume.path).inserted else { return false }
        Operations.afterFiles({ finished in
            FileManager.default.unmountVolume(at: volume, options: [.allPartitionsAndEjectDisk, .withoutUI]) { finished($0) }
        }) { (error: Error?) in
            ejecting.remove(volume.path)
            done(error.map(reason))
        }
        return true
    }
    private static func reason(_ e: Error) -> String {
        let e = e as NSError
        if let pid = e.userInfo[NSFileManagerUnmountDissentingProcessIdentifierErrorKey] as? Int,
           let name = NSRunningApplication(processIdentifier: pid_t(pid))?.localizedName {
            return "“\(name)” is using it. Close its files from this disk and try again."
        }
        return e.localizedDescription + "\nClose any files or apps that use this disk and try again."
    }
}
