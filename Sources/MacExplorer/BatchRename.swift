import AppKit
import ExplorerCore
import RenameCore

/// 名前の一括変更ダイアログ。左で変更内容を決め、右の一覧で結果を確かめてから実行する。
final class BatchRenameWindow: NSObject, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate {
    typealias Item = RenameCore.FileItem
    typealias Key = RenameCore.SortKey

    /// Ctrl+C / X / V / A / Z を文字欄で使えるようにし、Del で一覧から外す
    private final class Panel: NSWindow {
        weak var owner: BatchRenameWindow?
        override func sendEvent(_ e: NSEvent) {
            if e.type == .keyDown {
                let f = e.modifierFlags.intersection([.command, .control, .option, .shift]), ch = e.charactersIgnoringModifiers?.lowercased() ?? ""
                if let t = firstResponder as? NSTextView {
                    let map: [String: Selector] = ["c": #selector(NSText.copy(_:)), "x": #selector(NSText.cut(_:)), "v": #selector(NSText.paste(_:)), "a": #selector(NSText.selectAll(_:))]
                    if !t.hasMarkedText() {
                        if f == .control, let s = map[ch], t.tryToPerform(s, with: nil) { return }
                        if f == .control || f == .command, ch == "z" { t.undoManager?.undo(); return }
                    }
                } else if firstResponder === owner?.table, f.isEmpty, e.keyCode == 117 || e.keyCode == 51 { owner?.removeRows(); return }
            }
            super.sendEvent(e)
        }
    }

    private static var open: Set<BatchRenameWindow> = []
    static func show(_ urls: [URL], near host: NSWindow?, done: @escaping ([URL]) -> Void) {
        let w = BatchRenameWindow(urls, done); open.insert(w)
        if let h = host { w.window.setFrameOrigin(NSPoint(x: h.frame.midX - w.window.frame.width / 2, y: h.frame.midY - w.window.frame.height / 2)); w.window.constrainToScreen() } else { w.window.center() }
        w.window.makeKeyAndOrderFront(nil)
    }

    private let sources: [URL], done: ([URL]) -> Void
    private var excluded: Set<String> = []
    private var items: [Item] = [], listing: [String: Set<String>] = [:]
    private(set) var rows: [PlanRow] = []
    private(set) var rule = RenameRule(), key = Key.manual, ascending = true
    private var mode = FolderMode.itself
    private var generation = 0, reading = false, closed = false
    private(set) var busy = false

    private let window = Panel(contentRect: NSRect(x: 0, y: 0, width: 1020, height: 600), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: true)
    let table = NSTableView()
    private let status = NSTextField(labelWithString: "")
    private var keep: NSButton!, replace: NSButton!, number: NSButton!, restart: NSButton!, run: NSButton!, sortButton: NSButton!
    private let newBase = NSTextField(), find = NSTextField(), replacement = NSTextField(), prefix = NSTextField(), suffix = NSTextField()
    private let start = NSTextField(), digits = NSTextField(), separator = NSTextField()
    private let startStep = NSStepper(), digitStep = NSStepper()
    private let position = NSPopUpButton(), target = NSPopUpButton()
    private var optionViews: [NSView] = []
    private static let rowType = NSPasteboard.PasteboardType("jp.local.macexplorer.renamerow")

    private init(_ urls: [URL], _ done: @escaping ([URL]) -> Void) {
        sources = urls; self.done = done
        super.init()
        window.owner = self; window.delegate = self; window.isReleasedWhenClosed = false
        window.title = L("名前の一括変更", "Batch Rename"); window.minSize = NSSize(width: 820, height: 480); window.tabbingMode = .disallowed
        build(); syncFields(); load()
    }

    // MARK: 画面構成

    private func build() {
        func label(_ s: String, bold: Bool = false) -> NSTextField { let l = NSTextField(labelWithString: s); if bold { l.font = .boldSystemFont(ofSize: 13) }; return l }
        func field(_ f: NSTextField, _ name: String, _ hint: String, _ w: CGFloat = 158) -> NSTextField {
            f.placeholderString = hint; f.delegate = self; f.setAccessibilityLabel(name); f.widthAnchor.constraint(equalToConstant: w).isActive = true
            f.cell?.isScrollable = true; f.cell?.wraps = false; return f
        }
        func stepper(_ s: NSStepper, _ lo: Int, _ hi: Int) -> NSStepper {
            s.minValue = Double(lo); s.maxValue = Double(hi); s.valueWraps = false; s.target = self; s.action = #selector(stepped(_:)); return s
        }
        func pair(_ a: NSView, _ b: NSView) -> NSStackView { let s = NSStackView(views: [a, b]); s.spacing = 4; return s }
        keep = NSButton(radioButtonWithTitle: L("元の名前を残す", "Keep original name"), target: self, action: #selector(baseChanged(_:)))
        replace = NSButton(radioButtonWithTitle: L("新しい名前にする", "Use a new name"), target: self, action: #selector(baseChanged(_:)))
        number = NSButton(checkboxWithTitle: L("連番を付ける", "Add numbers"), target: self, action: #selector(changed))
        restart = NSButton(checkboxWithTitle: L("フォルダーごとに振り直す", "Restart in each folder"), target: self, action: #selector(changed))
        position.addItems(withTitles: [L("名前の前", "Before name"), L("名前の後", "After name")]); position.target = self; position.action = #selector(changed); position.setAccessibilityLabel(L("連番の位置", "Number position"))

        func group(_ title: String, _ content: [[NSView]]) -> NSView {
            let g = NSGridView(views: content); g.rowSpacing = 7; g.columnSpacing = 8; g.rowAlignment = .firstBaseline
            g.column(at: 0).width = isJapanese ? 84 : 88   // 3 つの組の入力欄を縦にそろえる
            for (i, r) in content.enumerated() where r.count == 2 && r[1] === NSGridCell.emptyContentView { g.mergeCells(inHorizontalRange: NSRange(location: 0, length: 2), verticalRange: NSRange(location: i, length: 1)) }
            let s = NSStackView(views: [label(title, bold: true), g]); s.orientation = .vertical; s.alignment = .leading; s.spacing = 7
            return s
        }
        let e = NSGridCell.emptyContentView
        let numbers: [[NSView]] = [[label(L("位置:", "Position:")), position], [label(L("開始番号:", "Start at:")), pair(field(start, L("開始番号", "Start at"), "", 90), stepper(startStep, 0, 99_999_999))],
                                   [label(L("桁数:", "Digits:")), pair(field(digits, L("桁数", "Digits"), "", 90), stepper(digitStep, 1, 8))], [label(L("区切り文字:", "Separator:")), field(separator, L("区切り文字", "Separator"), L("なし", "None"))], [restart, e]]
        optionViews = numbers.dropLast().map { $0[1] }
        let note = label(L("拡張子は変わりません。", "Extensions are not changed.")); note.textColor = .secondaryLabelColor; note.font = .systemFont(ofSize: 11.5)
        let options = NSStackView(views: [
            group(L("名前", "Name"), [[keep, e], [label(L("検索する文字:", "Find:")), field(find, L("検索する文字", "Find"), L("なし", "None"))], [label(L("置換後の文字:", "Replace with:")), field(replacement, L("置換後の文字", "Replace with"), L("空なら削除", "Empty to remove"))],
                         [replace, e], [label(L("新しい名前:", "New name:")), field(newBase, L("新しい名前", "New name"), L("例: 現場写真", "e.g. Site photo"))]]),
            group(L("文字の追加", "Add text"), [[label(L("先頭に追加:", "At start:")), field(prefix, L("先頭に追加", "At start"), L("なし", "None"))], [label(L("末尾に追加:", "At end:")), field(suffix, L("末尾に追加", "At end"), L("なし", "None"))]]),
            group(L("連番", "Numbering"), [[number, e]] + numbers), note,
            NSButton(title: L("設定を元に戻す", "Reset Settings"), target: self, action: #selector(resetRule)),
        ])
        options.orientation = .vertical; options.alignment = .leading; options.spacing = 15
        options.edgeInsets = NSEdgeInsets(top: 14, left: 16, bottom: 12, right: 14)
        options.setContentHuggingPriority(.required, for: .horizontal)

        // エクスプローラーの詳細表示と同じく、列見出しのクリックで並べ替える
        for (k, title, w, sort) in [("no", L("順番", "No."), 40, nil), ("old", L("現在の名前", "Current Name"), 180, .name), ("new", L("変更後の名前", "New Name"), 200, nil), ("dir", L("場所", "Location"), 100, nil), ("captured", L("撮影日時", "Date Taken"), 128, .captured), ("modified", L("更新日時", "Date Modified"), 112, .modified),
                                    ("created", L("作成日時", "Date Created"), 112, .created), ("kind", L("拡張子", "Extension"), 60, .kind), ("size", L("サイズ", "Size"), 70, .size)] as [(String, String, CGFloat, Key?)] {
            let c = NSTableColumn(identifier: .init(k)); c.title = title; c.width = w; c.minWidth = min(w, 40)
            if let s = sort { c.sortDescriptorPrototype = NSSortDescriptor(key: s.rawValue, ascending: true) }
            if k == "size" { c.headerCell.alignment = .right }
            table.addTableColumn(c)
        }
        table.style = .fullWidth; table.rowHeight = 22; table.allowsMultipleSelection = true; table.columnAutoresizingStyle = .noColumnAutoresizing
        table.dataSource = self; table.delegate = self; table.registerForDraggedTypes([Self.rowType]); table.setDraggingSourceOperationMask(.move, forLocal: true)
        table.setAccessibilityLabel(L("変更後の名前の一覧", "List of new names"))
        let m = NSMenu(); m.addItem(withTitle: L("一覧から外す (ファイルは消えません)", "Remove from List (files are not deleted)"), action: #selector(removeRows), keyEquivalent: "").target = self; table.menu = m
        let scroll = NSScrollView(); scroll.documentView = table; scroll.hasVerticalScroller = true; scroll.hasHorizontalScroller = true; scroll.autohidesScrollers = true

        sortButton = NSButton(title: L("並べ替え ▾", "Sort ▾"), target: self, action: #selector(sortMenu(_:))); sortButton.image = symbol("arrow.up.arrow.down"); sortButton.imagePosition = .imageLeading
        sortButton.bezelStyle = .accessoryBarAction; sortButton.font = .systemFont(ofSize: 12)
        target.addItems(withTitles: [L("選択した項目の名前", "Names of selected items"), L("フォルダーの中のファイル", "Files in the folders"), L("サブフォルダーの中のファイルも", "Files in subfolders too")]); target.target = self; target.action = #selector(targetChanged); target.setAccessibilityLabel(L("対象", "Rename"))
        let targetLabel = label(L("対象:", "Rename:"))
        let folders = sources.contains { let v = try? $0.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey]); return v?.isDirectory == true && v?.isPackage != true }
        target.isHidden = !folders; targetLabel.isHidden = !folders
        let hint = label(L("行のドラッグで順番を変更、Del で一覧から外す", "Drag rows to reorder, Del to remove from the list")); hint.textColor = .secondaryLabelColor; hint.font = .systemFont(ofSize: 11.5)
        hint.setContentCompressionResistancePriority(.defaultLow, for: .horizontal); hint.lineBreakMode = .byTruncatingTail
        let gap = NSView(); gap.setContentHuggingPriority(.init(1), for: .horizontal)
        let bar = NSStackView(views: [sortButton, targetLabel, target, gap, hint]); bar.spacing = 8; bar.edgeInsets = NSEdgeInsets(top: 6, left: 8, bottom: 6, right: 12); bar.setHuggingPriority(.required, for: .vertical)

        run = NSButton(title: L("名前を変更", "Rename"), target: self, action: #selector(execute)); run.keyEquivalent = "\r"; run.keyEquivalentModifierMask = .command
        run.bezelColor = .controlAccentColor
        let cancel = NSButton(title: L("キャンセル", "Cancel"), target: self, action: #selector(cancelOperation)); cancel.keyEquivalent = "\u{1b}"
        for b in [run!, cancel] { b.widthAnchor.constraint(greaterThanOrEqualToConstant: 110).isActive = true }
        status.lineBreakMode = .byTruncatingTail; status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal); status.setContentHuggingPriority(.init(1), for: .horizontal)
        let foot = NSStackView(views: [status, run, cancel]); foot.spacing = 8; foot.edgeInsets = NSEdgeInsets(top: 10, left: 16, bottom: 12, right: 16); foot.setHuggingPriority(.required, for: .vertical)

        func line(_ vertical: Bool) -> NSBox { let b = NSBox(); b.boxType = .separator; (vertical ? b.widthAnchor : b.heightAnchor).constraint(equalToConstant: 1).isActive = true; return b }
        let l1 = line(false), l2 = line(false), v = line(true), box = NSView()
        for x in [options, v, bar, l1, scroll, l2, foot] as [NSView] { x.translatesAutoresizingMaskIntoConstraints = false; box.addSubview(x) }
        NSLayoutConstraint.activate([
            options.leadingAnchor.constraint(equalTo: box.leadingAnchor), options.topAnchor.constraint(equalTo: box.topAnchor), options.bottomAnchor.constraint(lessThanOrEqualTo: l2.topAnchor),
            v.leadingAnchor.constraint(equalTo: options.trailingAnchor), v.topAnchor.constraint(equalTo: box.topAnchor), v.bottomAnchor.constraint(equalTo: l2.topAnchor),
            bar.leadingAnchor.constraint(equalTo: v.trailingAnchor), bar.trailingAnchor.constraint(equalTo: box.trailingAnchor), bar.topAnchor.constraint(equalTo: box.topAnchor),
            l1.leadingAnchor.constraint(equalTo: bar.leadingAnchor), l1.trailingAnchor.constraint(equalTo: box.trailingAnchor), l1.topAnchor.constraint(equalTo: bar.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: bar.leadingAnchor), scroll.trailingAnchor.constraint(equalTo: box.trailingAnchor), scroll.topAnchor.constraint(equalTo: l1.bottomAnchor), scroll.bottomAnchor.constraint(equalTo: l2.topAnchor),
            l2.leadingAnchor.constraint(equalTo: box.leadingAnchor), l2.trailingAnchor.constraint(equalTo: box.trailingAnchor), l2.bottomAnchor.constraint(equalTo: foot.topAnchor),
            foot.leadingAnchor.constraint(equalTo: box.leadingAnchor), foot.trailingAnchor.constraint(equalTo: box.trailingAnchor), foot.bottomAnchor.constraint(equalTo: box.bottomAnchor),
        ])
        window.contentView = box; window.setContentSize(NSSize(width: 1020, height: 600)); window.initialFirstResponder = find
    }

    // MARK: 変更内容

    private func syncFields() {
        keep.state = rule.base == .keep ? .on : .off; replace.state = rule.base == .replace ? .on : .off
        for (f, s) in [(newBase, rule.newBase), (find, rule.find), (replacement, rule.replacement), (prefix, rule.prefix), (suffix, rule.suffix), (separator, rule.separator), (start, "\(rule.start)"), (digits, "\(rule.digits)")] where f.stringValue != s { f.stringValue = s }
        startStep.integerValue = rule.start; digitStep.integerValue = rule.digits
        number.state = rule.numbering ? .on : .off; restart.state = rule.restartPerFolder ? .on : .off; position.selectItem(at: rule.position == .head ? 0 : 1)
        enable()
    }
    private func enable() {
        let k = rule.base == .keep
        find.isEnabled = k && !busy; replacement.isEnabled = k && !rule.find.isEmpty && !busy; newBase.isEnabled = !k && !busy
        for f in [prefix, suffix] { f.isEnabled = !busy }
        for b in [keep!, replace!, number!] { b.isEnabled = !busy }
        for c in [position, start, startStep, digits, digitStep, separator] as [NSControl] { c.isEnabled = rule.numbering && !busy }
        restart.isEnabled = rule.numbering && !busy && (rule.restartPerFolder || Set(items.map(\.directory)).count > 1)
        sortButton.isEnabled = !busy; target.isEnabled = !busy
    }
    private static func int(_ s: String) -> Int? { Int((s.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? s).filter { $0.isASCII && $0.isNumber }.prefix(9)) }
    @objc private func changed() {
        rule.newBase = newBase.stringValue; rule.find = find.stringValue; rule.replacement = replacement.stringValue
        rule.prefix = prefix.stringValue; rule.suffix = suffix.stringValue; rule.separator = separator.stringValue
        if let n = Self.int(start.stringValue) { rule.start = min(n, 99_999_999) }
        if let n = Self.int(digits.stringValue) { rule.digits = min(max(n, 1), 8) }
        startStep.integerValue = rule.start; digitStep.integerValue = rule.digits
        rule.numbering = number.state == .on; rule.restartPerFolder = restart.state == .on; rule.position = position.indexOfSelectedItem == 0 ? .head : .tail
        enable(); compute()
    }
    @objc private func baseChanged(_ b: NSButton) {
        rule.base = b === keep ? .keep : .replace
        // 全部同じ名前にはできないので、連番も付ける
        if rule.base == .replace, items.count > 1 { rule.numbering = true }
        syncFields(); compute(); window.makeFirstResponder(rule.base == .keep ? find : newBase)
    }
    @objc private func stepped(_ s: NSStepper) { (s === startStep ? start : digits).stringValue = "\(s.integerValue)"; changed() }
    @objc private func resetRule() { guard !busy else { return }; rule = RenameRule(); syncFields(); compute() }
    func controlTextDidChange(_ n: Notification) { changed() }
    func controlTextDidEndEditing(_ n: Notification) { if let f = n.object as? NSTextField, f === start || f === digits { f.stringValue = "\(f === start ? rule.start : rule.digits)" } }
    @objc private func targetChanged() {
        mode = [.itself, .files, .recursive][target.indexOfSelectedItem]; excluded = []
        // フォルダーの中身には表示順がないので、名前順から始める
        sort(mode == .itself ? .manual : .name, true); items = []; load()
    }

    // MARK: 一覧

    /// ディスクの状態を読み直す。並びは今の順を引き継ぎ、撮影日時は後から読む。
    private func load() {
        generation += 1
        let my = generation, src = sources, md = mode, ex = excluded
        let rank = Dictionary(items.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a }), cache = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        if items.isEmpty { reading = true; showStatus() }
        DispatchQueue.global(qos: .userInitiated).async {
            let found = Scanner.expand(src, mode: md).filter { !ex.contains($0.id) }.enumerated()
                .sorted { (rank[$0.element.id] ?? .max, $0.offset) < (rank[$1.element.id] ?? .max, $1.offset) }.map(\.element)
            let names = Scanner.listing(for: found)
            DispatchQueue.main.async {
                guard my == self.generation, !self.closed else { return }
                self.items = found.map { var i = $0; if let c = cache[i.id], c.modified == i.modified, c.size == i.size { i.capture = c.capture }; return i }
                self.listing = names; self.reading = true; self.enable(); self.compute()
                DispatchQueue.global(qos: .utility).async {
                    let dates = Dictionary(CaptureReader.fill(found, cache: cache).map { ($0.id, $0.capture) }, uniquingKeysWith: { a, _ in a })
                    DispatchQueue.main.async {
                        guard my == self.generation, !self.closed else { return }
                        for i in self.items.indices { self.items[i].capture = dates[self.items[i].id] ?? .none }
                        self.reading = false; self.compute()
                    }
                }
            }
        }
    }
    private func compute() {
        let sorted = sortItems(items, by: key, ascending: ascending, groupByFolder: rule.numbering && rule.restartPerFolder)
        let new = makePlan(sorted, rule: rule, listing: listing)
        table.tableColumn(withIdentifier: .init("dir"))?.isHidden = Set(items.map(\.directory)).count < 2
        if new != rows {
            let sel = Set(selectedIDs); rows = new; table.reloadData()
            table.selectRowIndexes(IndexSet(rows.indices.filter { sel.contains(rows[$0].id) }), byExtendingSelection: false)
        }
        showStatus()
    }
    private var ready: Int { rows.lazy.filter { $0.status == .ready }.count }
    var canRun: Bool { !busy && !rows.isEmpty && ready > 0 && !rows.contains { if case .problem = $0.status { return true } else { return false } } && !(reading && key == .captured) }
    private func showStatus() {
        let bad = rows.compactMap { r -> String? in if case .problem(let p) = r.status { return p } else { return nil } }, n = ready
        status.textColor = .secondaryLabelColor
        if busy { status.stringValue = L("名前を変更しています…", "Renaming…") }
        else if rows.isEmpty { status.stringValue = reading ? L("読み込んでいます…", "Loading…") : L("対象のファイルがありません。", "There are no files to rename.") }
        else if let p = bad.first { status.textColor = .systemRed; status.stringValue = L("⚠ \(bad.count) 個に問題があります: \(p)", "⚠ \(counted(bad.count, "problem")): \(p)") }
        else if reading && key == .captured { status.stringValue = L("撮影日時を読み込んでいます…", "Loading capture dates…") }
        else {
            var s = n == 0 ? L("\(rows.count) 個の項目　|　左で変更内容を指定してください", "\(counted(rows.count, "item"))　|　Choose the changes on the left") : n < rows.count ? L("\(rows.count) 個の項目のうち \(rows.count - n) 個は変更なし", "\(rows.count - n) of \(counted(rows.count, "item")) unchanged") : L("\(rows.count) 個の項目", "\(counted(rows.count, "item"))")
            let none = key == .captured ? rows.filter { $0.item.capture.date == nil }.count : 0
            if none > 0 { s += L("　|　撮影日時がない \(none) 個は最後に並べています", "　|　\(none) without a capture date listed last") }
            let d = rule.effectiveDigits(count: rows.count)
            if rule.numbering, !rule.restartPerFolder, d > rule.digits { s += L("　|　連番は件数に合わせて \(d) 桁", "　|　Numbers widened to \(d) digits") }
            status.stringValue = s
        }
        run.isEnabled = canRun; run.title = n > 0 ? L("\(n) 個の名前を変更", "Rename \(counted(n, "Item"))") : L("名前を変更", "Rename")
    }

    func sort(_ k: Key, _ asc: Bool) {
        if k == .manual { items = rows.map(\.item) }
        key = k; ascending = asc
        let d = k == .manual ? [] : [NSSortDescriptor(key: k.rawValue, ascending: asc)]
        if table.sortDescriptors != d { table.sortDescriptors = d }
        compute()
    }
    func tableView(_ t: NSTableView, sortDescriptorsDidChange old: [NSSortDescriptor]) {
        guard !busy, let d = t.sortDescriptors.first, let k = d.key.flatMap(Key.init), k != key || d.ascending != ascending else { return }
        sort(k, d.ascending)
    }
    @objc private func sortMenu(_ b: NSButton) {
        let m = NSMenu()
        for (k, t) in [(Key.name, L("名前", "Name")), (.captured, L("撮影日時", "Date Taken")), (.modified, L("更新日時", "Date Modified")), (.created, L("作成日時", "Date Created")), (.kind, L("拡張子", "Extension")), (.size, L("サイズ", "Size"))] { m.add(t, on: key == k) { self.sort(k, self.ascending) } }
        m.line()
        m.add(L("昇順", "Ascending"), on: key != .manual && ascending, enabled: key != .manual) { self.sort(self.key, true) }
        m.add(L("降順", "Descending"), on: key != .manual && !ascending, enabled: key != .manual) { self.sort(self.key, false) }
        m.popUp(positioning: nil, at: NSPoint(x: 0, y: b.isFlipped ? b.bounds.maxY + 4 : -4), in: b)
    }

    func numberOfRows(in t: NSTableView) -> Int { rows.count }
    private static let captureDate: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "UTC"); f.dateFormat = "yyyy/MM/dd HH:mm:ss"; return f }()
    func tableView(_ t: NSTableView, viewFor c: NSTableColumn?, row: Int) -> NSView? {
        guard let id = c?.identifier, row < rows.count else { return nil }
        let r = rows[row], cell = t.makeView(withIdentifier: id, owner: nil) as? NSTableCellView ?? Self.cell(id), f = cell.textField!
        f.textColor = id.rawValue == "old" ? .labelColor : .secondaryLabelColor; f.font = .systemFont(ofSize: 12.5); cell.toolTip = nil
        switch id.rawValue {
        case "no": f.stringValue = "\(row + 1)"
        case "old": f.stringValue = Naming.shownName(r.item.name); cell.imageView?.image = Icons.icon(FileItem(r.item.url, showExtensions: true)); cell.toolTip = r.item.url.path
        case "new":
            switch r.status {
            case .unchanged: f.stringValue = L("変更なし", "No change"); f.textColor = .tertiaryLabelColor
            case .ready: f.stringValue = Naming.shownName(r.newName); f.textColor = .controlAccentColor; f.font = .systemFont(ofSize: 12.5, weight: .semibold)
            case .problem(let p): f.stringValue = "⚠ \(p)"; f.textColor = .systemRed
            }
            cell.toolTip = f.stringValue
        case "captured":
            switch r.item.capture {
            case .date(let d): f.stringValue = Self.captureDate.string(from: d)
            case .notDownloaded: f.stringValue = L("未ダウンロード", "Not downloaded")
            case .none: f.stringValue = ""
            case .notLoaded: f.stringValue = "…"
            }
        case "modified": f.stringValue = Fmt.date.string(from: r.item.modified)
        case "created": f.stringValue = Fmt.date.string(from: r.item.created)
        case "kind": f.stringValue = String(r.item.ext.dropFirst())
        case "size": f.stringValue = r.item.isFolder ? "" : Fmt.kb(r.item.size); f.alignment = .right
        default: f.stringValue = Location.name(of: URL(fileURLWithPath: r.item.directory)); cell.toolTip = r.item.directory
        }
        return cell
    }
    private static func cell(_ id: NSUserInterfaceItemIdentifier) -> NSTableCellView {
        let c = NSTableCellView(), f = NSTextField(labelWithString: ""); c.identifier = id; c.textField = f
        f.lineBreakMode = .byTruncatingMiddle; f.setContentCompressionResistancePriority(.defaultLow, for: .horizontal); f.translatesAutoresizingMaskIntoConstraints = false; c.addSubview(f)
        var lead = c.leadingAnchor
        if id.rawValue == "old" {
            let i = NSImageView(); i.translatesAutoresizingMaskIntoConstraints = false; c.addSubview(i); c.imageView = i; lead = i.trailingAnchor
            NSLayoutConstraint.activate([i.leadingAnchor.constraint(equalTo: c.leadingAnchor), i.widthAnchor.constraint(equalToConstant: 16), i.heightAnchor.constraint(equalToConstant: 16), i.centerYAnchor.constraint(equalTo: c.centerYAnchor)])
        }
        NSLayoutConstraint.activate([f.leadingAnchor.constraint(equalTo: lead, constant: id.rawValue == "old" ? 5 : 0), f.trailingAnchor.constraint(equalTo: c.trailingAnchor), f.centerYAnchor.constraint(equalTo: c.centerYAnchor)])
        return c
    }

    func tableView(_ t: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        guard !busy else { return nil }
        let p = NSPasteboardItem(); p.setString(rows[row].id, forType: Self.rowType); return p
    }
    func tableView(_ t: NSTableView, validateDrop i: NSDraggingInfo, proposedRow row: Int, proposedDropOperation op: NSTableView.DropOperation) -> NSDragOperation {
        guard !busy, i.draggingSource as? NSTableView === t else { return [] }
        t.setDropRow(row, dropOperation: .above); return .move
    }
    func tableView(_ t: NSTableView, acceptDrop i: NSDraggingInfo, row: Int, dropOperation: NSTableView.DropOperation) -> Bool {
        move(Set((i.draggingPasteboard.pasteboardItems ?? []).compactMap { $0.string(forType: Self.rowType) }), before: min(max(row, 0), rows.count)); return true
    }
    func move(_ ids: Set<String>, before n: Int) {
        let cur = rows.map(\.item)
        items = cur[..<n].filter { !ids.contains($0.id) } + cur.filter { ids.contains($0.id) } + cur[n...].filter { !ids.contains($0.id) }
        key = .manual; table.sortDescriptors = []; compute()
    }
    private var selectedIDs: [String] { table.selectedRowIndexes.filter { $0 < rows.count }.map { rows[$0].id } }
    @objc func removeRows() {
        guard !busy else { return }
        let c = table.clickedRow, ids = c >= 0 && c < rows.count && !table.selectedRowIndexes.contains(c) ? [rows[c].id] : selectedIDs
        excluded.formUnion(ids); items.removeAll { excluded.contains($0.id) }; enable(); compute()
    }

    // MARK: 実行

    @objc func execute() {
        window.makeFirstResponder(table); compute()
        guard canRun else { NSSound.beep(); return }
        generation += 1; busy = true; enable(); showStatus()
        let plan = rows
        Jobs.shared.batchRename(plan) { [self] r in
            busy = false
            switch r {
            case .success(let b): window.close(); done(plan.compactMap { b.finalPaths[$0.id] }.map { URL(fileURLWithPath: $0) })
            case .failure(let e): enable(); load(); showStatus(); Jobs.error(L("名前を変更できませんでした", "The items could not be renamed"), e.localizedDescription)
            }
        }
    }
    @objc private func cancelOperation() { if !busy { window.close() } }
    func windowShouldClose(_ w: NSWindow) -> Bool { !busy }
    func windowDidBecomeKey(_ n: Notification) { if !busy, !items.isEmpty { load() } }
    func windowWillClose(_ n: Notification) { closed = true; Self.open.remove(self) }

    #if DEBUG
    static var current: BatchRenameWindow? { open.first }
    /// 自己テスト用: 画面の入力欄に値を入れ、利用者が入力したときと同じ処理を通す
    func fillForTest(newName: String? = nil, prefix p: String? = nil, start s: String? = nil) {
        if let newName { replace.performClick(nil); newBase.stringValue = newName }
        if let p { prefix.stringValue = p }
        if let s { start.stringValue = s }
        changed()
    }
    func targetForTest(_ i: Int) { target.selectItem(at: i); targetChanged() }
    func closeForTest() { cancelOperation() }
    func clickRunForTest() { run.performClick(nil) }
    #endif
}

private extension NSWindow {
    func constrainToScreen() {
        guard let s = (screen ?? NSScreen.main)?.visibleFrame else { return }
        setFrameOrigin(NSPoint(x: max(s.minX, min(frame.minX, s.maxX - frame.width)), y: max(s.minY, min(frame.minY, s.maxY - frame.height))))
    }
}
