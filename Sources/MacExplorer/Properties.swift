import AppKit
import ExplorerCore

/// プロパティ ダイアログ
final class PropertiesWindow: NSObject, NSWindowDelegate {
    private static var open: Set<PropertiesWindow> = []
    private let urls: [URL]
    private let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: true)
    private let sizeLabel = NSTextField(labelWithString: "計算中…"), countLabel = NSTextField(labelWithString: "計算中…")
    private var stop = false
    private var lockBox: NSButton!, hideBox: NSButton!

    static func show(_ u: [URL]) { guard !u.isEmpty else { return }; let p = PropertiesWindow(u); open.insert(p); p.window.center(); p.window.makeKeyAndOrderFront(nil) }

    private init(_ u: [URL]) {
        urls = u
        super.init()
        let items = u.map { FileItem($0, showExtensions: true) }, f = items[0], one = u.count == 1
        window.title = (one ? f.shown : "\(u.count) 個の項目") + " のプロパティ"
        window.isReleasedWhenClosed = false; window.delegate = self
        let icon = NSImageView(image: Icons.icon(path: f.url.path)); icon.widthAnchor.constraint(equalToConstant: 48).isActive = true; icon.heightAnchor.constraint(equalToConstant: 48).isActive = true
        icon.imageScaling = .scaleProportionallyUpOrDown
        var rows: [[NSView]] = []
        func text(_ s: String) -> NSTextField {
            let l = NSTextField(wrappingLabelWithString: s); l.isSelectable = true; l.lineBreakMode = .byCharWrapping
            l.preferredMaxLayoutWidth = 290; l.widthAnchor.constraint(equalToConstant: 290).isActive = true; return l
        }
        func row(_ k: String, _ v: NSView) { let l = NSTextField(labelWithString: k); l.textColor = .secondaryLabelColor; rows.append([l, v]) }
        let title = text(one ? Naming.shownName(f.url.lastPathComponent) : "\(u.count) 個の項目"); title.font = .systemFont(ofSize: 14, weight: .semibold)
        rows.append([icon, title])
        row("種類:", text(Set(items.map(\.kind)).count == 1 ? f.kind : "複数の種類"))
        row("場所:", text(f.url.deletingLastPathComponent().path))
        if one, f.isSymlink, let t = try? FileManager.default.destinationOfSymbolicLink(atPath: f.url.path) { row("リンク先:", text(t)) }
        if one, f.isAlias, let t = try? URL(resolvingAliasFileAt: f.url, options: [.withoutUI, .withoutMounting]) { row("リンク先:", text(t.path)) }
        if one, !f.isFolder, let app = NSWorkspace.shared.urlForApplication(toOpen: f.url) { row("プログラム:", text(Location.name(of: app))) }
        row("サイズ:", sizeLabel); row("内容:", countLabel)
        if one {
            func d(_ x: Date?) -> String { x.map { DateFormatter.localizedString(from: $0, dateStyle: .long, timeStyle: .medium) } ?? "-" }
            row("作成日時:", text(d(f.created))); row("更新日時:", text(d(f.modified)))
            if let a = try? FileManager.default.attributesOfItem(atPath: f.url.path) {
                let m = (a[.posixPermissions] as? NSNumber)?.intValue ?? 0
                let s = (0..<9).map { i in m & (1 << (8 - i)) != 0 ? ["r", "w", "x"][i % 3] : "-" }.joined()
                row("アクセス許可:", text("\(a[.ownerAccountName] as? String ?? "?") : \(a[.groupOwnerAccountName] as? String ?? "?")　\(s) (\(String(m, radix: 8)))"))
            }
        }
        let vals = u.map { try? $0.resourceValues(forKeys: [.isUserImmutableKey, .isHiddenKey]) }
        func check(_ t: String, _ on: Int) -> NSButton {
            let b = NSButton(checkboxWithTitle: t, target: self, action: #selector(attr)); b.allowsMixedState = on > 0 && on < u.count
            b.state = on == 0 ? .off : on == u.count ? .on : .mixed; return b
        }
        lockBox = check("読み取り専用 (ロック)", vals.filter { $0?.isUserImmutable ?? false }.count)
        hideBox = check("隠しファイル", vals.filter { $0?.isHidden ?? false }.count)
        hideBox.isEnabled = !u.contains { $0.lastPathComponent.hasPrefix(".") }
        row("属性:", NSStackView(views: [lockBox, hideBox]))
        let g = NSGridView(views: rows); g.rowSpacing = 9; g.columnSpacing = 12
        g.row(at: 0).yPlacement = .center
        let ok = NSButton(title: "閉じる", target: window, action: #selector(NSWindow.performClose(_:))); ok.keyEquivalent = "\r"
        let s = NSStackView(views: [g, ok]); s.orientation = .vertical; s.alignment = .trailing; s.spacing = 16
        let box = NSView(); s.translatesAutoresizingMaskIntoConstraints = false; box.addSubview(s)
        NSLayoutConstraint.activate([s.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 20), box.trailingAnchor.constraint(equalTo: s.trailingAnchor, constant: 20),
                                     s.topAnchor.constraint(equalTo: box.topAnchor, constant: 18), box.bottomAnchor.constraint(equalTo: s.bottomAnchor, constant: 16)])
        window.contentView = box; window.setContentSize(box.fittingSize)
        measure()
    }
    @objc private func attr(_ b: NSButton) {
        b.allowsMixedState = false
        for u in urls {
            var v = URLResourceValues(), x = u
            if b === lockBox { v.isUserImmutable = b.state == .on } else { v.isHidden = b.state == .on }
            do { try x.setResourceValues(v) } catch { Jobs.error("属性を変更できません", error.localizedDescription); b.state = b.state == .on ? .off : .on; return }
        }
        NotificationCenter.default.post(name: Jobs.finished, object: nil)
    }
    private func measure() {
        DispatchQueue.global(qos: .utility).async {
            var bytes: Int64 = 0, disk: Int64 = 0, files = 0, dirs = 0, last = Date()
            let keys: Set<URLResourceKey> = [.isDirectoryKey, .fileSizeKey, .totalFileAllocatedSizeKey]
            func show(_ end: Bool) {
                let s = "\(Fmt.bytes(bytes)) (\(NumberFormatter.localizedString(from: NSNumber(value: bytes), number: .decimal)) バイト)、ディスク上 \(Fmt.bytes(disk))", c = "ファイル \(files) 個、フォルダー \(dirs) 個"
                DispatchQueue.main.async { self.sizeLabel.stringValue = s + (end ? "" : " …"); self.countLabel.stringValue = c }
            }
            func add(_ u: URL, count: Bool) {
                guard let v = try? u.resourceValues(forKeys: keys) else { return }
                if v.isDirectory ?? false { if count { dirs += 1 } } else { files += 1; bytes += Int64(v.fileSize ?? 0); disk += Int64(v.totalFileAllocatedSize ?? 0) }
            }
            for u in self.urls {
                add(u, count: self.urls.count > 1)
                guard (try? u.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false,
                      let e = FileManager.default.enumerator(at: u, includingPropertiesForKeys: Array(keys), options: [], errorHandler: { _, _ in true }) else { continue }
                for case let x as URL in e {
                    if self.stop { return }
                    autoreleasepool { add(x, count: true) }
                    if Date().timeIntervalSince(last) > 0.3 { last = Date(); show(false) }
                }
            }
            show(true)
        }
    }
    func windowWillClose(_ n: Notification) { stop = true; Self.open.remove(self) }
}
