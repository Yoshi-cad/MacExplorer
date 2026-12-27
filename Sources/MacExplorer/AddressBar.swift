import AppKit
import RenameCore
import ExplorerCore

/// パンくず表示。空白部分のクリックでパスの直接入力に切り替わる。
final class AddressBar: NSView, NSTextFieldDelegate {
    var onNavigate: ((Location) -> Void)?
    var onText: ((String) -> Void)?
    var onEndEditing: (() -> Void)?
    var onDrop: ((NSDraggingInfo, URL, NSDragOperation) -> Bool)?
    private var location: Location = .pc
    private let field = NSTextField()
    private let icon = NSImageView()
    private var parts: [Crumb] = []
    private var more: NSButton?
    private var hiddenCrumbs: [(String, Location)] = []

    override init(frame: NSRect) {
        super.init(frame: frame)
        field.isBordered = false; field.focusRingType = .none; field.drawsBackground = false; field.font = .systemFont(ofSize: 12.5)
        field.delegate = self; field.isHidden = true; field.cell?.isScrollable = true; field.cell?.usesSingleLineMode = true
        field.setAccessibilityLabel(L("アドレス", "Address"))
        addSubview(field); addSubview(icon)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func draw(_ r: NSRect) {
        let p = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 5, yRadius: 5)
        NSColor.textBackgroundColor.setFill(); p.fill()
        (field.isHidden ? NSColor.separatorColor : NSColor.controlAccentColor).setStroke(); p.stroke()
    }

    func show(_ l: Location) {
        location = l; stopEditing()
        switch l {
        case .pc: icon.image = symbol("desktopcomputer")
        case .search: icon.image = symbol("magnifyingglass")
        case .folder(let u): icon.image = Icons.icon(path: u.path)
        }
        needsLayout = true
    }

    private func crumbs() -> [(String, Location)] {
        var out: [(String, Location)] = [("PC", .pc)]
        var base: URL?, query: String?
        switch location {
        case .pc: break
        case .folder(let u): base = u
        case .search(let u, let q): base = u; query = q
        }
        if let u = base {
            let home = FileManager.default.homeDirectoryForCurrentUser.path
            var root = "/"
            if let c = CloudDrives.root(containing: u.path) { root = c }
            else if u.path == home || u.path.hasPrefix(home + "/") { root = home }
            if root == "/", u.pathComponents.count > 2, u.pathComponents[1] == "Volumes" { root = "/Volumes/" + u.pathComponents[2] }
            var chain: [URL] = [], c = u
            while c.path != root && c.path != "/" { chain.append(c); c = c.deletingLastPathComponent() }
            chain.append(URL(fileURLWithPath: root))
            out += chain.reversed().map { (Location.name(of: $0), .folder($0.clean)) }
        }
        if let q = query { out.append((L("“\(q)” の検索結果", "Search results for “\(q)”"), location)) }
        return out
    }

    override func layout() {
        super.layout()
        let h = bounds.height
        icon.frame = NSRect(x: 7, y: (h - 16) / 2, width: 16, height: 16)
        field.frame = NSRect(x: 28, y: (h - 17) / 2, width: bounds.width - 34, height: 17)
        parts.forEach { $0.removeFromSuperview() }; parts = []
        more?.removeFromSuperview(); more = nil
        guard field.isHidden else { return }
        let all = crumbs()
        let made = all.map { c -> Crumb in
            let b = Crumb(c.0, c.1)
            b.onClick = { [weak self] in self?.onNavigate?(c.1) }
            b.onArrow = { [weak self, weak b] in if let b { self?.showChildren(b) } }
            b.onDrop = { [weak self] i, u, o in self?.onDrop?(i, u, o) ?? false }
            return b
        }
        var width = made.reduce(0) { $0 + $1.wanted }, first = 0
        while width > bounds.width - 70 && first < made.count - 1 { width -= made[first].wanted; first += 1 }
        var x: CGFloat = 28
        if first > 0 {
            hiddenCrumbs = Array(all[..<first])
            let b = NSButton(title: "«", target: self, action: #selector(showHidden)); b.isBordered = false
            b.frame = NSRect(x: x, y: 2, width: 20, height: h - 4); addSubview(b); more = b; x += 22
        }
        for b in made[first...] {
            b.frame = NSRect(x: x, y: 2, width: min(b.wanted, max(30, bounds.width - x - 30)), height: h - 4)
            addSubview(b); parts.append(b); x += b.frame.width
        }
    }
    override func setFrameSize(_ s: NSSize) { super.setFrameSize(s); needsLayout = true }

    @objc private func showHidden(_ b: NSButton) {
        let m = NSMenu()
        for c in hiddenCrumbs.reversed() { m.add(c.0) { self.onNavigate?(c.1) } }
        m.popUp(positioning: nil, at: NSPoint(x: 0, y: b.bounds.maxY + 4), in: b)
    }
    private func showChildren(_ b: Crumb) {
        let m = NSMenu()
        switch b.location {
        case .pc:
            for u in [FileManager.default.homeDirectoryForCurrentUser] + CloudDrives.all().map(\.url) + Lister.volumes() { m.add(Location.name(of: u)) { self.onNavigate?(.folder(u.clean)) }.image = small(u) }
        case .folder(let u):
            let l = ((try? Lister.list(u, hidden: Prefs.showHidden, ext: true)) ?? []).filter(\.isFolder).sorted(by: .name, ascending: true)
            for i in l.prefix(300) { m.add(i.shown) { self.onNavigate?(.folder(i.url.clean)) }.image = small(i.url) }
            if l.isEmpty { m.add(L("(サブフォルダーなし)", "(No subfolders)"), enabled: false) {} }
        case .search: return
        }
        m.popUp(positioning: nil, at: NSPoint(x: b.bounds.maxX - 16, y: b.bounds.maxY + 4), in: b)
    }
    private func small(_ u: URL) -> NSImage { let i = Icons.icon(path: u.path).copy() as! NSImage; i.size = NSSize(width: 16, height: 16); return i }

    // MARK: 直接入力

    override func mouseDown(with e: NSEvent) { beginEditing() }
    /// 右クリック: 入力に切り替えなくてもアドレスをコピーできる
    override func menu(for e: NSEvent) -> NSMenu? {
        let m = NSMenu()
        m.add(L("アドレスのコピー", "Copy Address"), symbol: "doc.on.doc", enabled: path != nil) { [weak self] in if let p = self?.path { FileClipboard.copyText(p) } }
        m.add(L("アドレスの編集", "Edit Address"), symbol: "pencil") { [weak self] in self?.beginEditing() }
        return m
    }
    private var path: String? {
        switch location {
        case .pc: return nil
        case .folder(let u), .search(let u, _): return u.path
        }
    }
    override func resetCursorRects() { if field.isHidden { addCursorRect(NSRect(x: (parts.last?.frame.maxX ?? 28), y: 0, width: bounds.width, height: bounds.height), cursor: .iBeam) } }
    var isEditing: Bool { !field.isHidden }
    func beginEditing() {
        if isEditing, let t = field.currentEditor() { t.selectAll(nil); return }
        field.stringValue = path ?? "PC"
        field.isHidden = false; needsLayout = true; needsDisplay = true
        // selectText だけでフォーカスも移る。先に makeFirstResponder すると編集がいったん終わり、入力欄が閉じてしまう
        field.selectText(nil)
    }
    private func stopEditing() {
        guard !field.isHidden else { return }
        field.isHidden = true; needsLayout = true; needsDisplay = true
    }
    func control(_ c: NSControl, textView: NSTextView, doCommandBy s: Selector) -> Bool {
        if s == #selector(cancelOperation(_:)) { stopEditing(); onEndEditing?(); return true }
        if s == #selector(insertNewline(_:)) { let t = field.stringValue; stopEditing(); onEndEditing?(); onText?(t); return true }
        return false
    }
    func controlTextDidEndEditing(_ n: Notification) { stopEditing() }
    /// フォルダー名の入力補完(Tab)
    func control(_ c: NSControl, textView: NSTextView, completions w: [String], forPartialWordRange r: NSRange, indexOfSelectedItem i: UnsafeMutablePointer<Int>) -> [String] {
        let s = textView.string as NSString
        let head = s.substring(to: r.location)
        let path = (head as NSString).expandingTildeInPath, part = s.substring(with: r)
        guard head.hasSuffix("/"), let names = try? FileManager.default.contentsOfDirectory(atPath: path.isEmpty ? "/" : path) else { return [] }
        return names.filter { $0.lowercased().hasPrefix(part.lowercased()) && !$0.hasPrefix(".") }.sorted()
    }
}

final class Crumb: NSView {
    let location: Location, title: String
    var onClick: (() -> Void)?, onArrow: (() -> Void)?
    var onDrop: ((NSDraggingInfo, URL, NSDragOperation) -> Bool)?
    private var hover = false { didSet { needsDisplay = true } }
    private static let font = NSFont.systemFont(ofSize: 12.5)
    var wanted: CGFloat { ceil((title as NSString).size(withAttributes: [.font: Self.font]).width) + 28 }
    private var hasArrow: Bool { if case .search = location { return false }; return true }
    init(_ t: String, _ l: Location) {
        title = t; location = l
        super.init(frame: .zero)
        registerForDraggedTypes(DropRules.types)
        setAccessibilityElement(true); setAccessibilityRole(.button); setAccessibilityLabel(t)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func accessibilityPerformPress() -> Bool { onClick?(); return true }
    override var isFlipped: Bool { true }
    override func updateTrackingAreas() {
        super.updateTrackingAreas(); trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with e: NSEvent) { hover = true }
    override func mouseExited(with e: NSEvent) { hover = false }
    override func mouseDown(with e: NSEvent) {
        let x = convert(e.locationInWindow, from: nil).x
        if hasArrow && x > bounds.width - 18 { onArrow?() } else { onClick?() }
    }
    override func draw(_ r: NSRect) {
        if hover { NSColor.controlAccentColor.withAlphaComponent(0.14).setFill(); NSBezierPath(roundedRect: bounds, xRadius: 3, yRadius: 3).fill() }
        let p = NSMutableParagraphStyle(); p.lineBreakMode = .byTruncatingTail
        let s = title as NSString, a: [NSAttributedString.Key: Any] = [.font: Self.font, .foregroundColor: NSColor.labelColor, .paragraphStyle: p]
        let h = s.size(withAttributes: a).height
        s.draw(in: NSRect(x: 5, y: (bounds.height - h) / 2, width: bounds.width - 24, height: h), withAttributes: a)
        guard hasArrow else { return }
        let c = NSBezierPath(); let x = bounds.width - 11, y = bounds.midY
        c.move(to: NSPoint(x: x, y: y - 3.5)); c.line(to: NSPoint(x: x + 3.5, y: y)); c.line(to: NSPoint(x: x, y: y + 3.5))
        NSColor.secondaryLabelColor.setStroke(); c.lineWidth = 1.2; c.stroke()
    }
    override func draggingEntered(_ i: NSDraggingInfo) -> NSDragOperation { draggingUpdated(i) }
    override func draggingUpdated(_ i: NSDraggingInfo) -> NSDragOperation { hover = true; return location.folder.map { DropRules.operation(i, to: $0) } ?? [] }
    override func draggingExited(_ i: NSDraggingInfo?) { hover = false }
    override func performDragOperation(_ i: NSDraggingInfo) -> Bool { hover = false; guard let u = location.folder else { return false }; return onDrop?(i, u, DropRules.operation(i, to: u)) ?? false }
}
