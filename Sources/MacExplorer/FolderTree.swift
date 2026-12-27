import AppKit
import RenameCore
import ExplorerCore

extension CloudDrives { static let changed = Notification.Name("MXCloudChanged") }

/// 左側のナビゲーション ウィンドウ(クイック アクセス／PC／ごみ箱)
final class FolderTree: NSViewController, NSOutlineViewDataSource, NSOutlineViewDelegate {
    final class Node {
        enum Kind { case quick, pc, folder, trash }
        let kind: Kind, url: URL?, title: String
        weak var parent: Node?
        var children: [Node]?
        init(_ k: Kind, _ u: URL?, _ t: String, _ p: Node?) { kind = k; url = u; title = t; parent = p }
        var pinned: Bool { kind == .folder && parent?.kind == .quick }
    }
    let outline = TreeView()
    private var roots: [Node] = []
    private var syncing = false
    private var current: Location = .pc
    private var cloudWatcher: FolderWatcher?
    private var cloudShown: [CloudDrives.Drive] = []
    var onOpen: ((Location, _ newTab: Bool) -> Void)?
    var onDrop: ((NSDraggingInfo, URL, NSDragOperation) -> Bool)?
    var onFileMenu: ((URL) -> NSMenu)?

    override func loadView() {
        let s = NSScrollView(); s.hasVerticalScroller = true; s.autohidesScrollers = true; s.documentView = outline; s.drawsBackground = false
        view = s
        let c = NSTableColumn(identifier: .init("t")); c.isEditable = false
        outline.addTableColumn(c); outline.outlineTableColumn = c
        outline.headerView = nil; outline.rowHeight = 24; outline.indentationPerLevel = 12; outline.style = .fullWidth
        outline.backgroundColor = .clear; outline.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        outline.dataSource = self; outline.delegate = self; outline.owner = self
        outline.target = self; outline.action = #selector(clicked)
        outline.registerForDraggedTypes(DropRules.types)
        outline.setDraggingSourceOperationMask([.copy, .move, .link, .generic], forLocal: true)
        outline.setDraggingSourceOperationMask([.copy, .link, .generic], forLocal: false)
        rebuild()
        // クラウド サービスの追加・サインアウトを反映する
        cloudShown = CloudDrives.all()
        if Naming.exists(CloudDrives.storage) {
            cloudWatcher = FolderWatcher(CloudDrives.storage) { [weak self] in
                let now = CloudDrives.all()
                guard let self, now != self.cloudShown else { return }
                self.cloudShown = now; self.rebuild()
                NotificationCenter.default.post(name: CloudDrives.changed, object: nil)
            }
        }
        let nc = NotificationCenter.default, wc = NSWorkspace.shared.notificationCenter
        nc.addObserver(self, selector: #selector(prefs), name: Prefs.changed, object: nil)
        for n in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification, NSWorkspace.didRenameVolumeNotification] {
            wc.addObserver(self, selector: #selector(prefs), name: n, object: nil)
        }
    }
    @objc private func prefs() { rebuild() }

    private func rebuild() {
        let expanded = roots.isEmpty ? nil : Set((0..<outline.numberOfRows).compactMap { r -> String? in
            guard let n = outline.item(atRow: r) as? Node, outline.isItemExpanded(n) else { return nil }; return id(n) })
        let quick = Node(.quick, nil, L("クイック アクセス", "Quick Access"), nil), pc = Node(.pc, nil, "PC", nil)
        quick.children = Prefs.pinned.filter { Naming.exists($0) }.map { Node(.folder, $0, Location.name(of: $0), quick) }
        let home = FileManager.default.homeDirectoryForCurrentUser
        pc.children = [Node(.folder, home, Location.name(of: home), pc)]
        pc.children! += CloudDrives.all().map { Node(.folder, $0.url.clean, $0.name, pc) }
        pc.children! += Lister.volumes().map { Node(.folder, $0, Location.name(of: $0), pc) }
        roots = [quick, pc, Node(.trash, Trash.home, L("ごみ箱", "Trash"), nil)]
        syncing = true
        outline.reloadData()
        if let e = expanded { restore(roots, e) } else { outline.expandItem(quick); outline.expandItem(pc) }
        syncing = false
        sync(current, expand: false)
    }
    private func id(_ n: Node) -> String { (n.parent.map(id) ?? "") + "|" + (n.url?.path ?? n.title) }
    private func restore(_ ns: [Node], _ e: Set<String>) { for n in ns where e.contains(id(n)) { outline.expandItem(n); restore(n.children ?? [], e) } }

    /// 展開済みのノードだけ読み直す
    func refresh(_ dir: URL) {
        let shown = (0..<outline.numberOfRows).contains { r in
            guard let n = outline.item(atRow: r) as? Node else { return false }
            return n.kind == .folder && n.url?.path == dir.path && n.children != nil
        }
        guard shown else { return }
        let hidden = Prefs.showHidden
        DispatchQueue.global(qos: .utility).async {
            let found = Self.folders(dir, hidden)
            DispatchQueue.main.async { self.apply(found, to: dir) }
        }
    }
    private static func folders(_ u: URL, _ hidden: Bool) -> [FileItem] {
        ((try? Lister.list(u, hidden: hidden, ext: true)) ?? []).filter(\.isFolder).sorted(by: .name, ascending: true)
    }
    private func apply(_ found: [FileItem], to dir: URL) {
        for r in (0..<outline.numberOfRows).reversed() {
            guard let n = outline.item(atRow: r) as? Node, n.kind == .folder, n.url?.path == dir.path, n.children != nil else { continue }
            let fresh = found.map { Node(.folder, $0.url, $0.shown, n) }
            let old = n.children ?? []
            if old.map({ $0.url!.path }) == fresh.map({ $0.url!.path }) { continue }
            n.children = fresh.map { f in old.first { $0.url!.path == f.url!.path } ?? f }
            syncing = true; outline.reloadItem(n, reloadChildren: true); syncing = false
        }
        sync(current, expand: false)
    }
    private func load(_ n: Node) -> [Node] {
        guard let u = n.url else { return [] }
        return Self.folders(u, Prefs.showHidden).map { Node(.folder, $0.url, $0.shown, n) }
    }

    func sync(_ l: Location, expand: Bool) {
        current = l
        syncing = true; defer { syncing = false }
        func pick(_ n: Node) { let r = outline.row(forItem: n); if r >= 0 { outline.selectRowIndexes([r], byExtendingSelection: false); outline.scrollRowToVisible(r) } }
        switch l {
        case .pc: pick(roots[1])
        case .search: outline.deselectAll(nil)
        case .folder(let u):
            if let n = outline.item(atRow: outline.selectedRow) as? Node, n.url?.path == u.path { return }
            for r in 0..<outline.numberOfRows { if let n = outline.item(atRow: r) as? Node, n.url?.path == u.path { return pick(n) } }
            outline.deselectAll(nil)
            guard expand, Prefs.flag("expandTree"), !Trash.contains(u) else { return }
            // PC 以下で最も近い祖先から順に展開する
            func covers(_ n: Node) -> Bool { let p = n.url!.path; return u.path == p || u.path.hasPrefix(p == "/" ? "/" : p + "/") }
            guard var n = roots[1].children!.filter(covers).max(by: { $0.url!.path.count < $1.url!.path.count }) else { return }
            outline.expandItem(roots[1])
            while n.url!.path != u.path {
                if n.children == nil { n.children = load(n) }
                guard let next = n.children!.first(where: covers) else { return }
                outline.expandItem(n); n = next
            }
            pick(n)
        }
    }

    // MARK: 表示

    func outlineView(_ o: NSOutlineView, numberOfChildrenOfItem i: Any?) -> Int {
        guard let n = i as? Node else { return roots.count }
        if n.children == nil { n.children = n.kind == .trash ? [] : load(n) }
        return n.children!.count
    }
    func outlineView(_ o: NSOutlineView, child k: Int, ofItem i: Any?) -> Any { (i as? Node)?.children![k] ?? roots[k] }
    func outlineView(_ o: NSOutlineView, isItemExpandable i: Any) -> Bool {
        let n = i as! Node; return n.kind != .trash && (n.children.map { !$0.isEmpty } ?? true)
    }
    func outlineViewItemDidExpand(_ n: Notification) {
        if let i = n.userInfo?["NSObject"] as? Node, i.children?.isEmpty ?? false { DispatchQueue.main.async { self.outline.reloadItem(i) } }
    }
    func outlineView(_ o: NSOutlineView, rowViewForItem i: Any) -> NSTableRowView? { HoverRow() }
    func outlineView(_ o: NSOutlineView, viewFor c: NSTableColumn?, item i: Any) -> NSView? {
        let n = i as! Node, id = NSUserInterfaceItemIdentifier("cell")
        let cell: NSTableCellView
        if let v = o.makeView(withIdentifier: id, owner: nil) as? NSTableCellView { cell = v } else {
            cell = NSTableCellView(); cell.identifier = id
            let f = NSTextField(labelWithString: ""), v = NSImageView()
            f.lineBreakMode = .byTruncatingTail; f.font = .systemFont(ofSize: 12.5)
            for x in [f, v] as [NSView] { x.translatesAutoresizingMaskIntoConstraints = false; cell.addSubview(x) }
            cell.textField = f; cell.imageView = v
            NSLayoutConstraint.activate([v.leadingAnchor.constraint(equalTo: cell.leadingAnchor), v.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                v.widthAnchor.constraint(equalToConstant: 17), v.heightAnchor.constraint(equalToConstant: 17), f.leadingAnchor.constraint(equalTo: v.trailingAnchor, constant: 5),
                f.centerYAnchor.constraint(equalTo: cell.centerYAnchor), f.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -2)])
        }
        cell.textField?.stringValue = n.title
        switch n.kind {
        case .quick: cell.imageView?.image = symbol("star.fill"); cell.imageView?.contentTintColor = .systemYellow
        case .pc: cell.imageView?.image = symbol("desktopcomputer"); cell.imageView?.contentTintColor = .controlAccentColor
        case .trash: cell.imageView?.image = symbol("trash"); cell.imageView?.contentTintColor = .secondaryLabelColor
        case .folder: cell.imageView?.image = Icons.icon(path: n.url!.path); cell.imageView?.contentTintColor = nil
        }
        return cell
    }

    // MARK: 操作

    private func location(_ n: Node) -> Location? { n.kind == .quick ? nil : n.kind == .pc ? .pc : .folder(n.url!) }
    @objc private func clicked() {
        guard let n = outline.item(atRow: outline.clickedRow) as? Node else { return }
        if let l = location(n) { onOpen?(l, NSEvent.modifierFlags.contains(.command)) }
        else { outline.isItemExpanded(n) ? outline.collapseItem(n) : outline.expandItem(n) }
    }
    func outlineViewSelectionDidChange(_ n: Notification) {
        // キーボードでの移動。クリックは clicked() で処理する。
        guard !syncing, NSApp.currentEvent?.type == .keyDown, let n = outline.item(atRow: outline.selectedRow) as? Node, let l = location(n) else { return }
        onOpen?(l, false)
    }
    fileprivate func middle(_ row: Int) { if let n = outline.item(atRow: row) as? Node, let l = location(n) { onOpen?(l, true) } }
    fileprivate func menu(_ row: Int) -> NSMenu? {
        guard let n = outline.item(atRow: row) as? Node else { return nil }
        switch n.kind {
        case .quick: return nil
        case .trash:
            let m = NSMenu(); m.add(L("開く", "Open")) { self.onOpen?(.folder(Trash.home), false) }; m.line()
            m.add(L("ごみ箱を空にする", "Empty Trash"), symbol: "trash.slash") { Jobs.shared.emptyTrash(window: self.view.window) }; return m
        case .pc: let m = NSMenu(); m.add(L("開く", "Open")) { self.onOpen?(.pc, false) }; return m
        case .folder:
            let m = onFileMenu?(n.url!) ?? NSMenu()
            if n.pinned {
                m.line()
                let list = Prefs.pinned, i = list.firstIndex { $0.path == n.url!.path } ?? 0
                m.add(L("上へ移動", "Move Up"), enabled: i > 0) { var l = list; l.swapAt(i, i - 1); Prefs.pinned = l }
                m.add(L("下へ移動", "Move Down"), enabled: i < list.count - 1) { var l = list; l.swapAt(i, i + 1); Prefs.pinned = l }
            }
            return m
        }
    }
    func outlineView(_ o: NSOutlineView, pasteboardWriterForItem i: Any) -> NSPasteboardWriting? {
        let n = i as! Node; return n.kind == .folder && n.parent?.kind != .pc ? n.url! as NSURL : nil
    }
    func outlineView(_ o: NSOutlineView, validateDrop info: NSDraggingInfo, proposedItem i: Any?, proposedChildIndex k: Int) -> NSDragOperation {
        guard let n = i as? Node else { return [] }
        if k != NSOutlineViewDropOnItemIndex { o.setDropItem(n, dropChildIndex: NSOutlineViewDropOnItemIndex) }
        switch n.kind {
        case .quick: return DropRules.urls(info).contains { FileItem($0, showExtensions: true).isFolder } ? .link : []
        case .pc: return []
        case .trash: return DropRules.urls(info).isEmpty ? [] : .move
        case .folder: return DropRules.operation(info, to: n.url!)
        }
    }
    func outlineView(_ o: NSOutlineView, acceptDrop info: NSDraggingInfo, item i: Any?, childIndex k: Int) -> Bool {
        guard let n = i as? Node else { return false }
        switch n.kind {
        case .quick:
            let add = DropRules.urls(info).filter { u in FileItem(u, showExtensions: true).isFolder && !Prefs.pinned.contains { $0.path == u.path } }
            Prefs.pinned += add; return true
        case .trash: let u = DropRules.urls(info); DispatchQueue.main.async { Jobs.shared.trash(u, window: o.window) }; return true
        case .pc: return false
        case .folder: return onDrop?(info, n.url!, DropRules.operation(info, to: n.url!)) ?? false
        }
    }
}

final class TreeView: NSOutlineView {
    weak var owner: FolderTree?
    override func menu(for e: NSEvent) -> NSMenu? { owner?.menu(row(at: convert(e.locationInWindow, from: nil))) }
    override func otherMouseDown(with e: NSEvent) { owner?.middle(row(at: convert(e.locationInWindow, from: nil))) }
}
