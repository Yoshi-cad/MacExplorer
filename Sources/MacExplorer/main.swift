import AppKit
import ExplorerCore
import ServiceManagement
import UniformTypeIdentifiers

final class ExplorerWindow: NSWindow {
    var browser: Browser? { contentViewController as? Browser }
    private var swallowUp = false
    /// NSTableView / NSCollectionView はボタンを離すまで選択やダブルクリックを確定しない。
    /// エクスプローラーと同じく、押した瞬間に選択し、2 回目を押した瞬間に開く。
    override func sendEvent(_ e: NSEvent) {
        switch e.type {
        case .leftMouseDown:
            swallowUp = attachedSheet == nil && browser?.list.pressed(e) ?? false
            if swallowUp { return }
        case .leftMouseDragged where swallowUp: return
        case .leftMouseUp where swallowUp: swallowUp = false; return
        default: break
        }
        super.sendEvent(e)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation {
    private var windows: [ExplorerWindow] = []
    private var openedByEvent = false
    private var monitor: Any?

    func applicationWillFinishLaunching(_ n: Notification) {
        Prefs.register()
        NSWindow.allowsAutomaticWindowTabbing = true
        buildMenu()
        // 他のアプリの「Finder に表示」を受け取る (misc/mvis)
        NSAppleEventManager.shared().setEventHandler(self, andSelector: #selector(reveal(_:reply:)), forEventClass: fourCC("misc"), andEventID: fourCC("mvis"))
    }
    func applicationDidFinishLaunching(_ n: Notification) {
        #if DEBUG
        Trace.start()
        if let d = ProcessInfo.processInfo.environment["MX_BENCH"] { openedByEvent = true; Task { await Bench.run(self, d) }; return }
        if ProcessInfo.processInfo.environment["MX_SELFTEST"] != nil { openedByEvent = true; Task { await SelfTest.run(self) }; return }
        #endif
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            guard let w = NSApp.keyWindow as? ExplorerWindow, w.attachedSheet == nil, NSApp.modalWindow == nil, w.browser?.shortcut(e) ?? false else { return e }
            return nil
        }
        DispatchQueue.main.async { if self.windows.isEmpty && !self.openedByEvent { self.open(.pc, tabOf: nil) } }
        NSApp.activate(ignoringOtherApps: true)
    }
    private func fourCC(_ s: String) -> FourCharCode { s.utf8.reduce(0) { $0 << 8 | FourCharCode($1) } }

    func open(_ l: Location, select: [String] = [], tabOf host: NSWindow?) {
        let b = Browser(l, select: select)
        let w = ExplorerWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 700), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: true)
        w.contentViewController = b
        w.minSize = NSSize(width: 640, height: 380); w.isReleasedWhenClosed = false; w.delegate = self
        w.tabbingMode = .preferred; w.tabbingIdentifier = "explorer"; w.title = l.title
        w.setContentSize(NSSize(width: 1100, height: 700))
        if let s = Prefs.d.string(forKey: "frame") { w.setFrame(from: s) } else { w.center() }
        let top = windows.last
        windows.append(w)
        if let h = host as? ExplorerWindow {
            w.setFrame(h.frame, display: false); h.addTabbedWindow(w, ordered: .above)
        } else {
            w.tabbingMode = .disallowed
            if let t = top { w.setFrameOrigin(NSPoint(x: t.frame.minX + 26, y: t.frame.minY - 26)) }
        }
        w.makeKeyAndOrderFront(nil); w.tabbingMode = .preferred
        b.focusList()
    }
    func windowWillClose(_ n: Notification) {
        guard let w = n.object as? ExplorerWindow else { return }
        Prefs.d.set(w.frameDescriptor, forKey: "frame")
        windows.removeAll { $0 === w }
    }
    @objc func newWindowForTab(_ s: Any?) { open(.pc, tabOf: NSApp.keyWindow) }

    /// 外部から渡されたパス。フォルダーは開き、ファイルは親フォルダーで選択表示する。
    private func show(_ urls: [URL], alwaysReveal: Bool) {
        openedByEvent = true
        var groups: [String: [String]] = [:], order: [String] = []
        for x in urls {
            let u = x.clean
            if !alwaysReveal && FileItem(u, showExtensions: true).isFolder { open(.folder(u), tabOf: nil); continue }
            let p = u.deletingLastPathComponent().path
            if groups[p] == nil { order.append(p) }
            groups[p, default: []].append(u.path)
        }
        for p in order {
            if let w = windows.first(where: { $0.browser?.location.folder?.path == p }) { w.browser?.reload(select: groups[p]); w.makeKeyAndOrderFront(nil) }
            else { open(.folder(URL(fileURLWithPath: p)), select: groups[p]!, tabOf: nil) }
        }
        NSApp.activate(ignoringOtherApps: true)
    }
    func application(_ a: NSApplication, open urls: [URL]) { show(urls.filter(\.isFileURL), alwaysReveal: false) }
    @objc func reveal(_ e: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        guard let d = e.paramDescriptor(forKeyword: keyDirectObject) else { return }
        let list = d.descriptorType == typeAEList ? (1...max(1, d.numberOfItems)).compactMap { d.atIndex($0) } : [d]
        let urls = list.compactMap { $0.coerce(toDescriptorType: typeFileURL)?.data }.compactMap { URL(dataRepresentation: $0, relativeTo: nil) }
        if !urls.isEmpty { show(urls, alwaysReveal: true) }
    }
    func applicationShouldHandleReopen(_ a: NSApplication, hasVisibleWindows v: Bool) -> Bool { if !v && windows.isEmpty { open(.pc, tabOf: nil); return false }; return true }
    func applicationShouldTerminateAfterLastWindowClosed(_ a: NSApplication) -> Bool { false }
    func applicationShouldTerminate(_ a: NSApplication) -> NSApplication.TerminateReply {
        guard Jobs.shared.running > 0 else { return .terminateNow }
        let x = NSAlert(); x.messageText = "ファイル操作を実行中です"; x.informativeText = "終了すると、実行中のコピーや移動が途中で止まります。"
        x.addButton(withTitle: "キャンセル"); x.addButton(withTitle: "終了する")
        return x.runModal() == .alertFirstButtonReturn ? .terminateCancel : .terminateNow
    }
    func applicationDockMenu(_ s: NSApplication) -> NSMenu? {
        let m = NSMenu(); m.add("新しいウィンドウ") { self.open(.pc, tabOf: nil); NSApp.activate(ignoringOtherApps: true) }
        m.line(); for u in Prefs.pinned { m.add(Location.name(of: u)) { self.open(.folder(u), tabOf: nil); NSApp.activate(ignoringOtherApps: true) } }
        return m
    }

    // MARK: Finder の代わりに使う設定

    private var myID: String { Bundle.main.bundleIdentifier ?? "" }
    private var isFolderHandler: Bool { NSWorkspace.shared.urlForApplication(toOpen: .folder).flatMap { Bundle(url: $0)?.bundleIdentifier } == myID }
    private var isViewer: Bool { CFPreferencesCopyValue("NSFileViewer" as CFString, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? String == myID }

    @objc func toggleDefault(_ s: Any?) {
        let on = !(isFolderHandler && isViewer)
        let a = NSAlert()
        a.messageText = on ? "MacExplorer を既定のファイラーにしますか？" : "既定のファイラーを Finder に戻しますか？"
        a.informativeText = on ? "他のアプリからフォルダーを開く操作と「Finder に表示」が、MacExplorer で開くようになります。\n反映には、各アプリの再起動が必要な場合があります。デスクトップと Dock は引き続き Finder が管理します。" : "フォルダーを開く操作と「Finder に表示」を Finder に戻します。"
        a.addButton(withTitle: on ? "既定にする" : "Finder に戻す"); a.addButton(withTitle: "キャンセル")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        CFPreferencesSetValue("NSFileViewer" as CFString, on ? myID as CFString : nil, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        CFPreferencesSynchronize(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        let app = on ? Bundle.main.bundleURL : URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")
        NSWorkspace.shared.setDefaultApplication(at: app, toOpen: .folder) { e in
            if let e { DispatchQueue.main.async { Jobs.error("フォルダーの既定アプリを変更できませんでした", e.localizedDescription) } }
        }
    }
    @objc func toggleLogin(_ s: Any?) {
        do { if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() } }
        catch { Jobs.error("ログイン時の起動を変更できません", error.localizedDescription) }
    }
    @objc func fullDisk(_ s: Any?) { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!) }
    @objc func emptyTrash(_ s: Any?) { Jobs.shared.emptyTrash(window: NSApp.keyWindow) }
    @objc func togglePref(_ i: NSMenuItem) { Prefs.toggle(i.representedObject as! String) }
    @objc func openNew(_ s: Any?) { open(.pc, tabOf: nil) }
    @objc func connect(_ s: Any?) {
        let a = NSAlert(); a.messageText = "ネットワーク ドライブへの接続"; a.informativeText = "例: \\\\server\\share または smb://server/share"
        let f = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24)); f.stringValue = "smb://"; a.accessoryView = f; a.window.initialFirstResponder = f
        a.addButton(withTitle: "接続"); a.addButton(withTitle: "キャンセル")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        var t = f.stringValue.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("\\\\") { t = "smb:" + t.replacingOccurrences(of: "\\", with: "/") }
        if let u = URL(string: t), u.scheme != nil, u.host != nil { NSWorkspace.shared.open(u) } else { Jobs.error("アドレスが正しくありません", t) }
    }
    @objc func shortcuts(_ s: Any?) {
        let a = NSAlert(); a.messageText = "ショートカット キー"
        a.informativeText = """
        Enter … 開く　　　　Space … クイックルック
        F2 … 名前の変更　　Shift+F2 … 名前の一括変更　　F5 … 更新　　F3 / Ctrl+F … 検索
        Del (fn+delete) / ⌘delete … ごみ箱へ移動
        Shift+Del … 完全に削除
        Backspace / Alt+← … 戻る　　Alt+→ … 進む　　Alt+↑ … 上へ
        Ctrl または ⌘ + C / X / V / Z / A … コピー／切り取り／貼り付け／元に戻す／すべて選択
        Ctrl+Shift+N … 新しいフォルダー
        Ctrl+N / T / W … 新しいウィンドウ／タブ／閉じる
        Ctrl+L / Alt+D … アドレス バー　　Ctrl+Shift+C … パスのコピー
        Alt+Enter … プロパティ　　Alt+P … プレビュー
        Ctrl+Shift+1〜6 … 表示方法　　Ctrl+H … 隠しファイル
        (Alt は option キー)

        ドラッグ: 同じドライブ内は移動、別ドライブへはコピー
        option … コピー　　shift / ⌘ … 移動　　control … ショートカット
        """
        a.runModal()
    }

    func validateMenuItem(_ i: NSMenuItem) -> Bool {
        switch i.action {
        case #selector(togglePref(_:)): i.state = Prefs.flag(i.representedObject as! String) ? .on : .off
        case #selector(toggleDefault(_:)): i.state = isFolderHandler && isViewer ? .on : .off
        case #selector(toggleLogin(_:)): i.state = SMAppService.mainApp.status == .enabled ? .on : .off
        default: break
        }
        return true
    }

    private func buildMenu() {
        let bar = NSMenu()
        func top(_ t: String, _ f: (NSMenu) -> Void) -> NSMenu { let i = NSMenuItem(), m = NSMenu(title: t); f(m); i.submenu = m; bar.addItem(i); return m }
        func add(_ m: NSMenu, _ t: String, _ a: Selector?, _ k: String = "", _ f: NSEvent.ModifierFlags = .command, me: Bool = false) {
            let i = NSMenuItem(title: t, action: a, keyEquivalent: k); i.keyEquivalentModifierMask = f; if me { i.target = self }; m.addItem(i)
        }
        func pref(_ m: NSMenu, _ t: String, _ k: String, _ key: String = "", _ f: NSEvent.ModifierFlags = .command) {
            let i = NSMenuItem(title: t, action: #selector(togglePref(_:)), keyEquivalent: key); i.keyEquivalentModifierMask = f; i.target = self; i.representedObject = k; m.addItem(i)
        }
        typealias B = Browser
        let up = String(UnicodeScalar(NSUpArrowFunctionKey)!), down = String(UnicodeScalar(NSDownArrowFunctionKey)!)
        _ = top("MacExplorer") { m in
            add(m, "MacExplorer について", #selector(NSApplication.orderFrontStandardAboutPanel(_:))); m.addItem(.separator())
            add(m, "既定のファイラーにする…", #selector(toggleDefault(_:)), me: true)
            add(m, "ログイン時に起動", #selector(toggleLogin(_:)), me: true)
            add(m, "フルディスクアクセスの設定…", #selector(fullDisk(_:)), me: true); m.addItem(.separator())
            add(m, "MacExplorer を隠す", #selector(NSApplication.hide(_:)), "h"); add(m, "ほかを隠す", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option])
            m.addItem(.separator()); add(m, "MacExplorer を終了", #selector(NSApplication.terminate(_:)), "q")
        }
        _ = top("ファイル") { m in
            add(m, "新しいウィンドウ", #selector(openNew(_:)), "n", me: true); add(m, "新しいタブ", #selector(B.newTab(_:)), "t"); m.addItem(.separator())
            add(m, "新しいフォルダー", #selector(B.newFolder(_:)), "n", [.command, .shift]); add(m, "新しいテキスト ドキュメント", #selector(B.newTextFile(_:))); m.addItem(.separator())
            add(m, "開く", #selector(B.openItem(_:)), down); add(m, "ターミナルで開く", #selector(B.openTerminal(_:))); m.addItem(.separator())
            add(m, "ZIP ファイルに圧縮する", #selector(B.compress(_:))); add(m, "すべて展開", #selector(B.extractAll(_:))); m.addItem(.separator())
            add(m, "削除", #selector(B.deleteItem(_:))); add(m, "完全に削除…", #selector(B.deleteForever(_:))); add(m, "名前の変更", #selector(B.renameItem(_:))); add(m, "名前の一括変更…", #selector(B.batchRename(_:)))
            add(m, "プロパティ", #selector(B.showProperties(_:)), "i"); m.addItem(.separator())
            add(m, "閉じる", #selector(NSWindow.performClose(_:)), "w")
        }
        _ = top("編集") { m in
            add(m, "元に戻す", #selector(B.undoOp(_:)), "z"); add(m, "やり直し", #selector(B.redoOp(_:)), "z", [.command, .shift]); m.addItem(.separator())
            add(m, "切り取り", #selector(NSText.cut(_:)), "x"); add(m, "コピー", #selector(NSText.copy(_:)), "c"); add(m, "貼り付け", #selector(NSText.paste(_:)), "v")
            add(m, "ここに移動", #selector(B.pasteMove(_:)), "v", [.command, .option]); add(m, "ショートカットを貼り付け", #selector(B.pasteShortcut(_:)))
            add(m, "パスのコピー", #selector(B.copyPath(_:)), "c", [.command, .option]); m.addItem(.separator())
            add(m, "すべて選択", #selector(NSText.selectAll(_:)), "a"); add(m, "選択を反転", #selector(B.invertSelection(_:)))
            m.addItem(.separator()); add(m, "検索", #selector(B.focusSearch(_:)), "f")
        }
        _ = top("表示") { m in
            for v in ViewMode.allCases { add(m, v.title, #selector(B.menuMode(_:)), "\(v.rawValue + 1)"); m.items.last!.tag = v.rawValue; m.items.last!.image = symbol(v.symbol, 13) }
            m.addItem(.separator())
            pref(m, "ナビゲーション ウィンドウ", "showTree"); pref(m, "プレビュー ウィンドウ", "showPreview", "p", [.command, .shift]); pref(m, "ステータス バー", "showStatus"); m.addItem(.separator())
            pref(m, "ファイル名拡張子", "showExt"); pref(m, "隠しファイル", "showHidden", ".", [.command, .shift]); m.addItem(.separator())
            add(m, "最新の情報に更新", #selector(B.refresh(_:)), "r"); add(m, "フルスクリーンにする", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control])
        }
        _ = top("移動") { m in
            add(m, "戻る", #selector(B.goBack(_:)), "["); add(m, "進む", #selector(B.goForward(_:)), "]"); add(m, "上へ", #selector(B.goUp(_:)), up); m.addItem(.separator())
            add(m, "PC", #selector(B.goPC(_:)), "c", [.command, .shift]); add(m, "ホーム", #selector(B.goHome(_:)), "h", [.command, .shift]); add(m, "ごみ箱", #selector(B.goTrash(_:))); m.addItem(.separator())
            add(m, "アドレスを入力", #selector(B.editAddress(_:)), "g", [.command, .shift])
        }
        _ = top("ツール") { m in
            add(m, "ネットワーク ドライブへの接続…", #selector(connect(_:)), "k", me: true); add(m, "ごみ箱を空にする…", #selector(emptyTrash(_:)), me: true); m.addItem(.separator())
            pref(m, "削除の確認メッセージを表示する", "confirmTrash"); pref(m, "開いているフォルダーまでツリーを展開する", "expandTree")
        }
        NSApp.windowsMenu = top("ウィンドウ") { m in add(m, "しまう", #selector(NSWindow.performMiniaturize(_:)), "m"); add(m, "拡大／縮小", #selector(NSWindow.performZoom(_:))) }
        NSApp.helpMenu = top("ヘルプ") { m in add(m, "ショートカット キー", #selector(shortcuts(_:)), me: true) }
        NSApp.mainMenu = bar
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
