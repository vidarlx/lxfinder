import Foundation

@main struct OpsTests {
    static var failures = 0
    static func expect(_ ok: Bool, _ what: String) {
        print(ok ? "  ok    \(what)" : "  FAIL  \(what)"); if !ok { failures += 1 }
    }
    static func main() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("panes-ops-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        let a = root.appendingPathComponent("a"), b = root.appendingPathComponent("b"), bin = root.appendingPathComponent("bin")
        for d in [a, b, bin] { try fm.createDirectory(at: d, withIntermediateDirectories: true) }
        FileOps.trash = { u in
            let t = bin.appendingPathComponent(UUID().uuidString + "-" + u.lastPathComponent)
            try fm.moveItem(at: u, to: t); return t
        }
        func write(_ u: URL, _ s: String) { try! s.write(to: u, atomically: false, encoding: .utf8) }
        func read(_ u: URL) -> String? { try? String(contentsOf: u, encoding: .utf8) }
        func names(_ u: URL) -> [String] { try! fm.contentsOfDirectory(atPath: u.path).sorted() }
        let never: (URL, URL) -> Conflict = { _, _ in expect(false, "unexpected conflict"); return .cancel }

        let f = a.appendingPathComponent("f.txt"); write(f, "one")
        var r = FileOps.transfer([f], to: b, move: false, resolve: never)
        expect(r.errors.isEmpty && read(b.appendingPathComponent("f.txt")) == "one" && read(f) == "one", "copy keeps original")
        r = FileOps.transfer([f], to: a, move: false, resolve: never)
        expect(names(a) == ["f copy.txt", "f.txt"], "copy in same folder makes 'copy'")
        r = FileOps.transfer([f], to: a, move: true, resolve: never)
        expect(read(f) == "one" && r.skipped == 1, "move to same folder does nothing")

        write(f, "two")
        r = FileOps.transfer([f], to: b, move: false) { _, _ in .skip }
        expect(read(b.appendingPathComponent("f.txt")) == "one", "skip leaves existing alone")
        r = FileOps.transfer([f], to: b, move: false) { _, _ in .keepBoth }
        expect(read(b.appendingPathComponent("f copy.txt")) == "two", "keep both")
        r = FileOps.transfer([f], to: b, move: true) { _, _ in .replace }
        expect(read(b.appendingPathComponent("f.txt")) == "two" && !FileOps.exists(f), "move with replace")
        expect(names(bin).count == 1 && read(bin.appendingPathComponent(names(bin)[0])) == "one", "replaced file went to the Trash")

        // Failed trash during replace must leave both sides untouched.
        write(f, "three"); let good = FileOps.trash
        FileOps.trash = { _ in throw OpError("no trash here") }
        for move in [true, false] {
            r = FileOps.transfer([f], to: b, move: move) { _, _ in .replace }
            expect(r.errors.count == 1 && read(f) == "three" && read(b.appendingPathComponent("f.txt")) == "two"
                   && !names(b).contains { $0.hasPrefix(".lxplore") }, "failed replace changes nothing (move: \(move))")
        }
        FileOps.trash = good

        let d = a.appendingPathComponent("dir"), sub = d.appendingPathComponent("sub")
        try fm.createDirectory(at: sub, withIntermediateDirectories: true); write(sub.appendingPathComponent("x"), "12345")
        let link = root.appendingPathComponent("link"); try fm.createSymbolicLink(at: link, withDestinationURL: sub)
        for dest in [d, sub, link, a.appendingPathComponent("DIR/sub")] {
            r = FileOps.transfer([d], to: dest, move: true, resolve: never)
            expect(r.errors.count == 1 && FileOps.exists(sub), "folder refused into itself via \(dest.lastPathComponent)")
        }
        let t = FileOps.totals([d])
        expect(t.files == 1 && t.folders == 2 && t.bytes == 5, "folder totals")
        r = FileOps.transfer([d], to: b, move: true, resolve: never)
        expect(read(b.appendingPathComponent("dir/sub/x")) == "12345" && !FileOps.exists(d), "move folder")

        // a/n/n moved up onto a/n: replacing would destroy the source's own parent.
        let inner = a.appendingPathComponent("n/n"); try fm.createDirectory(at: inner, withIntermediateDirectories: true)
        r = FileOps.transfer([inner], to: a, move: true) { _, _ in .replace }
        expect(r.errors.count == 1 && FileOps.exists(inner), "won't replace the folder holding the source")

        let broken = a.appendingPathComponent("broken"); try fm.createSymbolicLink(atPath: broken.path, withDestinationPath: "/nope")
        r = FileOps.transfer([broken], to: b, move: false, resolve: never)
        expect((try? fm.destinationOfSymbolicLink(atPath: b.appendingPathComponent("broken").path)) == "/nope", "symlink copied as a link")

        r = FileOps.transfer([a.appendingPathComponent("gone"), f], to: b, move: false) { _, _ in .keepBoth }
        expect(r.errors.count == 1 && r.created.count == 1, "one failure doesn't stop the rest")

        let up = try FileOps.rename(f, to: "F.txt")
        expect(names(a).contains("F.txt"), "case-only rename")
        write(a.appendingPathComponent("g.txt"), "g")
        for bad in ["g.txt", "", " ", "x/y", ".."] {
            expect((try? FileOps.rename(up, to: bad)) == nil, "rename to '\(bad)' refused")
        }
        expect(read(a.appendingPathComponent("g.txt")) == "g", "rename never overwrites")
        _ = try FileOps.newFolder(in: b); let second = try FileOps.newFolder(in: b)
        expect(second.lastPathComponent == "New Folder 2", "new folder picks a free name")
        expect(FileOps.moveToTrash([second]).isEmpty && !FileOps.exists(second), "delete goes to the Trash")

        // Optional second volume, for cross-disk moves.
        if let v = ProcessInfo.processInfo.environment["OTHER_VOLUME"] {
            let vol = URL(fileURLWithPath: v); let big = b.appendingPathComponent("dir")
            r = FileOps.transfer([big], to: vol, move: true, resolve: never)
            expect(r.errors.isEmpty && read(vol.appendingPathComponent("dir/sub/x")) == "12345" && !FileOps.exists(big), "move across disks")
            let huge = a.appendingPathComponent("huge"); fm.createFile(atPath: huge.path, contents: Data((0..<20_000_000).map { UInt8(truncatingIfNeeded: $0) }))
            r = FileOps.transfer([huge], to: vol, move: true, resolve: never)
            expect(r.errors.count == 1 && FileOps.exists(huge) && !names(vol).contains { $0.hasPrefix(".lxplore") || $0 == "huge" }, "full disk: original kept, no leftovers")
        }
        print(failures == 0 ? "All file tests passed" : "\(failures) FAILED"); exit(failures == 0 ? 0 : 1)
    }
}
