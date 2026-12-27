import AppKit
import RenameCore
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
        let x = NSAlert(); x.messageText = L("ファイル操作を実行中です", "A file operation is in progress"); x.informativeText = L("終了すると、実行中のコピーや移動が途中で止まります。", "If you quit now, the copy or move will stop partway.")
        x.addButton(withTitle: L("キャンセル", "Cancel")); x.addButton(withTitle: L("終了する", "Quit"))
        return x.runModal() == .alertFirstButtonReturn ? .terminateCancel : .terminateNow
    }
    func applicationDockMenu(_ s: NSApplication) -> NSMenu? {
        let m = NSMenu(); m.add(L("新しいウィンドウ", "New Window")) { self.open(.pc, tabOf: nil); NSApp.activate(ignoringOtherApps: true) }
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
        a.messageText = on ? L("MacExplorer を既定のファイラーにしますか？", "Make MacExplorer the default file manager?") : L("既定のファイラーを Finder に戻しますか？", "Make Finder the default file manager again?")
        a.informativeText = on ? L("他のアプリからフォルダーを開く操作と「Finder に表示」が、MacExplorer で開くようになります。\n反映には、各アプリの再起動が必要な場合があります。デスクトップと Dock は引き続き Finder が管理します。", "Folders opened from other apps and “Show in Finder” will open in MacExplorer.\nYou may need to restart those apps. Finder will continue to manage the desktop and the Dock.") : L("フォルダーを開く操作と「Finder に表示」を Finder に戻します。", "Folders and “Show in Finder” will open in Finder again.")
        a.addButton(withTitle: on ? L("既定にする", "Make Default") : L("Finder に戻す", "Use Finder")); a.addButton(withTitle: L("キャンセル", "Cancel"))
        guard a.runModal() == .alertFirstButtonReturn else { return }
        CFPreferencesSetValue("NSFileViewer" as CFString, on ? myID as CFString : nil, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        CFPreferencesSynchronize(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        let app = on ? Bundle.main.bundleURL : URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")
        NSWorkspace.shared.setDefaultApplication(at: app, toOpen: .folder) { e in
            if let e { DispatchQueue.main.async { Jobs.error(L("フォルダーの既定アプリを変更できませんでした", "The default app for folders could not be changed"), e.localizedDescription) } }
        }
    }
    @objc func toggleLogin(_ s: Any?) {
        do { if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() } }
        catch { Jobs.error(L("ログイン時の起動を変更できません", "The login setting could not be changed"), error.localizedDescription) }
    }
    @objc func fullDisk(_ s: Any?) { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!) }
    @objc func emptyTrash(_ s: Any?) { Jobs.shared.emptyTrash(window: NSApp.keyWindow) }
    @objc func togglePref(_ i: NSMenuItem) { Prefs.toggle(i.representedObject as! String) }
    @objc func openNew(_ s: Any?) { open(.pc, tabOf: nil) }
    @objc func connect(_ s: Any?) {
        let a = NSAlert(); a.messageText = L("ネットワーク ドライブへの接続", "Connect to a Network Drive"); a.informativeText = L("例: \\\\server\\share または smb://server/share", "Example: \\\\server\\share or smb://server/share")
        let f = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24)); f.stringValue = "smb://"; a.accessoryView = f; a.window.initialFirstResponder = f
        a.addButton(withTitle: L("接続", "Connect")); a.addButton(withTitle: L("キャンセル", "Cancel"))
        guard a.runModal() == .alertFirstButtonReturn else { return }
        var t = f.stringValue.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("\\\\") { t = "smb:" + t.replacingOccurrences(of: "\\", with: "/") }
        if let u = URL(string: t), u.scheme != nil, u.host != nil { NSWorkspace.shared.open(u) } else { Jobs.error(L("アドレスが正しくありません", "The address is not valid"), t) }
    }
    @objc func shortcuts(_ s: Any?) {
        let a = NSAlert(); a.messageText = L("ショートカット キー", "Keyboard Shortcuts")
        a.informativeText = L("""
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
        """, """
        Enter … Open　　Space … Quick Look
        F2 … Rename　　Shift+F2 … Batch rename　　F5 … Refresh　　F3 / Ctrl+F … Search
        Del (fn+delete) / ⌘delete … Move to Trash
        Shift+Del … Delete permanently
        Backspace / Alt+← … Back　　Alt+→ … Forward　　Alt+↑ … Up
        Ctrl or ⌘ + C / X / V / Z / A … Copy / Cut / Paste / Undo / Select all
        Ctrl+Shift+N … New folder
        Ctrl+N / T / W … New window / New tab / Close
        Ctrl+L / Alt+D … Address bar　　Ctrl+Shift+C … Copy as path
        Alt+Enter … Properties　　Alt+P … Preview
        Ctrl+Shift+1–6 … View mode　　Ctrl+H … Hidden files
        (Alt is the option key)

        Dragging: moves within a drive, copies to another drive
        option … Copy　　shift / ⌘ … Move　　control … Shortcut
        """)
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
            add(m, L("MacExplorer について", "About MacExplorer"), #selector(NSApplication.orderFrontStandardAboutPanel(_:))); m.addItem(.separator())
            add(m, L("既定のファイラーにする…", "Make Default File Manager…"), #selector(toggleDefault(_:)), me: true)
            add(m, L("ログイン時に起動", "Open at Login"), #selector(toggleLogin(_:)), me: true)
            add(m, L("フルディスクアクセスの設定…", "Full Disk Access Settings…"), #selector(fullDisk(_:)), me: true); m.addItem(.separator())
            add(m, L("MacExplorer を隠す", "Hide MacExplorer"), #selector(NSApplication.hide(_:)), "h"); add(m, L("ほかを隠す", "Hide Others"), #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option])
            m.addItem(.separator()); add(m, L("MacExplorer を終了", "Quit MacExplorer"), #selector(NSApplication.terminate(_:)), "q")
        }
        _ = top(L("ファイル", "File")) { m in
            add(m, L("新しいウィンドウ", "New Window"), #selector(openNew(_:)), "n", me: true); add(m, L("新しいタブ", "New Tab"), #selector(B.newTab(_:)), "t"); m.addItem(.separator())
            add(m, L("新しいフォルダー", "New Folder"), #selector(B.newFolder(_:)), "n", [.command, .shift]); add(m, L("新しいテキスト ドキュメント", "New Text Document"), #selector(B.newTextFile(_:))); m.addItem(.separator())
            add(m, L("開く", "Open"), #selector(B.openItem(_:)), down); add(m, L("ターミナルで開く", "Open in Terminal"), #selector(B.openTerminal(_:))); m.addItem(.separator())
            add(m, L("ZIP ファイルに圧縮する", "Compress to ZIP File"), #selector(B.compress(_:))); add(m, L("すべて展開", "Extract All"), #selector(B.extractAll(_:))); m.addItem(.separator())
            add(m, L("削除", "Delete"), #selector(B.deleteItem(_:))); add(m, L("完全に削除…", "Delete Permanently…"), #selector(B.deleteForever(_:))); add(m, L("名前の変更", "Rename"), #selector(B.renameItem(_:))); add(m, L("名前の一括変更…", "Batch Rename…"), #selector(B.batchRename(_:)))
            add(m, L("プロパティ", "Properties"), #selector(B.showProperties(_:)), "i"); m.addItem(.separator())
            add(m, L("閉じる", "Close"), #selector(NSWindow.performClose(_:)), "w")
        }
        _ = top(L("編集", "Edit")) { m in
            add(m, L("元に戻す", "Undo"), #selector(B.undoOp(_:)), "z"); add(m, L("やり直し", "Redo"), #selector(B.redoOp(_:)), "z", [.command, .shift]); m.addItem(.separator())
            add(m, L("切り取り", "Cut"), #selector(NSText.cut(_:)), "x"); add(m, L("コピー", "Copy"), #selector(NSText.copy(_:)), "c"); add(m, L("貼り付け", "Paste"), #selector(NSText.paste(_:)), "v")
            add(m, L("ここに移動", "Move Here"), #selector(B.pasteMove(_:)), "v", [.command, .option]); add(m, L("ショートカットを貼り付け", "Paste Shortcut"), #selector(B.pasteShortcut(_:)))
            add(m, L("パスのコピー", "Copy as Path"), #selector(B.copyPath(_:)), "c", [.command, .option]); m.addItem(.separator())
            add(m, L("すべて選択", "Select All"), #selector(NSText.selectAll(_:)), "a"); add(m, L("選択を反転", "Invert Selection"), #selector(B.invertSelection(_:)))
            m.addItem(.separator()); add(m, L("検索", "Search"), #selector(B.focusSearch(_:)), "f")
        }
        _ = top(L("表示", "View")) { m in
            for v in ViewMode.allCases { add(m, v.title, #selector(B.menuMode(_:)), "\(v.rawValue + 1)"); m.items.last!.tag = v.rawValue; m.items.last!.image = symbol(v.symbol, 13) }
            m.addItem(.separator())
            pref(m, L("ナビゲーション ウィンドウ", "Navigation Pane"), "showTree"); pref(m, L("プレビュー ウィンドウ", "Preview Pane"), "showPreview", "p", [.command, .shift]); pref(m, L("ステータス バー", "Status Bar"), "showStatus"); m.addItem(.separator())
            pref(m, L("ファイル名拡張子", "File Name Extensions"), "showExt"); pref(m, L("隠しファイル", "Hidden Files"), "showHidden", ".", [.command, .shift]); m.addItem(.separator())
            add(m, L("最新の情報に更新", "Refresh"), #selector(B.refresh(_:)), "r"); add(m, L("フルスクリーンにする", "Enter Full Screen"), #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control])
        }
        _ = top(L("移動", "Go")) { m in
            add(m, L("戻る", "Back"), #selector(B.goBack(_:)), "["); add(m, L("進む", "Forward"), #selector(B.goForward(_:)), "]"); add(m, L("上へ", "Up"), #selector(B.goUp(_:)), up); m.addItem(.separator())
            add(m, "PC", #selector(B.goPC(_:)), "c", [.command, .shift]); add(m, L("ホーム", "Home"), #selector(B.goHome(_:)), "h", [.command, .shift]); add(m, L("ごみ箱", "Trash"), #selector(B.goTrash(_:))); m.addItem(.separator())
            add(m, L("アドレスを入力", "Go to Address"), #selector(B.editAddress(_:)), "g", [.command, .shift])
        }
        _ = top(L("ツール", "Tools")) { m in
            add(m, L("ネットワーク ドライブへの接続…", "Connect to Network Drive…"), #selector(connect(_:)), "k", me: true); add(m, L("ごみ箱を空にする…", "Empty Trash…"), #selector(emptyTrash(_:)), me: true); m.addItem(.separator())
            pref(m, L("削除の確認メッセージを表示する", "Confirm Before Deleting"), "confirmTrash"); pref(m, L("開いているフォルダーまでツリーを展開する", "Expand Tree to Open Folder"), "expandTree")
        }
        NSApp.windowsMenu = top(L("ウィンドウ", "Window")) { m in add(m, L("しまう", "Minimize"), #selector(NSWindow.performMiniaturize(_:)), "m"); add(m, L("拡大／縮小", "Zoom"), #selector(NSWindow.performZoom(_:))) }
        NSApp.helpMenu = top(L("ヘルプ", "Help")) { m in add(m, L("ショートカット キー", "Keyboard Shortcuts"), #selector(shortcuts(_:)), me: true) }
        NSApp.mainMenu = bar
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
