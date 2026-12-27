import AppKit
import RenameCore
import ExplorerCore

/// 「PC」: よく使うフォルダーと、空き容量バー付きのドライブ一覧
final class PCView: NSScrollView {
    var onOpen: ((URL, Bool) -> Void)?
    var onMenu: ((URL) -> NSMenu)?
    var onDrop: ((NSDraggingInfo, URL, NSDragOperation) -> Bool)?
    private let body = Body()
    private(set) var tiles: [DriveTile] = []
    private var heads: [(NSTextField, [DriveTile])] = []
    var selectedURL: URL? { tiles.first { $0.selected }?.url }
    var onSelect: (() -> Void)?

    final class Body: NSView {
        weak var pc: PCView?
        override var isFlipped: Bool { true }
        override var acceptsFirstResponder: Bool { true }
        override func mouseDown(with e: NSEvent) { pc?.select(nil); window?.makeFirstResponder(self) }
        override func keyDown(with e: NSEvent) { if !(pc?.key(e) ?? false) { super.keyDown(with: e) } }
    }
    override init(frame: NSRect) {
        super.init(frame: frame)
        body.pc = self; documentView = body; hasVerticalScroller = true; autohidesScrollers = true; backgroundColor = .textBackgroundColor
        for n in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification, NSWorkspace.didRenameVolumeNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(reload), name: n, object: nil)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(reload), name: CloudDrives.changed, object: nil)
    }
    required init?(coder: NSCoder) { fatalError() }
    var focusView: NSView { body }

    @objc func reload() {
        let keep = selectedURL
        body.subviews.forEach { $0.removeFromSuperview() }; tiles = []; heads = []
        let home = FileManager.default.homeDirectoryForCurrentUser
        let folders = ["Desktop", "Documents", "Downloads", "Pictures", "Music", "Movies"].map { home.appendingPathComponent($0) }.filter { Naming.exists($0) }
        func section(_ t: String, _ u: [URL], _ drive: Bool) {
            let l = NSTextField(labelWithString: "\(t) (\(u.count))"); l.font = .systemFont(ofSize: 13, weight: .semibold); l.textColor = .secondaryLabelColor
            body.addSubview(l)
            let ts = u.map { u -> DriveTile in let t = DriveTile(u, drive: drive); t.pc = self; t.selected = u == keep; body.addSubview(t); return t }
            heads.append((l, ts)); tiles += ts
        }
        section(L("フォルダー", "Folders"), folders, false)
        let cloud = CloudDrives.all().map(\.url.clean)
        if !cloud.isEmpty { section(L("クラウド ドライブ", "Cloud Drives"), cloud, false) }
        section(L("デバイスとドライブ", "Devices and Drives"), Lister.volumes(), true)
        tile()
    }
    override func tile() {
        super.tile()
        let w = contentView.bounds.width, tw: CGFloat = 250, th: CGFloat = 66
        let cols = max(1, Int((w - 24) / (tw + 8)))
        var y: CGFloat = 14
        for (l, ts) in heads {
            l.frame = NSRect(x: 16, y: y, width: max(0, w - 32), height: 20); y += 28
            for (i, t) in ts.enumerated() { t.frame = NSRect(x: 16 + CGFloat(i % cols) * (tw + 8), y: y + CGFloat(i / cols) * (th + 6), width: tw, height: th) }
            y += CGFloat((ts.count + cols - 1) / cols) * (th + 6) + 14
        }
        body.frame = NSRect(x: 0, y: 0, width: w, height: max(y, contentView.bounds.height))
    }
    func select(_ t: DriveTile?) { tiles.forEach { $0.selected = $0 === t }; onSelect?() }
    fileprivate func key(_ e: NSEvent) -> Bool {
        guard !tiles.isEmpty else { return false }
        let i = tiles.firstIndex { $0.selected }
        let cols = max(1, Int((contentView.bounds.width - 24) / 258))
        var n: Int
        switch e.keyCode {
        case 123: n = (i ?? 1) - 1
        case 124: n = (i ?? -1) + 1
        case 125: n = i.map { $0 + cols } ?? 0
        case 126: n = i.map { $0 - cols } ?? 0
        case 36, 76: if let i { onOpen?(tiles[i].url, false) }; return true
        default: return false
        }
        n = min(max(0, n), tiles.count - 1)
        select(tiles[n]); tiles[n].scrollToVisible(tiles[n].bounds)
        return true
    }
}

final class DriveTile: NSView {
    let url: URL
    weak var pc: PCView?
    var selected = false { didSet { needsDisplay = true } }
    private var hover = false { didSet { needsDisplay = true } }
    private let drive: Bool, name: String, total: Int64, free: Int64
    init(_ u: URL, drive: Bool) {
        url = u; self.drive = drive; name = Location.name(of: u)
        let v = drive ? try? u.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey]) : nil
        total = Int64(v?.volumeTotalCapacity ?? 0)
        let imp = v?.volumeAvailableCapacityForImportantUsage ?? 0
        free = imp > 0 ? imp : Int64(v?.volumeAvailableCapacity ?? 0)
        super.init(frame: .zero)
        registerForDraggedTypes(DropRules.types)
        setAccessibilityElement(true); setAccessibilityRole(.button); setAccessibilityLabel(name)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func accessibilityPerformPress() -> Bool { pc?.onOpen?(url, false); return true }
    override func updateTrackingAreas() {
        super.updateTrackingAreas(); trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with e: NSEvent) { hover = true }
    override func mouseExited(with e: NSEvent) { hover = false }
    override func mouseDown(with e: NSEvent) {
        pc?.select(self); if let f = pc?.focusView { window?.makeFirstResponder(f) }
        if e.clickCount == 2 { pc?.onOpen?(url, false) }
    }
    override func otherMouseDown(with e: NSEvent) { pc?.onOpen?(url, true) }
    override func menu(for e: NSEvent) -> NSMenu? { pc?.select(self); return pc?.onMenu?(url) }
    override func draw(_ r: NSRect) {
        if selected || hover {
            NSColor.controlAccentColor.withAlphaComponent(selected ? 0.24 : 0.08).setFill(); NSBezierPath(roundedRect: bounds, xRadius: 5, yRadius: 5).fill()
        }
        Icons.icon(path: url.path).draw(in: NSRect(x: 8, y: 10, width: 46, height: 46), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        let p = NSMutableParagraphStyle(); p.lineBreakMode = .byTruncatingTail
        let a: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12.5), .foregroundColor: NSColor.labelColor, .paragraphStyle: p]
        let w = bounds.width - 70
        guard drive && total > 0 else { (name as NSString).draw(in: NSRect(x: 62, y: 25, width: w, height: 17), withAttributes: a); return }
        (name as NSString).draw(in: NSRect(x: 62, y: 8, width: w, height: 17), withAttributes: a)
        let bar = NSRect(x: 62, y: 28, width: w, height: 12), used = CGFloat(total - free) / CGFloat(total)
        NSColor.quaternaryLabelColor.setFill(); bar.fill()
        (used > 0.9 ? NSColor.systemRed : NSColor.systemBlue).setFill(); NSRect(x: bar.minX, y: bar.minY, width: bar.width * min(1, max(0, used)), height: 12).fill()
        (L("空き領域 \(Fmt.bytes(free)) / \(Fmt.bytes(total))", "\(Fmt.bytes(free)) free of \(Fmt.bytes(total))") as NSString).draw(in: NSRect(x: 62, y: 43, width: w, height: 15),
            withAttributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: p])
    }
    override func draggingEntered(_ i: NSDraggingInfo) -> NSDragOperation { hover = true; return DropRules.operation(i, to: url) }
    override func draggingUpdated(_ i: NSDraggingInfo) -> NSDragOperation { DropRules.operation(i, to: url) }
    override func draggingExited(_ i: NSDraggingInfo?) { hover = false }
    override func performDragOperation(_ i: NSDraggingInfo) -> Bool { hover = false; return pc?.onDrop?(i, url, DropRules.operation(i, to: url)) ?? false }
}
