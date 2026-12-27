import AppKit
import RenameCore
import ExplorerCore
import QuickLookThumbnailing

protocol FileListHost: AnyObject {
    var location: Location { get }
    func open(_ items: [FileItem], newTab: Bool)
    func menu(for items: [FileItem]) -> NSMenu
    func commitRename(_ item: FileItem, to name: String)
    func performDrop(_ info: NSDraggingInfo, to dest: URL, op: NSDragOperation) -> Bool
    func selectionChanged()
    func sort(by key: SortKey)
    func handleListKey(_ e: NSEvent) -> Bool
}

/// 右側のファイル一覧。詳細表示は NSTableView、アイコン／一覧表示は NSCollectionView。
final class FileListController: NSViewController, NSTableViewDataSource, NSTableViewDelegate,
    NSCollectionViewDataSource, NSCollectionViewDelegateFlowLayout, NSTextFieldDelegate {
    weak var host: FileListHost?
    private(set) var items: [FileItem] = []
    private(set) var mode: ViewMode = .details
    let table = ListTable(), grid = ListGrid()
    private let tableScroll = NSScrollView(), gridScroll = NSScrollView()
    private let layout = NSCollectionViewFlowLayout()
    private let message = NSTextField(wrappingLabelWithString: "")
    private let messageButton = NSButton(title: L("フルディスクアクセスの設定を開く", "Open Full Disk Access Settings"), target: nil, action: nil)
    private var showLocation = false
    private var renaming: (item: FileItem, field: NSTextField)?
    private var deferred: (() -> Void)?
    private var typed = "", typedAt = Date.distantPast
    private var updating = false

    static let widths: [String: CGFloat] = ["name": 320, "modified": 140, "kind": 170, "size": 100, "created": 140, "location": 260]

    override func loadView() {
        view = NSView()
        table.owner = self; grid.owner = self
        table.style = .fullWidth
        table.rowHeight = 24
        table.intercellSpacing = NSSize(width: 8, height: 0)
        table.allowsMultipleSelection = true
        table.allowsColumnReordering = true
        table.columnAutoresizingStyle = .noColumnAutoresizing
        table.autosaveName = "details"
        for k in SortKey.allCases { addColumn(k.rawValue, k.title) }
        addColumn("location", L("フォルダーのパス", "Folder Path"))
        table.tableColumn(withIdentifier: .init("created"))?.isHidden = true
        table.autosaveTableColumns = true
        table.tableColumn(withIdentifier: .init("location"))?.isHidden = true
        table.dataSource = self; table.delegate = self
        table.registerForDraggedTypes(DropRules.types)
        table.setDraggingSourceOperationMask([.copy, .move, .link, .generic, .delete], forLocal: false)
        table.setDraggingSourceOperationMask([.copy, .move, .link, .generic], forLocal: true)
        let hm = NSMenu(); hm.delegate = self; table.headerView?.menu = hm

        grid.collectionViewLayout = layout
        grid.isSelectable = true; grid.allowsMultipleSelection = true; grid.allowsEmptySelection = true
        grid.backgroundColors = [.textBackgroundColor]
        grid.register(TileItem.self, forItemWithIdentifier: TileItem.id)
        grid.register(RowItem.self, forItemWithIdentifier: RowItem.id)
        grid.dataSource = self; grid.delegate = self
        grid.registerForDraggedTypes(DropRules.types)
        grid.setDraggingSourceOperationMask([.copy, .move, .link, .generic, .delete], forLocal: false)
        grid.setDraggingSourceOperationMask([.copy, .move, .link, .generic], forLocal: true)

        for (s, d) in [(tableScroll, table as NSView), (gridScroll, grid as NSView)] {
            s.documentView = d; s.hasVerticalScroller = true; s.hasHorizontalScroller = true
            s.autohidesScrollers = true; s.borderType = .noBorder
            s.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(s)
            NSLayoutConstraint.activate([s.leadingAnchor.constraint(equalTo: view.leadingAnchor), s.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                                         s.topAnchor.constraint(equalTo: view.topAnchor), s.bottomAnchor.constraint(equalTo: view.bottomAnchor)])
        }
        message.alignment = .center; message.textColor = .secondaryLabelColor
        messageButton.target = self; messageButton.action = #selector(openPrivacy)
        let st = NSStackView(views: [message, messageButton]); st.orientation = .vertical; st.spacing = 12
        st.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(st)
        NSLayoutConstraint.activate([st.centerXAnchor.constraint(equalTo: view.centerXAnchor), st.topAnchor.constraint(equalTo: view.topAnchor, constant: 60),
                                     st.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, constant: -40)])
        setMessage(nil, privacy: false)
        NotificationCenter.default.addObserver(self, selector: #selector(refreshCut), name: FileClipboard.changed, object: nil)
        setMode(Prefs.viewMode)
    }

    private func addColumn(_ id: String, _ title: String) {
        let c = NSTableColumn(identifier: .init(id)); c.title = title; c.width = Self.widths[id]!; c.minWidth = 50
        if id == "size" { c.headerCell.alignment = .right }
        table.addTableColumn(c)
    }
    @objc private func openPrivacy() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
    }
    @objc private func refreshCut() {
        for r in 0..<table.numberOfRows { (table.view(atColumn: 0, row: r, makeIfNecessary: false))?.alphaValue = alpha(items[r]) }
        for i in grid.visibleItems() { if let p = grid.indexPath(for: i), p.item < items.count { i.view.alphaValue = alpha(items[p.item]) } }
    }
    private func alpha(_ i: FileItem) -> CGFloat { FileClipboard.isCut(i.url) || i.isHidden ? 0.5 : 1 }

    func setMessage(_ s: String?, privacy: Bool) {
        message.stringValue = s ?? ""; message.isHidden = s == nil; messageButton.isHidden = !privacy
    }

    // MARK: 内容・選択

    var isRenaming: Bool { renaming != nil }
    var activeView: NSView { mode == .details ? table : grid }

    func setItems(_ new: [FileItem], select: Set<String>?, search: Bool, resetScroll: Bool) {
        if renaming != nil && !resetScroll { deferred = { [weak self] in self?.setItems(new, select: select, search: search, resetScroll: false) }; return }
        if resetScroll { endRename(commit: false); deferred = nil }
        let keep = select ?? (resetScroll ? [] : Set(selected.map(\.url.path)))
        items = new
        if showLocation != search {
            showLocation = search
            table.tableColumn(withIdentifier: .init("location"))?.isHidden = !search
        }
        updating = true
        table.reloadData(); grid.reloadData()
        if resetScroll {
            let top = NSPoint(x: 0, y: -(tableScroll.contentInsets.top + (table.headerView?.frame.height ?? 0)))
            tableScroll.contentView.scroll(to: top); tableScroll.reflectScrolledClipView(tableScroll.contentView)
            gridScroll.contentView.scroll(to: .zero); gridScroll.reflectScrolledClipView(gridScroll.contentView)
        }
        let idx = IndexSet(items.indices.filter { keep.contains(items[$0].url.path) })
        applySelection(idx, scroll: select != nil)
        updating = false
        host?.selectionChanged()
    }

    private func applySelection(_ idx: IndexSet, scroll: Bool) {
        table.selectRowIndexes(idx, byExtendingSelection: false)
        if mode != .details {
            grid.layoutSubtreeIfNeeded()
            grid.selectionIndexPaths = Set(idx.map { IndexPath(item: $0, section: 0) })
        }
        guard scroll, let f = idx.first else { return }
        if mode == .details { table.scrollRowToVisible(f) }
        else { grid.scrollToItems(at: [IndexPath(item: f, section: 0)], scrollPosition: .nearestHorizontalEdge.union(.nearestVerticalEdge)) }
    }
    var selectedIndexes: IndexSet {
        mode == .details ? table.selectedRowIndexes : IndexSet(grid.selectionIndexPaths.map(\.item))
    }
    var selected: [FileItem] { selectedIndexes.filter { $0 < items.count }.map { items[$0] } }
    func select(_ idx: IndexSet, scroll: Bool = true) { applySelection(idx, scroll: scroll); host?.selectionChanged() }
    func invertSelection() { select(IndexSet(items.indices).subtracting(selectedIndexes), scroll: false) }
    func selectAllItems() { select(IndexSet(items.indices), scroll: false) }

    func setMode(_ m: ViewMode) {
        let sel = selectedIndexes
        endRename(commit: false)
        mode = m
        tableScroll.isHidden = m != .details; gridScroll.isHidden = m == .details
        layout.scrollDirection = m == .list ? .horizontal : .vertical
        layout.minimumInteritemSpacing = m.isTile ? 6 : 0; layout.minimumLineSpacing = m.isTile ? 8 : 0
        layout.sectionInset = NSEdgeInsets(top: 8, left: 10, bottom: 8, right: 10)
        switch m {
        case .extraLarge: layout.itemSize = NSSize(width: 210, height: 240)
        case .large: layout.itemSize = NSSize(width: 122, height: 144)
        case .medium: layout.itemSize = NSSize(width: 92, height: 96)
        case .small, .list: layout.itemSize = NSSize(width: 250, height: 24)
        case .details: break
        }
        updating = true; grid.reloadData(); applySelection(sel, scroll: true); updating = false
    }

    func showSort(_ key: SortKey, _ asc: Bool) {
        for c in table.tableColumns {
            table.setIndicatorImage(c.identifier.rawValue == key.rawValue ? NSImage(named: asc ? "NSAscendingSortIndicator" : "NSDescendingSortIndicator") : nil, in: c)
        }
    }

    /// ボタンを押した瞬間の処理。true なら、このクリックは処理済み(開いた)。
    func pressed(_ e: NSEvent) -> Bool {
        guard !view.isHiddenOrHasHiddenAncestor, let root = view.window?.contentView?.superview,
              e.modifierFlags.intersection([.command, .shift, .control, .option]).isEmpty,
              let hit = root.hitTest(root.convert(e.locationInWindow, from: nil)), hit.isDescendant(of: activeView) else { return false }
        // 名前の編集欄の中のクリックは文字の選択に使う
        if let r = renaming, hit === r.field || hit.isDescendant(of: r.field) { return false }
        let i: Int
        if mode == .details { i = table.row(at: table.convert(e.locationInWindow, from: nil)) }
        else { i = grid.indexPathForItem(at: grid.convert(e.locationInWindow, from: nil))?.item ?? -1 }
        guard items.indices.contains(i) else { return false }
        if e.clickCount == 2, selectedIndexes.contains(i) {
            trace("DOUBLE")
            endRename(commit: true)
            host?.open(selected, newTab: false)
            return true
        }
        // 選択済みの項目は、複数選択のままドラッグできるよう標準の処理に任せる
        if e.clickCount == 1, !selectedIndexes.contains(i) {
            endRename(commit: true)
            view.window?.makeFirstResponder(activeView)
            select([i], scroll: false)
        }
        return false
    }

    // MARK: 名前の変更

    func beginRename(_ path: String) {
        guard let i = items.firstIndex(where: { $0.url.path == path }) else { return }
        beginRename(index: i)
    }
    func beginRename() { if let i = selectedIndexes.first { beginRename(index: i) } }
    private func beginRename(index i: Int) {
        endRename(commit: true)
        var field: NSTextField?
        if mode == .details {
            table.scrollRowToVisible(i)
            let col = table.column(withIdentifier: .init("name"))
            field = (table.view(atColumn: col, row: i, makeIfNecessary: true) as? NSTableCellView)?.textField
        } else {
            let p = IndexPath(item: i, section: 0)
            grid.scrollToItems(at: [p], scrollPosition: .nearestHorizontalEdge.union(.nearestVerticalEdge))
            grid.layoutSubtreeIfNeeded()
            field = grid.item(at: p)?.textField
        }
        guard let f = field else { return }
        let item = items[i]
        let name = Naming.shownName(item.url.lastPathComponent)
        renaming = (item, f)
        f.stringValue = name
        f.isEditable = true; f.isSelectable = true; f.drawsBackground = true; f.backgroundColor = .textBackgroundColor
        f.delegate = self
        view.window?.makeFirstResponder(f)
        let stem = Naming.split(item.url.lastPathComponent, isFolder: item.isFolder).stem
        f.currentEditor()?.selectedRange = NSRange(location: 0, length: (Naming.shownName(stem) as NSString).length)
    }
    private func endRename(commit: Bool) {
        guard let (item, f) = renaming else { return }
        renaming = nil
        let text = f.stringValue
        f.delegate = nil
        f.isEditable = false; f.isSelectable = false; f.drawsBackground = false
        f.stringValue = item.shown
        if view.window?.firstResponder === f || f.currentEditor() != nil { view.window?.makeFirstResponder(activeView) }
        let d = deferred; deferred = nil; d?()
        if commit && text != Naming.shownName(item.url.lastPathComponent) { host?.commitRename(item, to: text) }
    }
    func control(_ c: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        if sel == #selector(cancelOperation(_:)) { endRename(commit: false); return true }
        if sel == #selector(insertNewline(_:)) { endRename(commit: true); return true }
        return false
    }
    func controlTextDidEndEditing(_ n: Notification) { if renaming != nil { endRename(commit: true) } }

    // MARK: キーボード

    /// 一覧にフォーカスがあるときのキー。処理したら true。
    func key(_ e: NSEvent) -> Bool {
        if host?.handleListKey(e) ?? false { return true }
        let f = e.modifierFlags.intersection([.command, .control, .option])
        guard f.isEmpty, let s = e.characters, let c = s.unicodeScalars.first, c.value > 32, c.value < 0xF700, c.value != 127 else { return false }
        // 先頭文字での検索(同じ文字の連打は次の候補へ)
        let now = Date()
        let fresh = now.timeIntervalSince(typedAt) > 1
        typedAt = now
        let repeatKey = !fresh && typed == s
        typed = fresh || repeatKey ? s : typed + s
        let start = (selectedIndexes.first ?? -1) + (typed.count == 1 ? 1 : 0)
        for k in 0..<items.count {
            let i = (max(0, start) + k) % items.count
            if items[i].shown.range(of: typed, options: [.caseInsensitive, .anchored, .widthInsensitive, .diacriticInsensitive]) != nil {
                select([i]); break
            }
        }
        return true
    }

    // MARK: NSTableView

    func numberOfRows(in t: NSTableView) -> Int { items.count }
    func tableView(_ t: NSTableView, rowViewForRow r: Int) -> NSTableRowView? { HoverRow() }
    func tableView(_ t: NSTableView, viewFor c: NSTableColumn?, row: Int) -> NSView? {
        guard let id = c?.identifier, row < items.count else { return nil }
        let it = items[row]
        let cell = t.makeView(withIdentifier: id, owner: nil) as? NSTableCellView ?? makeCell(id)
        let f = cell.textField!
        switch id.rawValue {
        case "name": f.stringValue = it.shown; cell.imageView?.image = Icons.icon(it); cell.alphaValue = alpha(it); f.toolTip = it.shown
        case "modified": f.stringValue = it.modified.map(Fmt.date.string) ?? ""
        case "created": f.stringValue = it.created.map(Fmt.date.string) ?? ""
        case "kind": f.stringValue = it.kind
        case "size": f.stringValue = it.size.map(Fmt.kb) ?? ""
        default: f.stringValue = it.url.deletingLastPathComponent().path
        }
        return cell
    }
    private func makeCell(_ id: NSUserInterfaceItemIdentifier) -> NSTableCellView {
        let c = NSTableCellView(); c.identifier = id
        let f = NSTextField(labelWithString: ""); f.lineBreakMode = .byTruncatingTail; f.cell?.isScrollable = true
        f.font = .systemFont(ofSize: 12.5)
        f.translatesAutoresizingMaskIntoConstraints = false
        c.addSubview(f); c.textField = f
        var lead = c.leadingAnchor.constraint(equalTo: f.leadingAnchor, constant: 0)
        if id.rawValue == "name" {
            let v = NSImageView(); v.translatesAutoresizingMaskIntoConstraints = false
            c.addSubview(v); c.imageView = v
            NSLayoutConstraint.activate([v.leadingAnchor.constraint(equalTo: c.leadingAnchor, constant: 4), v.centerYAnchor.constraint(equalTo: c.centerYAnchor),
                                         v.widthAnchor.constraint(equalToConstant: 18), v.heightAnchor.constraint(equalToConstant: 18)])
            lead = f.leadingAnchor.constraint(equalTo: v.trailingAnchor, constant: 5)
        } else { f.textColor = .secondaryLabelColor }
        if id.rawValue == "size" { f.alignment = .right }
        NSLayoutConstraint.activate([lead, f.trailingAnchor.constraint(equalTo: c.trailingAnchor), f.centerYAnchor.constraint(equalTo: c.centerYAnchor)])
        return c
    }
    func tableView(_ t: NSTableView, didClick c: NSTableColumn) { if let k = SortKey(rawValue: c.identifier.rawValue) { host?.sort(by: k) } }
    func tableViewSelectionDidChange(_ n: Notification) { if !updating { host?.selectionChanged() } }
    func tableView(_ t: NSTableView, shouldTypeSelectFor e: NSEvent, withCurrentSearch s: String?) -> Bool { false }
    func tableView(_ t: NSTableView, pasteboardWriterForRow r: Int) -> NSPasteboardWriting? { items[r].url as NSURL }
    func tableView(_ t: NSTableView, draggingSession s: NSDraggingSession, endedAt p: NSPoint, operation: NSDragOperation) { draggedToTrash(s, operation) }
    private func draggedToTrash(_ s: NSDraggingSession, _ op: NSDragOperation) {
        guard op == .delete else { return }
        let u = s.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        Jobs.shared.trash(u, window: view.window)
    }
    private func dest(_ row: Int) -> URL? {
        if items.indices.contains(row), items[row].isFolder { return items[row].url }
        return host?.location.folder
    }
    func tableView(_ t: NSTableView, validateDrop info: NSDraggingInfo, proposedRow r: Int, proposedDropOperation op: NSTableView.DropOperation) -> NSDragOperation {
        // 行の上ならフォルダーへ、それ以外は表示中のフォルダーへ
        let p = t.convert(info.draggingLocation, from: nil)
        let row = t.row(at: p)
        let onFolder = items.indices.contains(row) && items[row].isFolder
        t.setDropRow(onFolder ? row : -1, dropOperation: .on)
        guard let d = dest(onFolder ? row : -1) else { return [] }
        return DropRules.operation(info, to: d)
    }
    func tableView(_ t: NSTableView, acceptDrop info: NSDraggingInfo, row: Int, dropOperation: NSTableView.DropOperation) -> Bool {
        guard let d = dest(row) else { return false }
        return host?.performDrop(info, to: d, op: DropRules.operation(info, to: d)) ?? false
    }

    // MARK: NSCollectionView

    func collectionView(_ c: NSCollectionView, numberOfItemsInSection s: Int) -> Int { mode == .details ? 0 : items.count }
    func collectionView(_ c: NSCollectionView, itemForRepresentedObjectAt p: IndexPath) -> NSCollectionViewItem {
        let v = c.makeItem(withIdentifier: mode.isTile ? TileItem.id : RowItem.id, for: p) as! BaseItem
        let it = items[p.item]
        v.set(it, size: mode.iconSize); v.view.alphaValue = alpha(it)
        return v
    }
    func collectionView(_ c: NSCollectionView, didSelectItemsAt: Set<IndexPath>) { if !updating { host?.selectionChanged() } }
    func collectionView(_ c: NSCollectionView, didDeselectItemsAt: Set<IndexPath>) { if !updating { host?.selectionChanged() } }
    func collectionView(_ c: NSCollectionView, canDragItemsAt p: Set<IndexPath>, with e: NSEvent) -> Bool { renaming == nil }
    func collectionView(_ c: NSCollectionView, pasteboardWriterForItemAt p: IndexPath) -> NSPasteboardWriting? { items[p.item].url as NSURL }
    func collectionView(_ c: NSCollectionView, draggingSession s: NSDraggingSession, endedAt p: NSPoint, dragOperation op: NSDragOperation) { draggedToTrash(s, op) }
    func collectionView(_ c: NSCollectionView, validateDrop info: NSDraggingInfo, proposedIndexPath pp: AutoreleasingUnsafeMutablePointer<NSIndexPath>, dropOperation op: UnsafeMutablePointer<NSCollectionView.DropOperation>) -> NSDragOperation {
        let p = c.indexPathForItem(at: c.convert(info.draggingLocation, from: nil))
        if let p, items[p.item].isFolder { pp.pointee = p as NSIndexPath; op.pointee = .on; return DropRules.operation(info, to: items[p.item].url) }
        pp.pointee = IndexPath(item: items.count, section: 0) as NSIndexPath; op.pointee = .before
        guard let d = host?.location.folder else { return [] }
        return DropRules.operation(info, to: d)
    }
    func collectionView(_ c: NSCollectionView, acceptDrop info: NSDraggingInfo, indexPath p: IndexPath, dropOperation op: NSCollectionView.DropOperation) -> Bool {
        guard let d = dest(op == .on ? p.item : -1) else { return false }
        return host?.performDrop(info, to: d, op: DropRules.operation(info, to: d)) ?? false
    }

    // MARK: マウス(共通)

    fileprivate func contextMenu(index: Int?) -> NSMenu? {
        endRename(commit: true)
        if let i = index { if !selectedIndexes.contains(i) { select([i], scroll: false) } } else { select([], scroll: false) }
        view.window?.makeFirstResponder(activeView)
        return host?.menu(for: selected)
    }
    fileprivate func middleClick(index: Int?) {
        if let i = index, items.indices.contains(i), items[i].isFolder { host?.open([items[i]], newTab: true) }
    }
    /// 選択済みの項目が表示されている画面上の位置(Quick Look 用)
    func screenRect(_ path: String) -> NSRect {
        guard let i = items.firstIndex(where: { $0.url.path == path }), let w = view.window else { return .zero }
        let v: NSView? = mode == .details ? (table.view(atColumn: 0, row: i, makeIfNecessary: false) as? NSTableCellView)?.imageView
            : (grid.item(at: i) as? BaseItem)?.imageView
        guard let v, v.visibleRect != .zero else { return .zero }
        return w.convertToScreen(v.convert(v.bounds, to: nil))
    }
}

extension FileListController: NSMenuDelegate {
    func menuNeedsUpdate(_ m: NSMenu) {
        m.removeAllItems()
        for c in table.tableColumns where !["name", "location"].contains(c.identifier.rawValue) {
            m.add(c.title, on: !c.isHidden) { c.isHidden.toggle() }
        }
    }
}

final class ListTable: NSTableView {
    weak var owner: FileListController?
    override func keyDown(with e: NSEvent) { if !(owner?.key(e) ?? false) { super.keyDown(with: e) } }
    override func menu(for e: NSEvent) -> NSMenu? {
        let r = row(at: convert(e.locationInWindow, from: nil)); return owner?.contextMenu(index: r >= 0 ? r : nil)
    }
    override func otherMouseDown(with e: NSEvent) {
        let r = row(at: convert(e.locationInWindow, from: nil)); owner?.middleClick(index: r >= 0 ? r : nil)
    }
    override func selectAll(_ s: Any?) { owner?.selectAllItems() }
}
final class ListGrid: NSCollectionView {
    weak var owner: FileListController?
    override func keyDown(with e: NSEvent) { if !(owner?.key(e) ?? false) { super.keyDown(with: e) } }
    private func index(_ e: NSEvent) -> Int? { indexPathForItem(at: convert(e.locationInWindow, from: nil))?.item }
    override func menu(for e: NSEvent) -> NSMenu? { owner?.contextMenu(index: index(e)) }
    override func otherMouseDown(with e: NSEvent) { owner?.middleClick(index: index(e)) }
    override func selectAll(_ s: Any?) { owner?.selectAllItems() }
}

/// 薄い青の選択色とホバー表示
final class HoverRow: NSTableRowView {
    private var hover = false { didSet { needsDisplay = true } }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with e: NSEvent) { hover = true }
    override func mouseExited(with e: NSEvent) { hover = false }
    override func prepareForReuse() { super.prepareForReuse(); hover = false }
    override func drawBackground(in r: NSRect) {
        super.drawBackground(in: r)
        if hover && !isSelected { NSColor.controlAccentColor.withAlphaComponent(0.08).setFill(); bounds.fill() }
    }
    override func drawSelection(in r: NSRect) {
        NSColor.controlAccentColor.withAlphaComponent(isEmphasized ? 0.24 : 0.14).setFill(); bounds.fill()
    }
    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }
}

class ItemBack: NSView {
    var selected = false { didSet { needsDisplay = true } }
    var target = false { didSet { needsDisplay = true } }
    private var hover = false { didSet { needsDisplay = true } }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with e: NSEvent) { hover = true }
    override func mouseExited(with e: NSEvent) { hover = false }
    override func draw(_ r: NSRect) {
        let a: CGFloat = selected || target ? 0.24 : hover ? 0.08 : 0
        guard a > 0 else { return }
        NSColor.controlAccentColor.withAlphaComponent(a).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 4, yRadius: 4).fill()
    }
}

class BaseItem: NSCollectionViewItem {
    fileprivate var token = ""
    fileprivate let icon = NSImageView()
    fileprivate let label = NSTextField(labelWithString: "")
    override func loadView() {
        let b = ItemBack(); view = b
        icon.imageScaling = .scaleProportionallyUpOrDown
        for v in [icon, label] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; b.addSubview(v) }
        icon.unregisterDraggedTypes()
        imageView = icon; textField = label
        label.font = .systemFont(ofSize: 12)
        build()
    }
    func build() {}
    override var isSelected: Bool { didSet { (view as? ItemBack)?.selected = isSelected } }
    override var highlightState: NSCollectionViewItem.HighlightState {
        didSet { (view as? ItemBack)?.target = highlightState == .asDropTarget || highlightState == .forSelection }
    }
    func set(_ it: FileItem, size: CGFloat) {
        token = it.url.path + "\(it.modified?.timeIntervalSince1970 ?? 0)"
        label.stringValue = it.shown; icon.image = Icons.icon(it); view.toolTip = it.shown + "\n" + it.kind + (it.size.map { "\n" + Fmt.bytes($0) } ?? "")
    }
}
final class RowItem: BaseItem {
    static let id = NSUserInterfaceItemIdentifier("row")
    override func build() {
        label.lineBreakMode = .byTruncatingMiddle
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 4), icon.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 18), icon.heightAnchor.constraint(equalToConstant: 18),
            label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 5), label.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            label.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -4)])
    }
}
final class TileItem: BaseItem {
    static let id = NSUserInterfaceItemIdentifier("tile")
    private static let thumbs: NSCache<NSString, NSImage> = { let c = NSCache<NSString, NSImage>(); c.countLimit = 600; return c }()
    private var w: NSLayoutConstraint!, h: NSLayoutConstraint!
    private var request: QLThumbnailGenerator.Request?
    override func build() {
        label.alignment = .center; label.maximumNumberOfLines = 2; label.lineBreakMode = .byCharWrapping
        label.cell?.truncatesLastVisibleLine = true; label.cell?.wraps = true
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        w = icon.widthAnchor.constraint(equalToConstant: 48); h = icon.heightAnchor.constraint(equalToConstant: 48)
        NSLayoutConstraint.activate([w, h, icon.centerXAnchor.constraint(equalTo: view.centerXAnchor), icon.topAnchor.constraint(equalTo: view.topAnchor, constant: 5),
            label.topAnchor.constraint(equalTo: icon.bottomAnchor, constant: 4), label.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 4),
            label.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -4), label.bottomAnchor.constraint(lessThanOrEqualTo: view.bottomAnchor, constant: -2)])
    }
    override func set(_ it: FileItem, size: CGFloat) {
        super.set(it, size: size)
        w.constant = size; h.constant = size
        if let r = request { QLThumbnailGenerator.shared.cancel(r); request = nil }
        guard !it.isDirectory, !it.isAlias else { return }
        let key = token + "@\(size)", my = token
        if let i = Self.thumbs.object(forKey: key as NSString) { icon.image = i; return }
        let r = QLThumbnailGenerator.Request(fileAt: it.url, size: CGSize(width: size, height: size), scale: NSScreen.main?.backingScaleFactor ?? 2, representationTypes: .thumbnail)
        r.iconMode = true  // 白い書類にも枠を付ける
        request = r
        QLThumbnailGenerator.shared.generateBestRepresentation(for: r) { [weak self] rep, _ in
            guard let img = rep?.nsImage else { return }
            DispatchQueue.main.async {
                Self.thumbs.setObject(img, forKey: key as NSString)
                if self?.token == my { self?.icon.image = img }
            }
        }
    }
}
