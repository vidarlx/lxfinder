import AppKit

/// The Properties window. Folder sizes are added up in the background.
final class PropertiesPanel: NSPanel, NSWindowDelegate {
    private static var open: [PropertiesPanel] = []
    private var stop = false
    private var values: [String: NSTextField] = [:]
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ s: Any?) { close() }

    @discardableResult static func show(_ urls: [URL]) -> PropertiesPanel {
        let p = PropertiesPanel(urls); open.append(p); p.center(); p.makeKeyAndOrderFront(nil); return p
    }
    func value(_ label: String) -> String { values[label]?.stringValue ?? "" }

    private init(_ urls: [URL]) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        isReleasedWhenClosed = false; hidesOnDeactivate = false; delegate = self
        let one = urls.count == 1 ? urls[0] : nil
        let name = one.map { $0.path == "/" ? "/" : $0.lastPathComponent } ?? "\(urls.count) items"
        title = "\(name) Properties"

        var rows: [(String, String)] = []
        if let u = one {
            let v = try? u.resourceValues(forKeys: [.localizedTypeDescriptionKey, .creationDateKey, .contentModificationDateKey])
            let a = (try? FileManager.default.attributesOfItem(atPath: u.path)) ?? [:]
            rows = [("Type", v?.localizedTypeDescription ?? "—"), ("Location", u.deletingLastPathComponent().path)]
            if let link = try? FileManager.default.destinationOfSymbolicLink(atPath: u.path) { rows.append(("Points to", link)) }
            rows += [("Size", "Calculating…"), ("Size on disk", "Calculating…")]
            if a[.type] as? FileAttributeType == .typeDirectory { rows.append(("Contains", "Calculating…")) }
            let f = DateFormatter(); f.dateStyle = .long; f.timeStyle = .medium
            rows += [("Created", v?.creationDate.map(f.string) ?? "—"), ("Modified", v?.contentModificationDate.map(f.string) ?? "—")]
            if let mode = (a[.posixPermissions] as? NSNumber)?.intValue {
                let bits = (0..<9).map { mode & (0o400 >> $0) != 0 ? ["r", "w", "x"][$0 % 3] : "-" }.joined()
                rows.append(("Permissions", "\(bits) (\(String(mode & 0o7777, radix: 8)))"))
            }
            rows.append(("Owner", "\(a[.ownerAccountName] as? String ?? "—"), group \(a[.groupOwnerAccountName] as? String ?? "—")"))
        } else {
            rows = [("Location", urls[0].deletingLastPathComponent().path), ("Size", "Calculating…"), ("Size on disk", "Calculating…"), ("Contains", "Calculating…")]
        }

        let icon = NSImageView(image: one.map { NSWorkspace.shared.icon(forFile: $0.path) } ?? NSImage(named: NSImage.multipleDocumentsName) ?? NSImage())
        icon.widthAnchor.constraint(equalToConstant: 32).isActive = true; icon.heightAnchor.constraint(equalToConstant: 32).isActive = true
        func wrapping(_ s: String) -> NSTextField {
            let t = NSTextField(wrappingLabelWithString: s); t.isSelectable = true; t.lineBreakMode = .byCharWrapping; return t
        }
        let heading = wrapping(name); heading.font = .boldSystemFont(ofSize: 14); heading.preferredMaxLayoutWidth = 300
        let top = NSStackView(views: [icon, heading]); top.spacing = 10
        let grid = NSGridView(views: rows.map { label, value in
            let l = NSTextField(labelWithString: label); l.textColor = .secondaryLabelColor
            let t = wrapping(value); t.preferredMaxLayoutWidth = 260; values[label] = t
            return [l, t]
        })
        grid.rowSpacing = 7; grid.columnSpacing = 14; grid.rowAlignment = .firstBaseline
        grid.column(at: 0).xPlacement = .trailing
        let all = NSStackView(views: [top, grid]); all.orientation = .vertical; all.alignment = .leading; all.spacing = 16
        all.edgeInsets = NSEdgeInsets(top: 18, left: 20, bottom: 20, right: 20)
        all.widthAnchor.constraint(equalToConstant: 400).isActive = true
        contentView = all
        setContentSize(all.fittingSize)

        DispatchQueue.global(qos: .utility).async { [weak self] in
            let t = FileOps.totals(urls) { self?.stop ?? true }
            DispatchQueue.main.async {
                guard let self, !self.stop else { return }
                func size(_ n: Int64) -> String {
                    "\(ByteCountFormatter.string(fromByteCount: n, countStyle: .file)) (\(n.formatted()) bytes)"
                }
                self.values["Size"]?.stringValue = size(t.bytes)
                self.values["Size on disk"]?.stringValue = size(t.onDisk)
                let folders = t.folders - (one == nil ? 0 : 1)
                self.values["Contains"]?.stringValue = "\(t.files.formatted()) files, \(folders.formatted()) folders"
            }
        }
    }
    func windowWillClose(_ n: Notification) { stop = true; PropertiesPanel.open.removeAll { $0 === self } }
}
