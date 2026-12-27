import AppKit
import ExplorerCore
import RenameCore

/// ファイル操作の実行・進行状況表示・競合確認・取り消し履歴をまとめる。
final class Jobs {
    static let shared = Jobs()
    static let finished = Notification.Name("MXJobFinished")
    private(set) var undoStack: [UndoEntry] = []
    private(set) var redoStack: [UndoEntry] = []
    private(set) var running = 0
    private var panels: Set<ProgressPanel> = []

    private func push(_ e: UndoEntry) { undoStack.append(e); if undoStack.count > 100 { undoStack.removeFirst() }; redoStack = [] }
    private func begin() { running += 1 }
    private func end() { running -= 1; NotificationCenter.default.post(name: Self.finished, object: nil) }

    // MARK: コピー／移動

    func transfer(_ kind: FileTransfer.Kind, _ urls: [URL], to dest: URL, window: NSWindow?, done: (([URL]) -> Void)? = nil) {
        guard !urls.isEmpty else { return }
        let t = FileTransfer(kind, sources: urls, to: dest)
        let verb = kind == .copy ? L("コピー", "Copy") : L("移動", "Move")
        let panel = ProgressPanel(title: L("\(urls.count) 個の項目を \(Location.name(of: dest)) に\(verb)しています", "\(kind == .copy ? "Copying" : "Moving") \(counted(urls.count, "item")) to \(Location.name(of: dest))"), transfer: t)
        panels.insert(panel)
        begin()
        t.onConflict = { c in DispatchQueue.main.sync { panel.pause { Self.askConflict(c, verb) } } }
        t.onError = { u, e in DispatchQueue.main.sync { panel.pause { Self.askError(u, e, verb) } } }
        panel.showAfterDelay()
        DispatchQueue.global(qos: .userInitiated).async {
            let r = t.run()
            DispatchQueue.main.async {
                panel.finish(); self.panels.remove(panel)
                var steps: [UndoStep] = []
                if !r.moved.isEmpty { steps.append(.moveBack(r.moved.map { ($0.to, $0.from) })) }
                if !r.created.isEmpty { steps.append(.trash(r.created)) }
                if !steps.isEmpty { self.push(UndoEntry(verb, steps)) }
                self.end()
                done?(r.results)
            }
        }
    }

    private static func askConflict(_ c: FileTransfer.Conflict, _ verb: String) -> (FileTransfer.ConflictChoice, Bool) {
        let a = NSAlert()
        let name = Naming.shownName(c.destination.lastPathComponent)
        if c.isFolderMerge {
            a.messageText = L("この場所には同じ名前のフォルダー “\(name)” が既にあります。", "This location already has a folder named “\(name)”.")
            a.informativeText = L("フォルダーを統合しますか？ 中のファイル名が重複した場合は、個別に確認します。", "Do you want to merge the folders? You will be asked about each file with the same name.")
        } else if c.canReplace {
            a.messageText = L("この場所には同じ名前のファイル “\(name)” が既にあります。", "This location already has a file named “\(name)”.")
            func info(_ u: URL) -> String {
                let i = FileItem(u, showExtensions: true)
                return [i.size.map(Fmt.bytes), i.modified.map { L("更新日時: ", "Modified: ") + Fmt.date.string(from: $0) }].compactMap { $0 }.joined(separator: L("、", ", "))
            }
            a.informativeText = L("\(verb)元: \(info(c.source))\n\(verb)先: \(info(c.destination))\n\n置き換えると、\(verb)先の現在の内容は失われます。",
                                  "Source: \(info(c.source))\nDestination: \(info(c.destination))\n\nIf you replace it, the current contents at the destination will be lost.")
        } else {
            a.messageText = L("“\(name)” はファイルとフォルダーで名前が重複しています。", "“\(name)” is the name of both a file and a folder.")
            a.informativeText = L("種類が異なるため置き換えできません。", "They cannot be replaced because they are different kinds of items.")
        }
        var map: [FileTransfer.ConflictChoice] = []
        func b(_ t: String, _ c: FileTransfer.ConflictChoice) { a.addButton(withTitle: t); map.append(c) }
        if c.canReplace { b(c.isFolderMerge ? L("統合する", "Merge") : L("ファイルを置き換える", "Replace the File"), .replace) }
        b(c.isFolderMerge ? L("スキップする", "Skip") : L("ファイルは置き換えずスキップする", "Skip This File"), .skip)
        b(L("両方を保持する", "Keep Both"), .keepBoth)
        b(L("キャンセル", "Cancel"), .cancel)
        a.showsSuppressionButton = true
        a.suppressionButton?.title = L("以降の競合すべてに同じ処理を適用する", "Do this for all remaining conflicts")
        let i = a.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        return (map.indices.contains(i) ? map[i] : .cancel, a.suppressionButton?.state == .on)
    }

    private static func askError(_ u: URL, _ e: Error, _ verb: String) -> FileTransfer.ErrorChoice {
        let a = NSAlert()
        a.alertStyle = .warning
        a.messageText = L("“\(Naming.shownName(u.lastPathComponent))” を\(verb)できません", "\(verb) failed for “\(Naming.shownName(u.lastPathComponent))”")
        a.informativeText = e.localizedDescription + "\n\n" + u.path
        a.addButton(withTitle: L("再試行", "Try Again")); a.addButton(withTitle: L("スキップ", "Skip")); a.addButton(withTitle: L("キャンセル", "Cancel"))
        switch a.runModal() {
        case .alertFirstButtonReturn: return .retry
        case .alertSecondButtonReturn: return .skip
        default: return .cancel
        }
    }

    // MARK: 削除

    func trash(_ urls: [URL], window: NSWindow?) {
        guard !urls.isEmpty else { return }
        if urls.contains(where: { Trash.contains($0) }) { return deletePermanently(urls, window: window) }
        if Prefs.flag("confirmTrash") {
            let a = NSAlert(); a.messageText = L("\(Self.subject(urls))をごみ箱に移動しますか？", "Move \(Self.subject(urls)) to the Trash?")
            a.addButton(withTitle: L("はい", "Yes")); a.addButton(withTitle: L("いいえ", "No"))
            guard a.runModal() == .alertFirstButtonReturn else { return }
        }
        begin()
        DispatchQueue.global(qos: .userInitiated).async {
            var ok: [(at: URL, to: URL)] = [], failed: [(URL, Error)] = []
            for u in urls { do { ok.append((try Trash.put(u), u)) } catch { failed.append((u, error)) } }
            DispatchQueue.main.async {
                if !ok.isEmpty { self.push(UndoEntry(L("削除", "Delete"), [.moveBack(ok)])); TrashLog.record(ok) }
                self.end()
                guard let f = failed.first else { return }
                let denied = [NSFileWriteNoPermissionError, NSFileReadNoPermissionError].contains((f.1 as NSError).code)
                if denied { Self.error(L("\(Self.subject(failed.map(\.0)))を削除できません", "Could not delete \(Self.subject(failed.map(\.0)))"), f.1.localizedDescription) }
                else { self.deletePermanently(failed.map(\.0), window: window, reason: L("この場所ではごみ箱を使用できません。(\(f.1.localizedDescription))", "The Trash cannot be used in this location. (\(f.1.localizedDescription))")) }
            }
        }
    }

    func deletePermanently(_ urls: [URL], window: NSWindow?, reason: String? = nil) {
        let a = NSAlert()
        a.alertStyle = .critical
        a.messageText = L("\(Self.subject(urls))を完全に削除しますか？", "Permanently delete \(Self.subject(urls))?")
        a.informativeText = (reason.map { $0 + "\n" } ?? "") + L("この操作は元に戻せません。", "This cannot be undone.")
        a.addButton(withTitle: L("完全に削除", "Delete Permanently")).hasDestructiveAction = true
        a.addButton(withTitle: L("キャンセル", "Cancel")).keyEquivalent = "\u{1b}"
        guard a.runModal() == .alertFirstButtonReturn else { return }
        begin()
        DispatchQueue.global(qos: .userInitiated).async {
            var failed: [(URL, Error)] = []
            for u in urls { do { try FileManager.default.removeItem(at: u) } catch { failed.append((u, error)) } }
            DispatchQueue.main.async {
                self.end()
                if let f = failed.first { Self.error(L("\(Self.subject(failed.map(\.0)))を削除できません", "Could not delete \(Self.subject(failed.map(\.0)))"), f.1.localizedDescription) }
            }
        }
    }

    func emptyTrash(window: NSWindow?) {
        do {
            let all = try FileManager.default.contentsOfDirectory(at: Trash.home, includingPropertiesForKeys: nil).filter { $0.lastPathComponent != ".DS_Store" }
            if all.isEmpty { return Self.error(L("ごみ箱は空です", "The Trash is empty"), "") }
            deletePermanently(all, window: window, reason: L("ごみ箱を空にします。", "The Trash will be emptied."))
        } catch { Self.error(L("ごみ箱を開けません", "The Trash could not be opened"), L("「システム設定 > プライバシーとセキュリティ > フルディスクアクセス」で MacExplorer を許可してください。", "Allow MacExplorer in System Settings > Privacy & Security > Full Disk Access.")) }
    }

    static func subject(_ u: [URL]) -> String { u.count == 1 ? "“\(Naming.shownName(u[0].lastPathComponent))” " : L("\(u.count) 個の項目", "\(counted(u.count, "item"))") }

    // MARK: 作成・名前変更

    func recordCreated(_ u: URL, _ title: String) { push(UndoEntry(title, [.trash([u])])); NotificationCenter.default.post(name: Self.finished, object: nil) }

    /// 複数選択時は Windows と同じく「名前 (1)」「名前 (2)」… にする
    func rename(_ urls: [URL], to shown: String) -> [URL] {
        if let m = Naming.validate(shown) { Self.error(L("名前を変更できません", "The item could not be renamed"), m); return [] }
        var pairs: [(at: URL, to: URL)] = [], out: [URL] = []
        let (stem, ext) = Naming.split(shown)
        for (i, u) in urls.enumerated() {
            var n = shown
            if urls.count > 1 {
                let dir = (try? u.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
                let own = Naming.split(u.lastPathComponent, isFolder: dir).ext
                let base = dir ? shown : (own.isEmpty || ext.lowercased() == own.lowercased() ? stem : Naming.split(shown).stem)
                n = "\(base) (\(i + 1))" + (own.isEmpty ? "" : "." + own)
            }
            do {
                let new = try Rename.perform(u, toDiskName: Naming.diskName(n))
                if new != u { pairs.append((new, u)) }
                out.append(new)
            } catch {
                Self.error(L("“\(Naming.shownName(u.lastPathComponent))” の名前を変更できません", "“\(Naming.shownName(u.lastPathComponent))” could not be renamed"), error.localizedDescription)
                break
            }
        }
        if !pairs.isEmpty { push(UndoEntry(L("名前の変更", "Rename"), [.moveBack(pairs)])) }
        NotificationCenter.default.post(name: Self.finished, object: nil)
        return out
    }

    /// 確認済みの計画どおりに、まとめて名前を変更する。途中で失敗したら全部元の名前に戻る。
    func batchRename(_ plan: [PlanRow], done: @escaping (Result<RenameBatch, Error>) -> Void) {
        begin()
        DispatchQueue.global(qos: .userInitiated).async {
            let r = Result { try Renamer.execute(plan) }
            DispatchQueue.main.async {
                if case .success(let b) = r { self.push(UndoEntry(L("名前の一括変更", "Batch Rename"), [.rename(b)])) }
                self.end(); done(r)
            }
        }
    }

    /// 圧縮・展開など、完了まで待つ処理
    func background(_ title: String, window: NSWindow?, _ work: @escaping () throws -> URL, done: @escaping (URL) -> Void) {
        let panel = ProgressPanel(title: title, transfer: nil); panels.insert(panel); panel.showAfterDelay(); begin()
        DispatchQueue.global(qos: .userInitiated).async {
            let r = Result { try work() }
            DispatchQueue.main.async {
                panel.finish(); self.panels.remove(panel)
                if case .success(let u) = r { self.push(UndoEntry(L("作成", "Create"), [.trash([u])])) }
                self.end()
                switch r {
                case .success(let u): done(u)
                case .failure(let e): Self.error(L("処理を完了できませんでした", "The operation could not be completed"), e.localizedDescription)
                }
            }
        }
    }

    // MARK: 取り消し

    func undo(done: @escaping ([URL]) -> Void) { step(from: \.undoStack, to: \.redoStack, done) }
    func redo(done: @escaping ([URL]) -> Void) { step(from: \.redoStack, to: \.undoStack, done) }
    private func step(from a: ReferenceWritableKeyPath<Jobs, [UndoEntry]>, to b: ReferenceWritableKeyPath<Jobs, [UndoEntry]>, _ done: @escaping ([URL]) -> Void) {
        guard running == 0, let e = self[keyPath: a].popLast() else { NSSound.beep(); return }
        begin()
        DispatchQueue.global(qos: .userInitiated).async {
            let r = e.perform()
            DispatchQueue.main.async {
                if let i = r.inverse { self[keyPath: b].append(i) }
                self.end()
                done(r.touched)
                if let x = r.errors.first { Self.error(L("一部の項目を元に戻せませんでした", "Some items could not be undone"), x.localizedDescription) }
            }
        }
    }

    static func error(_ title: String, _ text: String) {
        let a = NSAlert(); a.alertStyle = .warning; a.messageText = title; a.informativeText = text; a.runModal()
    }
}

/// このアプリで削除した項目の元の場所。ごみ箱の「元に戻す」で使う。
enum TrashLog {
    private static let key = "trashOrigins"
    static func record(_ pairs: [(at: URL, to: URL)]) {
        var d = (Prefs.d.dictionary(forKey: key) as? [String: String] ?? [:]).filter { Naming.exists(URL(fileURLWithPath: $0.key)) }
        for p in pairs { d[p.at.path] = p.to.path }
        Prefs.d.set(d, forKey: key)
    }
    static func origin(_ u: URL) -> URL? { (Prefs.d.dictionary(forKey: key) as? [String: String])?[u.path].map { URL(fileURLWithPath: $0) } }
}

final class ProgressPanel: NSObject, NSWindowDelegate {
    private let transfer: FileTransfer?
    private let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 440, height: 130), styleMask: [.titled], backing: .buffered, defer: true)
    private let name = NSTextField(labelWithString: L("準備しています…", "Preparing…")), detail = NSTextField(labelWithString: "")
    private let bar = NSProgressIndicator()
    private var timer: Timer?
    private let start = Date()
    private var ended = false, paused = false

    init(title: String, transfer: FileTransfer?) {
        self.transfer = transfer
        super.init()
        panel.title = title; panel.isReleasedWhenClosed = false; panel.hidesOnDeactivate = false
        name.lineBreakMode = .byTruncatingMiddle
        detail.textColor = .secondaryLabelColor; detail.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        bar.isIndeterminate = true; bar.startAnimation(nil)
        let cancel = NSButton(title: L("キャンセル", "Cancel"), target: self, action: #selector(stop))
        cancel.isHidden = transfer == nil
        let s = NSStackView(views: [name, bar, detail, cancel])
        s.orientation = .vertical; s.alignment = .leading; s.spacing = 8
        s.edgeInsets = NSEdgeInsets(top: 14, left: 18, bottom: 14, right: 18)
        panel.contentView = s
        for v in [name, bar, detail] { v.widthAnchor.constraint(equalToConstant: 404).isActive = true }
        if transfer == nil { name.stringValue = title }
    }
    @objc private func stop() { transfer?.cancel(); name.stringValue = L("キャンセルしています…", "Canceling…") }
    func showAfterDelay() {
        timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in self?.tick() }
    }
    private func tick() {
        guard !ended, !paused else { return }
        if !panel.isVisible, Date().timeIntervalSince(start) > 0.6 { panel.center(); panel.orderFront(nil) }
        guard let p = transfer?.progress else { return }
        name.stringValue = p.scanning ? L("項目を確認しています…", "Checking items…") : L("名前: \(p.current)", "Name: \(p.current)")
        if p.totalBytes > 0 && !p.scanning {
            bar.isIndeterminate = false; bar.maxValue = Double(p.totalBytes); bar.doubleValue = Double(p.doneBytes)
            let rate = Double(p.doneBytes) / max(0.1, Date().timeIntervalSince(start))
            detail.stringValue = L("\(p.doneItems) / \(p.totalItems) 項目　\(Fmt.bytes(p.doneBytes)) / \(Fmt.bytes(p.totalBytes))　\(Fmt.bytes(Int64(rate)))/秒", "\(p.doneItems) / \(counted(p.totalItems, "item"))　\(Fmt.bytes(p.doneBytes)) / \(Fmt.bytes(p.totalBytes))　\(Fmt.bytes(Int64(rate)))/s")
        } else { detail.stringValue = L("\(p.totalItems) 項目", "\(counted(p.totalItems, "item"))") }
    }
    func pause<T>(_ f: () -> T) -> T { paused = true; defer { paused = false }; return f() }
    func finish() { ended = true; timer?.invalidate(); panel.close() }
}
