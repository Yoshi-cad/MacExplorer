#if DEBUG
import AppKit
import ExplorerCore
import RenameCore

/// 実ウィンドウにキーイベントを流す結合テスト。 MX_SELFTEST=1 MX_PASTEBOARD=mxtest swift run MacExplorer
@MainActor enum SelfTest {
    static var failed = 0
    static let copied = L("a1 - コピー.txt", "a1 - Copy.txt")
    static func check(_ ok: Bool, _ name: String) { print((ok ? "ok   " : "FAIL ") + name); if !ok { failed += 1 }; fflush(stdout) }
    static func wait(_ name: String, _ f: () -> Bool) async {
        let end = Date().addingTimeInterval(5)
        while !f() && Date() < end { try? await Task.sleep(nanoseconds: 20_000_000) }
        check(f(), name)
    }
    static func run(_ app: AppDelegate) async {
        let fm = FileManager.default
        let root = URL(fileURLWithPath: fm.temporaryDirectory.resolvingSymlinksInPath().path).appendingPathComponent("mxui-\(UUID().uuidString)").clean
        let sub = root.appendingPathComponent("sub").clean
        try! fm.createDirectory(at: sub, withIntermediateDirectories: true)
        for (n, c) in [("a1.txt", 10), ("b2.txt", 3000), ("c10.log", 20)] { try! Data(count: c).write(to: root.appendingPathComponent(n)) }
        app.open(.folder(root), tabOf: nil)
        let w = app.testWindow!, b = w.browser!
        func names(_ d: URL) -> [String] { ((try? fm.contentsOfDirectory(atPath: d.path)) ?? []).sorted() }
        func sel() -> [String] { b.list.selected.map { $0.url.lastPathComponent } }
        func shown() -> [String] { b.list.items.map { $0.url.lastPathComponent } }
        func pick(_ n: String...) { b.focusList(); b.list.select(IndexSet(b.list.items.indices.filter { n.contains(b.list.items[$0].url.lastPathComponent) })) }
        func key(_ code: UInt16, _ ch: String = "", _ f: NSEvent.ModifierFlags = []) {
            let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: f, timestamp: 0, windowNumber: w.windowNumber, context: nil, characters: ch, charactersIgnoringModifiers: ch, isARepeat: false, keyCode: code)!
            if !b.shortcut(e) { w.firstResponder?.keyDown(with: e) }
        }
        await wait("一覧の読み込み") { shown() == ["sub", "a1.txt", "b2.txt", "c10.log"] }
        // アドレス バー: クリックで直接入力に切り替わり、コピーと貼り付けができる
        do {
            let bar = b.addressForTest
            // 前面にないアプリへの最初のクリックは macOS が届けないので、当たり判定の先へ直接渡す
            func click() {
                w.layoutIfNeeded()
                let p = bar.convert(NSPoint(x: bar.bounds.maxX - 8, y: bar.bounds.midY), to: nil), r = w.contentView!.superview!
                r.hitTest(r.convert(p, from: nil))?.mouseDown(with: NSEvent.mouseEvent(with: .leftMouseDown, location: p, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
            }
            var editor: NSTextView? { bar.isEditing ? w.firstResponder as? NSTextView : nil }
            // 文字欄の標準のコピーは常に共有クリップボードを使うので、ここでは同じ読み書きをテスト用の方で行う
            let pb = FileClipboard.board, all = NSRange(location: 0, length: (root.path as NSString).length)
            func type(_ t: String) { editor?.insertText(t, replacementRange: editor!.selectedRange()) }
            for (how, start) in [("クリック", click), ("Ctrl+L", { key(37, "l", .control) }), ("メニュー", { b.editAddress(nil) })] {
                b.focusList(); start(); try? await Task.sleep(nanoseconds: 100_000_000)
                check(editor?.string == root.path && editor?.selectedRange() == all, "アドレス バー \(how)で入力開始・全選択")
            }
            b.editAddress(nil); check(editor?.selectedRange() == all, "  入力中にもう一度呼んでも続けられる")
            pb.clearContents(); check(editor.map { $0.writeSelection(to: pb, types: $0.writablePasteboardTypes) } == true && pb.string(forType: .string) == root.path, "  コピー")
            type("/no/such"); check(editor?.string == "/no/such", "  文字の入力")
            editor?.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
            check(!bar.isEditing && w.firstResponder === b.list.activeView, "  Esc で中止して一覧へ")
            click(); pb.clearContents(); pb.setString(sub.path + "\n", forType: .string)
            check(editor?.readSelection(from: pb, type: .string) == true, "  貼り付け"); editor?.doCommand(by: #selector(NSResponder.insertNewline(_:)))
            await wait("  貼り付けたパスへ Enter で移動") { b.location == .folder(sub) && !bar.isEditing && w.firstResponder === b.list.activeView }
            click(); type(root.path); w.makeFirstResponder(b.list.activeView)
            check(!bar.isEditing && b.location == .folder(sub), "  別の場所へ移ると入力をやめる")
            click(); type(root.path); editor?.doCommand(by: #selector(NSResponder.insertNewline(_:)))
            await wait("  入力したパスへ Enter で移動") { b.location == .folder(root) && shown().count == 4 }
            let m = bar.menu(for: NSEvent())!; pb.clearContents(); m.performActionForItem(at: 0)
            check(pb.string(forType: .string) == root.path, "  右クリックでアドレスのコピー")
            m.performActionForItem(at: 1); check(editor?.selectedRange() == all, "  右クリックでアドレスの編集"); b.focusList()
        }
        pick("a1.txt"); key(8, "c", .control); key(9, "v", .control)
        await wait("Ctrl+C/V 同じフォルダーへ複製し選択") { sel() == [copied] }
        key(6, "z", .control)
        await wait("Ctrl+Z コピーの取り消し") { !names(root).contains(copied) && !shown().contains(copied) }
        key(16, "y", .control)
        await wait("Ctrl+Y やり直し") { names(root).contains(copied) && sel() == [copied] }
        key(117)
        await wait("Del でごみ箱へ") { !names(root).contains(copied) }
        key(6, "z", .control)
        await wait("Ctrl+Z 削除の取り消し") { names(root).contains(copied) }
        await wait("復元後の一覧") { shown().contains(copied) }
        pick(copied); key(7, "x", .control); check(FileClipboard.isCut(root.appendingPathComponent(copied)), "Ctrl+X 切り取り表示")
        pick("sub"); key(36, "\r")
        await wait("Enter でフォルダーを開く") { b.location == .folder(sub) && b.list.items.isEmpty }
        key(9, "v", .control)
        await wait("Ctrl+V で移動") { names(sub) == [copied] && !names(root).contains(copied) }
        await wait("移動後に選択") { sel() == [copied] }
        check(!FileClipboard.hasFiles, "移動後は切り取り状態を解除")
        key(51, "\u{7f}"); await wait("Backspace で戻る") { b.location == .folder(root) && sel() == ["sub"] }
        key(124, "", .option); await wait("Alt+→ で進む") { b.location == .folder(sub) }
        key(126, "", .option); await wait("Alt+↑ で上へ(元フォルダーを選択)") { b.location == .folder(root) && sel() == ["sub"] }
        pick("b2.txt"); key(120)
        check(b.list.isRenaming, "F2 で名前の変更")
        if let t = w.firstResponder as? NSTextView {
            check(t.selectedRange() == NSRange(location: 0, length: 2), "拡張子を除いて選択")
            t.insertText("a1", replacementRange: t.selectedRange()); t.insertText("x", replacementRange: t.selectedRange()); t.insertNewline(nil)
        } else { check(false, "編集欄") }
        await wait("名前の確定") { names(root).contains("a1x.txt") && sel() == ["a1x.txt"] }
        // 名前の一括変更: 表示順のまま連番を付け、Ctrl+Z / Ctrl+Y で戻す・やり直す
        do {
            let before = names(root); pick("a1.txt", "a1x.txt", "c10.log"); key(120, "", .shift)
            await wait("Shift+F2 で一括変更を開く") { BatchRenameWindow.current?.rows.map(\.item.name) == ["a1.txt", "a1x.txt", "c10.log"] }
            if let d = BatchRenameWindow.current {
                check(!d.canRun, "  開いただけでは実行できない")
                d.fillForTest(newName: "資料", start: "９"); check(d.rows.map(\.newName) == ["資料_009.txt", "資料_010.txt", "資料_011.log"], "  新しい名前と連番")
                d.sort(.size, false); check(d.rows.map(\.item.name) == ["a1x.txt", "c10.log", "a1.txt"], "  サイズの降順")
                d.move([d.rows[2].id], before: 0); check(d.rows.map(\.item.name) == ["a1.txt", "a1x.txt", "c10.log"] && d.key == .manual, "  手動の並べ替え")
                d.fillForTest(prefix: "a/b"); check(!d.canRun, "  使えない文字では実行できない"); d.fillForTest(prefix: "A-")
                check(names(root) == before, "  実行するまでファイルは変わらない"); d.clickRunForTest()
                await wait("  実行して選択") { Set(sel()) == ["A-資料_009.txt", "A-資料_010.txt", "A-資料_011.log"] && BatchRenameWindow.current == nil }
                b.focusList(); key(6, "z", .control); await wait("  Ctrl+Z でまとめて元に戻す") { names(root) == before && Set(sel()) == ["a1.txt", "a1x.txt", "c10.log"] }
                key(16, "y", .control); await wait("  Ctrl+Y でやり直し") { names(root).contains("A-資料_010.txt") }
                key(6, "z", .control); await wait("  もう一度元に戻す") { names(root) == before && shown().contains("a1x.txt") }
            }
            let dir = root.appendingPathComponent("一括").clean; try! fm.createDirectory(at: dir, withIntermediateDirectories: true)
            for n in ["f10.txt", "f2.txt", "f1.txt"] { try! Data().write(to: dir.appendingPathComponent(n)) }
            await wait("  フォルダーの表示") { shown().contains("一括") }
            pick("一括"); key(120, "", .shift); await wait("  フォルダーを選ぶとフォルダー自体が対象") { BatchRenameWindow.current?.rows.map(\.item.name) == ["一括"] }
            BatchRenameWindow.current?.targetForTest(1); await wait("  中のファイルに切り替えると自然な名前順") { BatchRenameWindow.current?.rows.map(\.item.name) == ["f1.txt", "f2.txt", "f10.txt"] }
            BatchRenameWindow.current?.targetForTest(0); await wait("  フォルダー自体に戻す") { BatchRenameWindow.current?.rows.map(\.item.name) == ["一括"] }
            BatchRenameWindow.current?.closeForTest(); check(BatchRenameWindow.current == nil, "  キャンセルで閉じる")
            try! fm.removeItem(at: dir); await wait("  片付け") { !shown().contains("一括") }
        }
        key(45, "n", [.control, .shift])
        await wait("Ctrl+Shift+N 新規フォルダーと名前入力") { b.list.isRenaming && names(root).contains(L("新しいフォルダー", "New Folder")) }
        (w.firstResponder as? NSTextView)?.doCommand(by: #selector(NSResponder.cancelOperation(_:))); check(!b.list.isRenaming, "Esc で名前の変更を中止")
        for (i, code) in [18, 19, 20, 21, 23, 22].enumerated() {
            key(UInt16(code), "\(i + 1)", [.control, .shift]); check(b.list.mode.rawValue == i, "Ctrl+Shift+\(i + 1) 表示方法")
            pick("c10.log"); check(sel() == ["c10.log"], "  選択を維持")
            key(120); check(b.list.isRenaming, "  F2"); (w.firstResponder as? NSTextView)?.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        }
        // マウス: 押した瞬間に選択し、2 回目を押した瞬間に開く
        for m in [ViewMode.details, .large, .list] {
            key([23, 19, 22][[ViewMode.list, .large, .details].firstIndex(of: m)!], "", [.control, .shift]); w.layoutIfNeeded(); b.list.grid.layoutSubtreeIfNeeded()
            func down(_ n: String, _ clicks: Int, _ f: NSEvent.ModifierFlags = []) -> Bool {
                let i = shown().firstIndex(of: n)!, v = b.list.activeView
                let r = m == .details ? b.list.table.rect(ofRow: i) : b.list.grid.frameForItem(at: i)
                v.scrollToVisible(r); w.layoutIfNeeded()
                let p = v.convert(NSPoint(x: m == .large ? r.midX : r.minX + 40, y: m == .large ? r.minY + 112 : r.midY), to: nil)  // 名前の上
                return b.list.pressed(NSEvent.mouseEvent(with: .leftMouseDown, location: p, modifierFlags: f, timestamp: 0, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!)
            }
            pick("a1.txt"); check(!down("c10.log", 1) && sel() == ["c10.log"], "\(m) 押した瞬間に選択")
            pick("a1.txt", "c10.log"); check(!down("a1.txt", 1) && sel().count == 2, "  複数選択はドラッグ用に維持")
            pick("a1.txt"); check(!down("c10.log", 1, .command) && !down("c10.log", 1, .shift) && sel() == ["a1.txt"], "  ⌘/shift クリックは標準処理")
            pick("a1.txt"); key(120); check(!down("a1.txt", 2) && b.list.isRenaming, "  名前の編集中は開かない")
            (w.firstResponder as? NSTextView)?.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
            _ = down("sub", 1); check(down("sub", 2) && b.location == .folder(sub), "  ダブルクリックで開く")
            b.goBack(nil); await wait("  戻る") { b.location == .folder(root) && shown().contains("sub") && sel() == ["sub"] }
        }
        key(22, "6", [.control, .shift])
        key(0, "a", .control); check(sel().count == b.list.items.count, "Ctrl+A すべて選択")
        key(8, "c", []); check(sel() == ["c10.log"], "文字キーで項目へ移動")
        b.sort(by: .size); await wait("サイズ順") { shown().last == "a1x.txt" || shown().filter { $0.contains(".") }.first == "a1x.txt" }
        check(shown().first == "sub" || shown().first == L("新しいフォルダー", "New Folder"), "フォルダーが先頭")
        b.sort(by: .name)
        try! Data().write(to: root.appendingPathComponent("外部.txt")); await wait("外部での作成を自動反映") { shown().contains("外部.txt") }
        b.go(.search(root, "*.txt")); await wait("ワイルドカード検索(サブフォルダー含む)") { Set(shown()) == ["a1.txt", "a1x.txt", "外部.txt", copied] }
        b.go(.search(root, L("コピー", "Copy"))); await wait("日本語の部分一致検索") { shown() == [copied] }
        b.goText("\"\(sub.path)\""); await wait("アドレスに引用符付きパス") { b.location == .folder(sub) }
        b.goText(".."); await wait("相対パス") { b.location == .folder(root) }
        await wait("一覧") { shown().contains("a1.txt") }
        pick("a1.txt", "sub"); b.compress(nil); await wait("ZIP 圧縮") { sel().first?.hasSuffix(".zip") ?? false }
        b.extractAll(nil); await wait("すべて展開") { names(root).contains("sub (2)") && names(root.appendingPathComponent("sub (2)")) == ["a1.txt", "sub"] }
        check(b.menu(for: b.list.selected).items.count > 8 && b.menu(for: []).items.count > 8, "右クリックメニュー")
        b.go(.folder(sub)); await wait("sub へ") { shown().count == 1 }
        try! fm.removeItem(at: sub); await wait("表示中フォルダーの削除で親へ") { b.location == .folder(root) }
        b.go(.pc); check(b.location == .pc, "PC 表示")
        // クラウド ドライブ(MX_CLOUDROOT に仮の OneDrive / Google Drive を置いて実行)
        if ProcessInfo.processInfo.environment["MX_CLOUDROOT"] != nil {
            let g = CloudDrives.storage.appendingPathComponent("GoogleDrive-test@example.com").clean
            let inner = g.appendingPathComponent("マイドライブ").clean
            await wait("ツリーにクラウド ドライブ") { let t = b.treeTitles; return t.contains("Google Drive") && t.contains("OneDrive") }
            b.go(.folder(inner)); await wait("ツリーを展開して選択") { b.treeSelection == "マイドライブ" }
            b.goUp(nil); check(b.location == .folder(g), "上へ: ドライブの最上位"); check(b.treeSelection == "Google Drive", "ツリーの選択")
            b.goUp(nil); check(b.location == .pc, "さらに上へ: PC")
            let d = CloudDrives.storage.appendingPathComponent("Dropbox")
            try! fm.createDirectory(at: d, withIntermediateDirectories: true); await wait("サービス追加を自動反映") { b.treeTitles.contains("Dropbox") }
            if let p = ProcessInfo.processInfo.environment["MX_SNAPSHOT"], let v = w.contentView, let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                v.cacheDisplay(in: v.bounds, to: r); try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: p))
            }
            try! fm.removeItem(at: d); await wait("サービス削除を自動反映") { !b.treeTitles.contains("Dropbox") }
        }
        // 「Finder に表示」と同じ Apple Event
        let ev = NSAppleEventDescriptor(eventClass: 0x6D697363, eventID: 0x6D766973, targetDescriptor: .init(processIdentifier: getpid()), returnID: -1, transactionID: 0)
        let l = NSAppleEventDescriptor.list(); l.insert(.init(fileURL: root.appendingPathComponent("c10.log")), at: 1); ev.setParam(l, forKeyword: keyDirectObject)
        app.handleRevealForTest(ev)
        await wait("「Finder に表示」を受けて選択") { app.testWindow!.browser!.list.selected.map { $0.url.lastPathComponent } == ["c10.log"] }
        app.open(.folder(root), tabOf: w); check((w.tabbedWindows?.count ?? 0) == 2, "新しいタブ")
        // 大量ファイル
        let many = root.appendingPathComponent("many").clean; try! fm.createDirectory(at: many, withIntermediateDirectories: true)
        for i in 0..<20_000 { fm.createFile(atPath: many.path + "/file\(i).txt", contents: nil) }
        let t0 = Date(); b.go(.folder(many)); while b.list.items.count < 20_000 && Date().timeIntervalSince(t0) < 20 { try? await Task.sleep(nanoseconds: 5_000_000) }
        let dt = Date().timeIntervalSince(t0); check(dt < 5, String(format: "20,000 ファイルの表示 %.2f 秒", dt))
        try? fm.removeItem(at: root)
        print(failed == 0 ? "ALL PASSED" : "\(failed) FAILED"); fflush(stdout)
        exit(failed == 0 ? 0 : 1)
    }
}
extension Browser {
    var addressForTest: AddressBar { address }
    var treeTitles: [String] { let o = tree.outline; return (0..<o.numberOfRows).compactMap { (o.item(atRow: $0) as? FolderTree.Node)?.title } }
    var treeSelection: String? { (tree.outline.item(atRow: tree.outline.selectedRow) as? FolderTree.Node)?.title }
}
extension AppDelegate {
    var testWindow: ExplorerWindow? { NSApp.windows.compactMap { $0 as? ExplorerWindow }.last { $0.isVisible } }
    func handleRevealForTest(_ e: NSAppleEventDescriptor) { reveal(e, reply: NSAppleEventDescriptor.null()) }
}
#endif
