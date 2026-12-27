import AppKit
import RenameCore
import ExplorerCore
import Quartz

/// 1 つのエクスプローラー ウィンドウ(タブ)の中身と、すべてのコマンド
final class Browser: NSViewController, FileListHost, NSSearchFieldDelegate, NSSplitViewDelegate, QLPreviewPanelDataSource, QLPreviewPanelDelegate, NSSharingServicePickerDelegate {
    private(set) var location: Location = .pc
    private var history: [(loc: Location, selected: [String])] = []
    private var index = -1
    private var token = 0
    private var watcher: FolderWatcher?
    private var raw: [FileItem] = []
    private var searchTimer: Timer?
    private var renameAfterLoad: String?
    private var pendingSelect: Set<String>?

    let list = FileListController()
    let tree = FolderTree()
    let address = AddressBar()
    private let pc = PCView(), search = NSSearchField()
    private let split = NSSplitView(), content = NSView(), status = NSTextField(labelWithString: ""), space = NSTextField(labelWithString: "")
    private var statusBar: NSView!
    private var preview: QLPreviewView?
    private let previewBox = NSView()
    private var back: NSButton!, forward: NSButton!, up: NSButton!
    private var cmds: [String: NSButton] = [:]
    private var modeButtons: [NSButton] = []
    private let start: Location, startSelect: [String]

    init(_ l: Location, select: [String] = []) { start = l; startSelect = select; super.init(nibName: nil, bundle: nil) }
    required init?(coder: NSCoder) { fatalError() }

    // MARK: 画面構成

    private func iconButton(_ s: String, _ tip: String, _ a: Selector) -> NSButton {
        let b = NSButton(image: symbol(s), target: self, action: a); b.isBordered = true; b.bezelStyle = .accessoryBarAction
        b.showsBorderOnlyWhileMouseInside = true; b.toolTip = tip; b.setAccessibilityLabel(tip); b.refusesFirstResponder = true; return b
    }
    private func command(_ key: String, _ title: String, _ s: String, _ tip: String, arrow: Bool = false, _ a: Selector) -> NSButton {
        let b = iconButton(s, tip, a); b.title = title + (arrow ? " ▾" : ""); b.imagePosition = .imageLeading; b.imageHugsTitle = true
        b.font = .systemFont(ofSize: 12); cmds[key] = b; return b
    }
    private func vline() -> NSBox { let b = NSBox(); b.boxType = .separator; b.widthAnchor.constraint(equalToConstant: 1).isActive = true; b.heightAnchor.constraint(equalToConstant: 18).isActive = true; return b }

    override func loadView() {
        let root = NSStackView(); root.orientation = .vertical; root.spacing = 0; root.alignment = .leading; root.distribution = .fill
        view = root
        let bar = NSStackView(views: [
            command("new", L("新規", "New"), "plus.circle", L("新しい項目を作成", "Create a new item"), arrow: true, #selector(newMenu)), vline(),
            command("cut", L("切り取り", "Cut"), "scissors", L("切り取り (Ctrl+X)", "Cut (Ctrl+X)"), #selector(cut(_:))),
            command("copy", L("コピー", "Copy"), "doc.on.doc", L("コピー (Ctrl+C)", "Copy (Ctrl+C)"), #selector(copy(_:))),
            command("paste", L("貼り付け", "Paste"), "doc.on.clipboard", L("貼り付け (Ctrl+V)", "Paste (Ctrl+V)"), #selector(paste(_:))),
            command("rename", L("名前の変更", "Rename"), "character.cursor.ibeam", L("名前の変更 (F2)", "Rename (F2)"), #selector(renameItem(_:))),
            command("batch", L("一括変更", "Batch Rename"), "textformat.123", L("名前の一括変更 (Shift+F2)", "Batch Rename (Shift+F2)"), #selector(batchRename(_:))),
            command("delete", L("削除", "Delete"), "trash", L("削除 (Del)", "Delete (Del)"), #selector(deleteItem(_:))), vline(),
            command("sort", L("並べ替え", "Sort"), "arrow.up.arrow.down", L("並べ替え", "Sort"), arrow: true, #selector(sortMenu)),
            command("view", L("表示", "View"), "square.grid.2x2", L("表示方法", "View mode"), arrow: true, #selector(viewMenu)),
            command("preview", L("プレビュー", "Preview"), "sidebar.right", L("プレビュー ウィンドウ (Alt+P)", "Preview pane (Alt+P)"), #selector(togglePreview(_:))),
        ])
        bar.spacing = 3; bar.edgeInsets = NSEdgeInsets(top: 4, left: 8, bottom: 2, right: 8)
        bar.setHuggingPriority(.required, for: .vertical)
        bar.setClippingResistancePriority(.defaultLow, for: .horizontal)

        back = iconButton("arrow.left", L("戻る (Alt+←)", "Back (Alt+←)"), #selector(goBack(_:))); forward = iconButton("arrow.right", L("進む (Alt+→)", "Forward (Alt+→)"), #selector(goForward(_:)))
        up = iconButton("arrow.up", L("上へ (Alt+↑)", "Up (Alt+↑)"), #selector(goUp(_:)))
        let re = iconButton("arrow.clockwise", L("最新の情報に更新 (F5)", "Refresh (F5)"), #selector(refresh(_:)))
        for b in [back!, forward!] { let m = NSMenu(); m.delegate = self; b.menu = m }
        search.placeholderString = L("検索", "Search"); search.delegate = self; search.font = .systemFont(ofSize: 12.5); search.sendsWholeSearchString = true
        search.setAccessibilityLabel(L("検索", "Search"))
        let nav = NSStackView(views: [back, forward, up, address, re, search]); nav.spacing = 4
        nav.edgeInsets = NSEdgeInsets(top: 3, left: 8, bottom: 6, right: 8)
        nav.setHuggingPriority(.required, for: .vertical)
        address.heightAnchor.constraint(equalToConstant: 28).isActive = true
        address.setContentHuggingPriority(.init(1), for: .horizontal)
        search.widthAnchor.constraint(equalToConstant: 210).isActive = true

        split.isVertical = true; split.dividerStyle = .thin; split.delegate = self
        addChild(tree); addChild(list)
        for v in [list.view, pc] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false; content.addSubview(v)
            NSLayoutConstraint.activate([v.leadingAnchor.constraint(equalTo: content.leadingAnchor), v.trailingAnchor.constraint(equalTo: content.trailingAnchor),
                                         v.topAnchor.constraint(equalTo: content.topAnchor), v.bottomAnchor.constraint(equalTo: content.bottomAnchor)])
        }
        split.addArrangedSubview(tree.view); split.addArrangedSubview(content)
        split.setHoldingPriority(.init(260), forSubviewAt: 0); split.setHoldingPriority(.init(250), forSubviewAt: 1)
        tree.view.widthAnchor.constraint(greaterThanOrEqualToConstant: 120).isActive = true
        content.widthAnchor.constraint(greaterThanOrEqualToConstant: 260).isActive = true
        previewBox.widthAnchor.constraint(greaterThanOrEqualToConstant: 180).isActive = true

        status.font = .systemFont(ofSize: 11.5); space.font = status.font; space.textColor = .secondaryLabelColor
        status.lineBreakMode = .byTruncatingTail; status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        modeButtons = [ViewMode.details, .large].map { m in let b = iconButton(m.symbol, m.title, #selector(quickMode(_:))); b.tag = m.rawValue; return b }
        let gap = NSView(); gap.setContentHuggingPriority(.init(1), for: .horizontal)
        let st = NSStackView(views: [status, gap, space] + modeButtons); st.spacing = 8
        st.edgeInsets = NSEdgeInsets(top: 2, left: 12, bottom: 3, right: 10); st.setHuggingPriority(.required, for: .vertical)
        statusBar = st
        func hline() -> NSBox { let b = NSBox(); b.boxType = .separator; return b }
        for v in [bar, nav, hline(), split, hline(), st] as [NSView] {
            root.addArrangedSubview(v); v.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true
        }
        split.setContentHuggingPriority(.init(1), for: .vertical)

        list.host = self
        tree.onOpen = { [weak self] l, t in t ? self?.openTab(l) : self?.go(l) }
        tree.onDrop = { [weak self] in self?.performDrop($0, to: $1, op: $2) ?? false }
        tree.onFileMenu = { [weak self] u in self?.folderMenu(u) ?? NSMenu() }
        address.onNavigate = { [weak self] in self?.go($0) }
        address.onText = { [weak self] in self?.goText($0) }
        address.onEndEditing = { [weak self] in self?.focusList() }
        address.onDrop = { [weak self] in self?.performDrop($0, to: $1, op: $2) ?? false }
        pc.onOpen = { [weak self] u, t in t ? self?.openTab(.folder(u.clean)) : self?.go(.folder(u.clean)) }
        pc.onMenu = { [weak self] u in self?.folderMenu(u) ?? NSMenu() }
        pc.onDrop = { [weak self] in self?.performDrop($0, to: $1, op: $2) ?? false }
        pc.onSelect = { [weak self] in self?.selectionChanged() }
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(prefsChanged), name: Prefs.changed, object: nil)
        nc.addObserver(self, selector: #selector(jobFinished), name: Jobs.finished, object: nil)
        nc.addObserver(self, selector: #selector(clipChanged), name: FileClipboard.changed, object: nil)
        nc.addObserver(self, selector: #selector(clipChanged), name: NSApplication.didBecomeActiveNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(unmounted(_:)), name: NSWorkspace.didUnmountNotification, object: nil)
        applyPanes()
    }
    override func viewDidLoad() { super.viewDidLoad(); go(start, select: startSelect) }
    private var sized = false
    override func viewDidLayout() {
        super.viewDidLayout()
        guard !sized, split.bounds.width > 500 else { return }
        sized = true
        let w = CGFloat(Prefs.d.object(forKey: "treeWidth") as? Double ?? 220)
        DispatchQueue.main.async {
            self.split.setPosition(w, ofDividerAt: 0)
            if self.previewShown { self.split.setPosition(self.split.bounds.width - 300, ofDividerAt: 1) }
        }
    }
    func splitViewDidResizeSubviews(_ n: Notification) {
        if sized, NSApp.currentEvent?.type == .leftMouseDragged, !tree.view.isHidden { Prefs.d.set(Double(tree.view.frame.width), forKey: "treeWidth") }
    }
    private var previewShown: Bool { previewBox.superview != nil }
    private func applyPanes() {
        tree.view.isHidden = !Prefs.flag("showTree"); statusBar.isHidden = !Prefs.flag("showStatus")
        let want = Prefs.flag("showPreview")
        if want && !previewShown {
            split.addArrangedSubview(previewBox); split.setHoldingPriority(.init(260), forSubviewAt: 2)
            if sized { split.layoutSubtreeIfNeeded(); split.setPosition(split.bounds.width - 300, ofDividerAt: 1) }
        } else if !want && previewShown { previewBox.removeFromSuperview() }
        cmds["preview"]?.contentTintColor = want ? .controlAccentColor : nil
        updatePreview()
    }

    // MARK: 移動

    func go(_ l: Location, select: [String] = [], record: Bool = true) {
        if record {
            if index >= 0 { history[index].selected = list.selected.map(\.url.path) }
            if index < 0 || history[index].loc != l {
                history = Array(history.prefix(index + 1)); history.append((l, [])); index += 1
            }
        }
        location = l
        if case .search = l {} else { searchTimer?.invalidate(); search.stringValue = "" }
        address.show(l)
        view.window?.title = l.title
        if let u = l.folder { view.window?.representedURL = nil; search.placeholderString = L("\(Location.name(of: u))の検索", "Search \(Location.name(of: u))") } else { search.placeholderString = L("検索", "Search") }
        tree.sync(l, expand: true)
        watcher = nil; raw = []
        let isPC = l == .pc
        pc.isHidden = !isPC; list.view.isHidden = isPC
        list.setMessage(nil, privacy: false)
        if isPC { token += 1; pc.reload(); list.setItems([], select: nil, search: false, resetScroll: true) }
        else if case .search(let u, let q) = l { list.setItems([], select: nil, search: true, resetScroll: true); runSearch(u, q) }
        else if let u = l.folder {
            watcher = FolderWatcher(u) { [weak self] in self?.reload(); self?.tree.refresh(u) }
            load(u, select: select, reset: true)
        }
        if !(view.window?.firstResponder is TreeView), !isSearching { focusList() }
        updateState()
    }
    private var isSearching: Bool { search.currentEditor() != nil }
    func focusList() { view.window?.makeFirstResponder(location == .pc ? pc.focusView : list.activeView) }

    private(set) var reloads = 0
    private func load(_ u: URL, select: [String]?, reset: Bool) {
        reloads += 1
        // 監視による再読み込みが割り込んでも選択指定を失わないよう、完了まで保持する
        if reset || select != nil { pendingSelect = select.flatMap { $0.isEmpty ? nil : Set($0) } }
        token += 1
        let my = token, hidden = Prefs.showHidden || Trash.contains(u), ext = Prefs.showExtensions, key = Prefs.sortKey, asc = Prefs.sortAscending
        DispatchQueue.global(qos: .userInitiated).async {
            let r = Result { try Lister.list(u, hidden: hidden, ext: ext).sorted(by: key, ascending: asc) }
            DispatchQueue.main.async {
                guard my == self.token else { return }
                switch r {
                case .success(let items):
                    // 監視で呼ばれても内容が同じなら描き直さない(クリックの途中で行が作り直されるのを防ぐ)
                    if !reset, self.pendingSelect == nil, self.renameAfterLoad == nil, items == self.raw { break }
                    self.raw = items
                    self.list.setMessage(items.isEmpty ? (u.path == Trash.home.path ? L("ごみ箱は空です。", "The Trash is empty.") : L("このフォルダーは空です。", "This folder is empty.")) : nil, privacy: false)
                    self.list.showSort(key, asc)
                    self.list.setItems(items, select: self.pendingSelect, search: false, resetScroll: reset)
                    self.pendingSelect = nil
                    if let p = self.renameAfterLoad, items.contains(where: { $0.url.path == p }) { self.renameAfterLoad = nil; self.list.beginRename(p) }
                case .failure(let e): self.loadFailed(u, e)
                }
                self.updateState()
            }
        }
    }
    private func loadFailed(_ u: URL, _ e: Error) {
        if !Naming.exists(u) {
            // 表示中のフォルダーが消えた: 残っている親へ
            var p = u.deletingLastPathComponent()
            while !Naming.exists(p) && p.path != "/" { p = p.deletingLastPathComponent() }
            return go(p.path == "/Volumes" || p.path == "/" ? .pc : .folder(p.clean))
        }
        raw = []; list.setItems([], select: nil, search: false, resetScroll: true)
        let denied = [NSFileReadNoPermissionError].contains((e as NSError).code)
        list.setMessage(denied ? L("“\(Location.name(of: u))” にアクセスする許可がありません。\n\nごみ箱や保護されたフォルダーを表示するには、\nMacExplorer に「フルディスクアクセス」を許可してください。", "MacExplorer does not have permission to access “\(Location.name(of: u))”.\n\nTo show the Trash and protected folders,\nallow Full Disk Access for MacExplorer.") : e.localizedDescription, privacy: denied)
    }
    func reload(select: [String]? = nil) {
        switch location {
        case .pc: pc.reload()
        case .folder(let u): load(u, select: select, reset: false)
        case .search:
            let alive = raw.filter { Naming.exists($0.url) }
            if alive.count != raw.count { raw = alive; list.setItems(alive, select: nil, search: true, resetScroll: false) }
        }
        updateState()
    }
    @objc private func jobFinished() { reload(); if let u = location.folder { tree.refresh(u) } }
    @objc private func prefsChanged() { applyPanes(); if location != .pc { reload() } }
    @objc private func clipChanged() { updateState() }
    @objc private func unmounted(_ n: Notification) {
        guard let v = n.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL, let u = location.folder, (u.path + "/").hasPrefix(v.path + "/") else { return }
        go(.pc)
    }

    @objc func goBack(_ s: Any?) { jump(index - 1) }
    @objc func goForward(_ s: Any?) { jump(index + 1) }
    private func jump(_ i: Int) {
        guard history.indices.contains(i) else { return }
        history[index].selected = list.selected.map(\.url.path); index = i
        go(history[i].loc, select: history[i].selected, record: false)
        if case .search(_, let q) = history[i].loc { search.stringValue = q }
    }
    private var parentLocation: Location? {
        switch location {
        case .pc: return nil
        case .search(let u, _): return .folder(u)
        case .folder(let u):
            return u.path == "/" || u.deletingLastPathComponent().path == "/Volumes" || CloudDrives.root(containing: u.path) == u.path ? .pc : .folder(u.deletingLastPathComponent().clean)
        }
    }
    @objc func goUp(_ s: Any?) { if let p = parentLocation { go(p, select: location.folder.map { [$0.path] } ?? []) } }
    @objc func goHome(_ s: Any?) { go(.folder(FileManager.default.homeDirectoryForCurrentUser.clean)) }
    @objc func goPC(_ s: Any?) { go(.pc) }
    @objc func goTrash(_ s: Any?) { go(.folder(Trash.home)) }
    @objc func refresh(_ s: Any?) { reload() }
    @objc func editAddress(_ s: Any?) { address.beginEditing() }
    @objc func focusSearch(_ s: Any?) { view.window?.makeFirstResponder(search) }

    func goText(_ input: String) {
        var t = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.count > 1, let q = t.first, "\"'".contains(q), t.last == q { t = String(t.dropFirst().dropLast()) }
        if t.isEmpty { return }
        if t.uppercased() == "PC" { return go(.pc) }
        if t.hasPrefix("\\\\") { t = "smb:" + t.replacingOccurrences(of: "\\", with: "/") }
        if let u = URL(string: t), let s = u.scheme?.lowercased(), s != "file" {
            if ["smb", "afp", "nfs", "ftp", "http", "https", "cifs", "vnc"].contains(s) { NSWorkspace.shared.open(u); return }
        }
        var path = t.hasPrefix("file://") ? (URL(string: t)?.path ?? t) : (t as NSString).expandingTildeInPath
        if !path.hasPrefix("/") { path = (location.folder ?? FileManager.default.homeDirectoryForCurrentUser).path + "/" + path }
        let u = URL(fileURLWithPath: path).clean
        guard Naming.exists(u) else { return Jobs.error(L("“\(t)” が見つかりません", "“\(t)” was not found"), L("綴りを確認して、再度実行してください。", "Check the spelling and try again.")) }
        let i = FileItem(u, showExtensions: true)
        i.isDirectory ? go(.folder(u)) : openFile(i)
    }

    // MARK: 検索

    func controlTextDidChange(_ n: Notification) {
        guard n.object as? NSSearchField === search else { return }
        searchTimer?.invalidate()
        searchTimer = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: false) { [weak self] _ in self?.startSearch() }
    }
    func control(_ c: NSControl, textView: NSTextView, doCommandBy s: Selector) -> Bool {
        if s == #selector(insertNewline(_:)) { searchTimer?.invalidate(); startSearch(); focusList(); return true }
        if s == #selector(moveDown(_:)) { focusList(); if list.selectedIndexes.isEmpty, !list.items.isEmpty { list.select([0]) }; return true }
        if s == #selector(cancelOperation(_:)) { search.stringValue = ""; startSearch(); focusList(); return true }
        return false
    }
    private func startSearch() {
        let q = search.stringValue.trimmingCharacters(in: .whitespaces)
        var root = location.folder ?? FileManager.default.homeDirectoryForCurrentUser
        if case .search(let u, let old) = location {
            root = u
            if q.isEmpty { return go(.folder(u)) }
            if q == old { return }
            history[index].loc = .search(u, q); return go(.search(u, q), record: false)
        }
        if !q.isEmpty { go(.search(root, q)) }
    }
    private func runSearch(_ root: URL, _ q: String) {
        token += 1
        let my = token, hidden = Prefs.showHidden, ext = Prefs.showExtensions, key = Prefs.sortKey, asc = Prefs.sortAscending
        status.stringValue = L("検索しています…", "Searching…")
        let like = q.contains("*") || q.contains("?") ? NSPredicate(format: "SELF LIKE[cd] %@", q) : nil
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var found: [FileItem] = [], last = Date(), dirty = false
            func publish(_ end: Bool) {
                let s = found.sorted(by: key, ascending: asc)
                DispatchQueue.main.async {
                    guard let self, my == self.token else { return }
                    self.raw = s; self.list.showSort(key, asc)
                    self.list.setItems(s, select: nil, search: true, resetScroll: false)
                    self.list.setMessage(end && s.isEmpty ? L("検索条件に一致する項目はありません。", "No items match your search.") : nil, privacy: false)
                    self.updateState()
                    if !end { self.status.stringValue = L("検索しています… \(s.count) 個の項目", "Searching… \(counted(s.count, "item"))") }
                    else if s.count >= 5000 { self.status.stringValue = L("5,000 個の項目が見つかったため検索を打ち切りました", "The search was stopped after finding 5,000 items") }
                }
            }
            let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil, options: hidden ? [.skipsPackageDescendants] : [.skipsPackageDescendants, .skipsHiddenFiles], errorHandler: { _, _ in true })
            while let u = e?.nextObject() as? URL {
                guard let self, my == self.token else { return }
                autoreleasepool {
                    let n = Naming.shownName(u.lastPathComponent).precomposedStringWithCanonicalMapping
                    if like?.evaluate(with: n) ?? n.localizedStandardContains(q) { found.append(FileItem(u.clean, showExtensions: ext)); dirty = true }
                }
                if dirty, Date().timeIntervalSince(last) > 0.4 { last = Date(); dirty = false; publish(false) }
                if found.count >= 5000 { break }
            }
            publish(true)
        }
    }

    // MARK: 開く

    private var delegate: AppDelegate { NSApp.delegate as! AppDelegate }
    func openTab(_ l: Location) { delegate.open(l, tabOf: view.window) }
    func openWindow(_ l: Location) { delegate.open(l, tabOf: nil) }

    func open(_ items: [FileItem], newTab: Bool) {
        if items.count > 10 {
            let a = NSAlert(); a.messageText = L("\(items.count) 個の項目をすべて開きますか？", "Open all \(items.count) items?"); a.addButton(withTitle: L("開く", "Open")); a.addButton(withTitle: L("キャンセル", "Cancel"))
            guard a.runModal() == .alertFirstButtonReturn else { return }
        }
        var first = !newTab && items.count == 1
        for i in items {
            var dir: URL?
            if i.isAlias {
                guard let t = try? URL(resolvingAliasFileAt: i.url) else { Jobs.error(L("リンク先を開けません", "The original item could not be opened"), L("“\(i.shown)” のリンク先が見つかりません。削除されたか、別の場所に移された可能性があります。", "The original item for “\(i.shown)” was not found. It may have been deleted or moved.")); continue }
                let x = FileItem(t.clean, showExtensions: true); if x.isFolder { dir = x.url } else { openFile(x); continue }
            } else if i.isFolder { dir = i.isSymlink ? i.url.resolvingSymlinksInPath().clean : i.url.clean }
            if let d = dir { if first { go(.folder(d)); first = false } else { openTab(.folder(d)) } } else { openFile(i) }
        }
    }
    private func openFile(_ i: FileItem) {
        trace("OPEN開始")
        defer { trace("OPEN呼び出し戻り") }
        NSWorkspace.shared.open(i.url, configuration: NSWorkspace.OpenConfiguration()) { _, e in
            trace("OPEN完了")
            if let e { DispatchQueue.main.async { Jobs.error(L("“\(i.shown)” を開けません", "“\(i.shown)” could not be opened"), e.localizedDescription) } }
        }
    }

    // MARK: 状態表示

    func selectionChanged() {
        updateState(selectionOnly: true); updatePreview()
        if QLPreviewPanel.sharedPreviewPanelExists(), let p = QLPreviewPanel.shared(), p.isVisible, p.dataSource === self { p.reloadData() }
    }
    private func updateState(selectionOnly: Bool = false) {
        guard isViewLoaded, back != nil else { return }
        let sel = list.selected, n = list.items.count
        back.isEnabled = index > 0; forward.isEnabled = index < history.count - 1; up.isEnabled = parentLocation != nil
        for k in ["cut", "copy", "rename", "delete"] { cmds[k]?.isEnabled = !sel.isEmpty }
        cmds["batch"]?.isEnabled = canBatchRename
        cmds["new"]?.isEnabled = location.folder != nil; cmds["paste"]?.isEnabled = location.folder != nil && FileClipboard.hasFiles
        cmds["sort"]?.isEnabled = location != .pc; cmds["view"]?.isEnabled = location != .pc
        for b in modeButtons { b.contentTintColor = b.tag == list.mode.rawValue ? .controlAccentColor : nil; b.isEnabled = location != .pc }
        if location == .pc { status.stringValue = L("\(pc.tiles.count) 個の項目", "\(counted(pc.tiles.count, "item"))"); space.stringValue = ""; return }
        var s = L("\(n) 個の項目", "\(counted(n, "item"))")
        if !sel.isEmpty {
            s += L("　|　\(sel.count) 個の項目を選択", "　|　\(sel.count) selected")
            if sel.allSatisfy({ $0.size != nil }) { s += "　" + Fmt.bytes(sel.reduce(0) { $0 + ($1.size ?? 0) }) }
        }
        status.stringValue = s
        if selectionOnly { return }
        if let u = location.folder, let f = try? u.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity { space.stringValue = L("空き領域 \(Fmt.bytes(Int64(f)))", "\(Fmt.bytes(Int64(f))) free") } else { space.stringValue = "" }
    }
    private func updatePreview() {
        guard previewShown else { preview?.previewItem = nil; return }
        if preview == nil, let p = QLPreviewView(frame: previewBox.bounds, style: .normal) {
            p.autoresizingMask = [.width, .height]; p.shouldCloseWithWindow = true; previewBox.addSubview(p); preview = p
        }
        let s = list.selected
        preview?.previewItem = s.count == 1 ? s[0].url as NSURL : nil
    }

    // MARK: コマンド

    private var targets: [FileItem] { list.selected }
    private var urls: [URL] { targets.map(\.url) }
    private func textEditor() -> NSTextView? { view.window?.firstResponder as? NSTextView }

    @objc func cut(_ s: Any?) { if !urls.isEmpty { FileClipboard.write(urls, cut: true) } }
    @objc func copy(_ s: Any?) {
        if location == .pc, let u = pc.selectedURL { FileClipboard.write([u], cut: false) } else if !urls.isEmpty { FileClipboard.write(urls, cut: false) }
    }
    @objc func paste(_ s: Any?) { if let d = location.folder { paste(into: d, move: false) } }
    @objc func pasteMove(_ s: Any?) { if let d = location.folder { paste(into: d, move: true) } }
    private func paste(into d: URL, move: Bool) {
        let c = FileClipboard.read()
        guard !c.urls.isEmpty else { NSSound.beep(); return }
        let mv = c.cut || move
        Jobs.shared.transfer(mv ? .move : .copy, c.urls, to: d, window: view.window) { [weak self] r in
            if c.cut && !r.isEmpty { FileClipboard.clearCut() }
            self?.selectResults(r, in: d)
        }
    }
    private func selectResults(_ r: [URL], in d: URL) { if location.folder?.path == d.path, !r.isEmpty { reload(select: r.map(\.path)) } }
    @objc func pasteShortcut(_ s: Any?) { if let d = location.folder { makeShortcuts(FileClipboard.read().urls, in: d) } }
    private func makeShortcuts(_ u: [URL], in d: URL) {
        var made: [URL] = []
        for x in u {
            let stem = Naming.split(x.lastPathComponent, isFolder: FileItem(x, showExtensions: true).isFolder).stem
            let out = Naming.unique(in: d, name: stem + L(" - ショートカット", " - Shortcut"))
            do {
                let b = try x.bookmarkData(options: .suitableForBookmarkFile, includingResourceValuesForKeys: nil, relativeTo: nil)
                try URL.writeBookmarkData(b, to: out); Jobs.shared.recordCreated(out, L("ショートカットの作成", "Create Shortcut")); made.append(out)
            } catch { Jobs.error(L("ショートカットを作成できません", "The shortcut could not be created"), error.localizedDescription); break }
        }
        selectResults(made, in: d)
    }
    @objc func deleteItem(_ s: Any?) { Jobs.shared.trash(urls, window: view.window) }
    @objc func deleteForever(_ s: Any?) { if !urls.isEmpty { Jobs.shared.deletePermanently(urls, window: view.window) } }
    @objc func renameItem(_ s: Any?) { list.beginRename() }
    func commitRename(_ i: FileItem, to name: String) {
        let sel = urls, all = sel.count > 1 && sel.contains(i.url) ? sel : [i.url]
        let r = Jobs.shared.rename(all, to: name)
        if case .search = location { raw = []; let l = location; go(l, record: false) } else if !r.isEmpty { reload(select: r.map(\.path)) }
    }
    /// 選択した項目、何も選んでいなければ表示中のファイルすべてが対象
    private var batchTargets: [URL] {
        if location == .pc || location.folder.map(Trash.contains) ?? false { return [] }
        return targets.isEmpty ? list.items.filter { !$0.isFolder }.map(\.url) : urls
    }
    private var canBatchRename: Bool { location != .pc && !(location.folder.map(Trash.contains) ?? false) && (!list.selected.isEmpty || list.items.contains { !$0.isFolder }) }
    @objc func batchRename(_ s: Any?) {
        let u = batchTargets
        guard !u.isEmpty else { NSSound.beep(); return }
        BatchRenameWindow.show(u, near: view.window) { [weak self] r in
            guard let self else { return }
            if case .search = location { raw = []; go(location, record: false) } else { reload(select: r.map(\.path)) }
            view.window?.makeKeyAndOrderFront(nil)
        }
    }
    @objc func newFolder(_ s: Any?) { create(L("新しいフォルダー", "New Folder"), folder: true) }
    @objc func newTextFile(_ s: Any?) { create(L("新しいテキスト ドキュメント.txt", "New Text Document.txt"), folder: false) }
    private func create(_ name: String, folder: Bool) {
        guard let d = location.folder else { NSSound.beep(); return }
        let u = Naming.unique(in: d, name: name, isFolder: folder)
        do {
            if folder { try FileManager.default.createDirectory(at: u, withIntermediateDirectories: false) } else { try Data().write(to: u, options: .withoutOverwriting) }
        } catch { return Jobs.error(L("“\(Location.name(of: d))” に作成できません", "The item could not be created in “\(Location.name(of: d))”"), error.localizedDescription) }
        Jobs.shared.recordCreated(u, L("新規作成", "New"))
        renameAfterLoad = u.path
        reload(select: [u.path])
    }
    @objc func openItem(_ s: Any?) { if location == .pc { if let u = pc.selectedURL { go(.folder(u.clean)) } } else if !targets.isEmpty { open(targets, newTab: false) } }
    @objc func showProperties(_ s: Any?) {
        if location == .pc { if let u = pc.selectedURL { PropertiesWindow.show([u]) } }
        else if !urls.isEmpty { PropertiesWindow.show(urls) } else if let d = location.folder { PropertiesWindow.show([d]) }
    }
    @objc func undoOp(_ s: Any?) { if let t = textEditor() { t.undoManager?.undo() } else { Jobs.shared.undo { [weak self] in self?.reload(select: $0.map(\.path)) } } }
    @objc func redoOp(_ s: Any?) { if let t = textEditor() { t.undoManager?.redo() } else { Jobs.shared.redo { [weak self] in self?.reload(select: $0.map(\.path)) } } }
    @objc func invertSelection(_ s: Any?) { list.invertSelection() }
    @objc func copyPath(_ s: Any?) {
        let u = urls.isEmpty ? [location.folder ?? pc.selectedURL].compactMap { $0 } : urls
        if !u.isEmpty { FileClipboard.copyText(u.map(\.path).joined(separator: "\n")) }
    }
    @objc func openTerminal(_ s: Any?) { if let d = location.folder { terminal(d) } }
    private func terminal(_ d: URL) {
        guard let t = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") else { return }
        NSWorkspace.shared.open([d], withApplicationAt: t, configuration: NSWorkspace.OpenConfiguration())
    }
    @objc func compress(_ s: Any?) {
        let u = urls; guard !u.isEmpty, let d = location.folder ?? u.first?.deletingLastPathComponent() else { return }
        Jobs.shared.background(L("ZIP ファイルに圧縮しています…", "Compressing to a ZIP file…"), window: view.window, { try Archive.compress(u, in: d) }) { [weak self] in self?.selectResults([$0], in: d) }
    }
    @objc func extractAll(_ s: Any?) {
        for u in urls where Archive.canExtract(u) {
            let d = u.deletingLastPathComponent()
            Jobs.shared.background(L("“\(u.lastPathComponent)” を展開しています…", "Extracting “\(u.lastPathComponent)”…"), window: view.window, { try Archive.extract(u, in: d) }) { [weak self] in self?.selectResults([$0], in: d) }
        }
    }
    @objc func newTab(_ s: Any?) { openTab(location.folder.map { .folder($0) } ?? .pc) }
    @objc func newWindow(_ s: Any?) { openWindow(location.folder.map { .folder($0) } ?? .pc) }
    @objc func togglePreview(_ s: Any?) { Prefs.toggle("showPreview") }
    @objc func quickMode(_ b: NSButton) { setMode(ViewMode(rawValue: b.tag)!) }
    @objc func menuMode(_ i: NSMenuItem) { setMode(ViewMode(rawValue: i.tag)!) }
    private func setMode(_ m: ViewMode) { Prefs.viewMode = m; list.setMode(m); focusList(); updateState() }
    func sort(by k: SortKey) { setSort(k, Prefs.sortKey == k ? !Prefs.sortAscending : k == .name || k == .kind) }
    private func setSort(_ k: SortKey, _ asc: Bool) {
        Prefs.sortKey = k; Prefs.sortAscending = asc
        if raw.isEmpty { return reload() }  // 読み込み中: 新しい順序で読み直す
        raw = raw.sorted(by: k, ascending: asc); list.showSort(k, asc)
        var isSearch = false; if case .search = location { isSearch = true }
        list.setItems(raw, select: nil, search: isSearch, resetScroll: false)
    }
    private func restoreFromTrash(_ items: [FileItem]) {
        for i in items {
            guard let o = TrashLog.origin(i.url) else { continue }
            do { try FileManager.default.moveItem(at: i.url, to: Naming.unique(in: o.deletingLastPathComponent(), name: o.lastPathComponent, isFolder: i.isFolder)) }
            catch { Jobs.error(L("“\(i.shown)” を元に戻せません", "“\(i.shown)” could not be restored"), error.localizedDescription); break }
        }
        NotificationCenter.default.post(name: Jobs.finished, object: nil)
    }

    func performDrop(_ info: NSDraggingInfo, to d: URL, op: NSDragOperation) -> Bool {
        guard op != [] else { return false }
        let u = DropRules.urls(info), w = view.window
        if u.isEmpty {
            let ps = info.draggingPasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self]) as? [NSFilePromiseReceiver] ?? []
            let q = OperationQueue()
            for p in ps { p.receivePromisedFiles(atDestination: d, options: [:], operationQueue: q) { _, e in
                DispatchQueue.main.async { if let e { Jobs.error(L("ファイルを受け取れませんでした", "The file could not be received"), e.localizedDescription) } else { self.reload() } } } }
            return !ps.isEmpty
        }
        DispatchQueue.main.async {
            if op == .link { self.makeShortcuts(u, in: d) }
            else { Jobs.shared.transfer(op == .copy ? .copy : .move, u, to: d, window: w) { [weak self] r in self?.selectResults(r, in: d) } }
        }
        return true
    }

    // MARK: メニュー

    @objc private func newMenu(_ b: NSButton) { drop(b) { self.fillNew($0) } }
    @objc private func sortMenu(_ b: NSButton) { drop(b) { self.fillSort($0) } }
    @objc private func viewMenu(_ b: NSButton) { drop(b) { self.fillView($0) } }
    private func drop(_ b: NSButton, _ f: (NSMenu) -> Void) { let m = NSMenu(); f(m); m.popUp(positioning: nil, at: NSPoint(x: 0, y: b.isFlipped ? b.bounds.maxY + 4 : -4), in: b) }
    private func fillNew(_ m: NSMenu) {
        m.add(L("フォルダー", "Folder"), symbol: "folder") { self.newFolder(nil) }
        m.add(L("テキスト ドキュメント", "Text Document"), symbol: "doc.text") { self.newTextFile(nil) }
    }
    private func fillSort(_ m: NSMenu) {
        for k in SortKey.allCases { m.add(k.title, on: Prefs.sortKey == k) { self.setSort(k, Prefs.sortAscending) } }
        m.line()
        m.add(L("昇順", "Ascending"), on: Prefs.sortAscending) { self.setSort(Prefs.sortKey, true) }
        m.add(L("降順", "Descending"), on: !Prefs.sortAscending) { self.setSort(Prefs.sortKey, false) }
    }
    private func fillView(_ m: NSMenu) {
        for v in ViewMode.allCases { m.add(v.title, symbol: v.symbol, on: list.mode == v) { self.setMode(v) } }
        m.line()
        for (t, k) in [(L("ナビゲーション ウィンドウ", "Navigation Pane"), "showTree"), (L("プレビュー ウィンドウ", "Preview Pane"), "showPreview"), (L("ステータス バー", "Status Bar"), "showStatus"), (L("ファイル名拡張子", "File Name Extensions"), "showExt"), (L("隠しファイル", "Hidden Files"), "showHidden")] {
            m.add(t, on: Prefs.flag(k)) { Prefs.toggle(k) }
        }
    }

    func menu(for items: [FileItem]) -> NSMenu {
        let m = NSMenu()
        guard let f = items.first else { // 背景
            m.submenu(L("表示", "View"), symbol: "square.grid.2x2") { fillView($0) }
            m.submenu(L("並べ替え", "Sort"), symbol: "arrow.up.arrow.down") { fillSort($0) }
            m.add(L("最新の情報に更新", "Refresh"), symbol: "arrow.clockwise") { self.reload() }
            guard let d = location.folder else { return m }
            m.line()
            if d.path == Trash.home.path { m.add(L("ごみ箱を空にする", "Empty Trash"), symbol: "trash.slash", enabled: !list.items.isEmpty) { Jobs.shared.emptyTrash(window: self.view.window) }; return m }
            m.add(L("貼り付け", "Paste"), symbol: "doc.on.clipboard", enabled: FileClipboard.hasFiles) { self.paste(nil) }
            m.add(L("ショートカットを貼り付け", "Paste Shortcut"), enabled: FileClipboard.hasFiles) { self.pasteShortcut(nil) }
            if let u = Jobs.shared.undoStack.last { m.add(L("元に戻す - \(u.title)", "Undo - \(u.title)"), symbol: "arrow.uturn.backward") { self.undoOp(nil) } }
            m.line()
            m.submenu(L("新規作成", "New"), symbol: "plus.circle") { fillNew($0) }
            m.line()
            m.add(L("ターミナルで開く", "Open in Terminal"), symbol: "terminal") { self.terminal(d) }
            m.add(L("パスのコピー", "Copy as Path")) { FileClipboard.copyText(d.path) }
            m.line()
            m.add(L("プロパティ", "Properties"), symbol: "info.circle") { PropertiesWindow.show([d]) }
            return m
        }
        let one = items.count == 1, u = items.map(\.url)
        if Trash.contains(f.url) {
            m.add(L("元に戻す", "Restore"), symbol: "arrow.uturn.backward", enabled: items.contains { TrashLog.origin($0.url) != nil }) { self.restoreFromTrash(items) }
            m.add(L("切り取り", "Cut"), symbol: "scissors") { self.cut(nil) }
            m.line(); m.add(L("完全に削除", "Delete Permanently"), symbol: "trash") { self.deleteForever(nil) }
            m.line(); m.add(L("プロパティ", "Properties"), symbol: "info.circle") { self.showProperties(nil) }
            return m
        }
        m.add(L("開く", "Open")) { self.open(items, newTab: false) }.attributedTitle = NSAttributedString(string: L("開く", "Open"), attributes: [.font: NSFont.boldSystemFont(ofSize: 0)])
        if items.allSatisfy(\.isFolder) {
            m.add(L("新しいタブで開く", "Open in New Tab"), symbol: "plus.rectangle.on.rectangle") { self.open(items, newTab: true) }
            if one {
                m.add(L("新しいウィンドウで開く", "Open in New Window"), symbol: "macwindow.badge.plus") { self.openWindow(.folder(f.url.clean)) }
                let pinned = Prefs.pinned.contains { $0.path == f.url.path }
                m.add(pinned ? L("クイック アクセスからピン留めを外す", "Unpin from Quick Access") : L("クイック アクセスにピン留めする", "Pin to Quick Access"), symbol: "pin") { pinned ? Prefs.pinned.removeAll { $0.path == f.url.path } : Prefs.pinned.append(f.url.clean) }
                m.add(L("ターミナルで開く", "Open in Terminal"), symbol: "terminal") { self.terminal(f.url) }
            }
        } else {
            if one && f.isPackage { m.add(L("パッケージの内容を表示", "Show Package Contents"), symbol: "shippingbox") { self.go(.folder(f.url.clean)) } }
            if !f.isPackage { m.submenu(L("プログラムから開く", "Open With"), symbol: "arrow.up.forward.app") { openWith($0, u) } }
        }
        if case .search = location, one { m.add(L("ファイルの場所を開く", "Open File Location"), symbol: "folder") { self.go(.folder(f.url.deletingLastPathComponent().clean), select: [f.url.path]) } }
        m.line()
        m.add(L("プレビュー (クイックルック)", "Preview (Quick Look)"), symbol: "eye") { self.quickLook() }
        m.add(L("共有…", "Share…"), symbol: "square.and.arrow.up") { self.share(u) }
        if items.allSatisfy({ Archive.canExtract($0.url) }) { m.add(L("すべて展開", "Extract All"), symbol: "archivebox") { self.extractAll(nil) } }
        m.add(L("ZIP ファイルに圧縮する", "Compress to ZIP File"), symbol: "doc.zipper") { self.compress(nil) }
        m.line()
        m.add(L("切り取り", "Cut"), symbol: "scissors") { self.cut(nil) }
        m.add(L("コピー", "Copy"), symbol: "doc.on.doc") { self.copy(nil) }
        if one && f.isFolder { m.add(L("貼り付け", "Paste"), symbol: "doc.on.clipboard", enabled: FileClipboard.hasFiles) { self.paste(into: f.url, move: false) } }
        m.add(L("パスのコピー", "Copy as Path")) { self.copyPath(nil) }
        m.line()
        m.add(L("ショートカットの作成", "Create Shortcut"), symbol: "arrow.up.right.square") { self.makeShortcuts(u, in: self.location.folder ?? f.url.deletingLastPathComponent()) }
        m.add(L("削除", "Delete"), symbol: "trash") { self.deleteItem(nil) }
        m.add(L("名前の変更", "Rename"), symbol: "character.cursor.ibeam") { self.renameItem(nil) }
        m.add(L("名前の一括変更…", "Batch Rename…"), symbol: "textformat.123") { self.batchRename(nil) }
        m.line()
        m.add(L("プロパティ", "Properties"), symbol: "info.circle") { self.showProperties(nil) }
        return m
    }
    private func openWith(_ m: NSMenu, _ u: [URL]) {
        let def = NSWorkspace.shared.urlForApplication(toOpen: u[0])
        var apps = NSWorkspace.shared.urlsForApplications(toOpen: u[0])
        if let d = def { apps.removeAll { $0 == d }; apps.insert(d, at: 0) }
        func run(_ a: URL) { NSWorkspace.shared.open(u, withApplicationAt: a, configuration: NSWorkspace.OpenConfiguration()) { _, e in if let e { DispatchQueue.main.async { Jobs.error(L("開けません", "The item could not be opened"), e.localizedDescription) } } } }
        for a in apps.prefix(25) {
            let i = m.add(Location.name(of: a) + (a == def ? L(" (既定)", " (default)") : "")) { run(a) }
            let im = Icons.icon(path: a.path).copy() as! NSImage; im.size = NSSize(width: 16, height: 16); i.image = im
        }
        m.line()
        m.add(L("別のプログラムを選択…", "Choose Another App…")) {
            let p = NSOpenPanel(); p.directoryURL = URL(fileURLWithPath: "/Applications"); p.allowedContentTypes = [.application]
            if p.runModal() == .OK, let a = p.url { run(a) }
        }
    }
    /// ツリーと PC 画面のフォルダー用メニュー
    private func folderMenu(_ u: URL) -> NSMenu {
        let m = NSMenu(), c = u.clean
        m.add(L("開く", "Open")) { self.go(.folder(c)) }
        m.add(L("新しいタブで開く", "Open in New Tab"), symbol: "plus.rectangle.on.rectangle") { self.openTab(.folder(c)) }
        m.add(L("新しいウィンドウで開く", "Open in New Window"), symbol: "macwindow.badge.plus") { self.openWindow(.folder(c)) }
        let pinned = Prefs.pinned.contains { $0.path == c.path }
        m.add(pinned ? L("クイック アクセスからピン留めを外す", "Unpin from Quick Access") : L("クイック アクセスにピン留めする", "Pin to Quick Access"), symbol: "pin") { pinned ? Prefs.pinned.removeAll { $0.path == c.path } : Prefs.pinned.append(c) }
        m.line()
        m.add(L("コピー", "Copy"), symbol: "doc.on.doc") { FileClipboard.write([c], cut: false) }
        m.add(L("貼り付け", "Paste"), symbol: "doc.on.clipboard", enabled: FileClipboard.hasFiles) { self.paste(into: c, move: false) }
        m.add(L("パスのコピー", "Copy as Path")) { FileClipboard.copyText(c.path) }
        m.add(L("ターミナルで開く", "Open in Terminal"), symbol: "terminal") { self.terminal(c) }
        if c.deletingLastPathComponent().path == "/Volumes" {
            m.line()
            m.add(L("取り出し", "Eject"), symbol: "eject") {
                DispatchQueue.global().async { do { try NSWorkspace.shared.unmountAndEjectDevice(at: c) } catch { DispatchQueue.main.async { Jobs.error(L("“\(c.lastPathComponent)” を取り出せません", "“\(c.lastPathComponent)” could not be ejected"), error.localizedDescription) } } }
            }
        }
        m.line()
        m.add(L("プロパティ", "Properties"), symbol: "info.circle") { PropertiesWindow.show([c]) }
        return m
    }
    private func share(_ u: [URL]) {
        let r = list.screenRect(u[0].path), v = list.view
        let at = r == .zero ? NSRect(x: 20, y: v.bounds.midY, width: 1, height: 1) : v.convert(view.window!.convertFromScreen(r), from: nil)
        NSSharingServicePicker(items: u).show(relativeTo: at, of: v, preferredEdge: .maxX)
    }

    // MARK: クイックルック

    func quickLook() {
        guard let p = QLPreviewPanel.shared() else { return }
        if QLPreviewPanel.sharedPreviewPanelExists() && p.isVisible { p.orderOut(nil) } else if !urls.isEmpty { p.makeKeyAndOrderFront(nil) }
    }
    override func acceptsPreviewPanelControl(_ p: QLPreviewPanel!) -> Bool { true }
    override func beginPreviewPanelControl(_ p: QLPreviewPanel!) { p.dataSource = self; p.delegate = self }
    override func endPreviewPanelControl(_ p: QLPreviewPanel!) { p.dataSource = nil; p.delegate = nil }
    func numberOfPreviewItems(in p: QLPreviewPanel!) -> Int { urls.count }
    func previewPanel(_ p: QLPreviewPanel!, previewItemAt i: Int) -> QLPreviewItem! { let u = urls; return u.indices.contains(i) ? u[i] as NSURL : nil }
    func previewPanel(_ p: QLPreviewPanel!, handle e: NSEvent!) -> Bool {
        if e.type == .keyDown, (123...126).contains(Int(e.keyCode)) { list.activeView.keyDown(with: e); return true }
        return false
    }
    func previewPanel(_ p: QLPreviewPanel!, sourceFrameOnScreenFor i: QLPreviewItem!) -> NSRect { i.previewItemURL.map { list.screenRect($0.path) } ?? .zero }

    // MARK: キーボード(Windows 互換)

    func handleListKey(_ e: NSEvent) -> Bool {
        guard e.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return false }
        switch e.keyCode {
        case 36, 76: openItem(nil)
        case 49: quickLook()
        case 51: goBack(nil)
        case 53: if FileClipboard.hasFiles { FileClipboard.clearCut() }; list.select([], scroll: false)
        default: return false
        }
        return true
    }

    /// ウィンドウ全体のショートカット。処理したら true。
    func shortcut(_ e: NSEvent) -> Bool {
        let f = e.modifierFlags.intersection([.command, .control, .option, .shift])
        let ch = e.charactersIgnoringModifiers?.lowercased() ?? ""
        if let t = textEditor() {
            if t.hasMarkedText() { return false }
            if f == .control {
                let map: [String: Selector] = ["c": #selector(NSText.copy(_:)), "x": #selector(NSText.cut(_:)), "v": #selector(NSText.paste(_:)), "a": #selector(NSText.selectAll(_:))]
                if let s = map[ch] { return t.tryToPerform(s, with: nil) }
                if ch == "z" { t.undoManager?.undo(); return true }
            }
            return false
        }
        let shift = f.contains(.shift)
        switch (f.subtracting(.shift), e.keyCode) {
        case ([], 120): shift ? batchRename(nil) : renameItem(nil)
        case ([], 99): focusSearch(nil)
        case ([], 118), ([.option], 2): editAddress(nil)
        case ([], 96): refresh(nil)
        case ([], 103): view.window?.toggleFullScreen(nil)
        case ([], 117): shift ? deleteForever(nil) : deleteItem(nil)
        case ([.command], 51): shift ? deleteForever(nil) : deleteItem(nil)
        case ([.option], 36): showProperties(nil)
        case ([.option], 126): goUp(nil)
        case ([.option], 123): goBack(nil)
        case ([.option], 124): goForward(nil)
        case ([.option], 115): goHome(nil)
        case ([.option], 35): togglePreview(nil)
        case ([.control], _):
            switch ch {
            case "c" where shift: copyPath(nil)
            case "c": copy(nil)
            case "x": cut(nil)
            case "v": paste(nil)
            case "z": undoOp(nil)
            case "y": redoOp(nil)
            case "a": list.selectAllItems()
            case "d": deleteItem(nil)
            case "n": shift ? newFolder(nil) : newWindow(nil)
            case "t": newTab(nil)
            case "w": view.window?.performClose(nil)
            case "f", "e": focusSearch(nil)
            case "l": editAddress(nil)
            case "r": refresh(nil)
            case "h": Prefs.toggle("showHidden")
            default:
                // Ctrl+Shift+1…6 で表示方法の切り替え(配列に依存しないよう keyCode で判定)
                if shift, let i = [18, 19, 20, 21, 23, 22].firstIndex(of: Int(e.keyCode)) { setMode(ViewMode(rawValue: i)!) } else { return false }
            }
        default: return false
        }
        return true
    }

    func validate(_ a: Selector?) -> Bool {
        let has = !list.selected.isEmpty, dir = location.folder != nil
        switch a {
        case #selector(cut(_:)), #selector(renameItem(_:)), #selector(deleteItem(_:)), #selector(deleteForever(_:)), #selector(compress(_:)): return has
        case #selector(batchRename(_:)): return canBatchRename
        case #selector(copy(_:)), #selector(openItem(_:)): return has || location == .pc && pc.selectedURL != nil
        case #selector(extractAll(_:)): return has && list.selected.contains { Archive.canExtract($0.url) }
        case #selector(paste(_:)), #selector(pasteMove(_:)), #selector(pasteShortcut(_:)): return dir && FileClipboard.hasFiles
        case #selector(newFolder(_:)), #selector(newTextFile(_:)), #selector(openTerminal(_:)): return dir
        case #selector(goBack(_:)): return index > 0
        case #selector(goForward(_:)): return index < history.count - 1
        case #selector(goUp(_:)): return parentLocation != nil
        case #selector(undoOp(_:)): return textEditor() != nil || !Jobs.shared.undoStack.isEmpty
        case #selector(redoOp(_:)): return textEditor() != nil || !Jobs.shared.redoStack.isEmpty
        default: return true
        }
    }
}

extension Browser: NSMenuItemValidation, NSMenuDelegate {
    func validateMenuItem(_ i: NSMenuItem) -> Bool {
        if i.action == #selector(menuMode(_:)) { i.state = list.mode.rawValue == i.tag ? .on : .off; return location != .pc }
        if i.action == #selector(undoOp(_:)), textEditor() == nil { i.title = L("元に戻す", "Undo") + (Jobs.shared.undoStack.last.map { " - " + $0.title } ?? "") }
        return validate(i.action)
    }
    /// 戻る／進むボタンの右クリックで履歴一覧
    func menuNeedsUpdate(_ m: NSMenu) {
        m.removeAllItems()
        let r = m === back.menu ? Array((0..<max(0, index)).reversed()) : Array((index + 1)..<max(index + 1, history.count))
        for i in r.prefix(15) { m.add(history[i].loc.title) { self.jump(i) } }
    }
}
