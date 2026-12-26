import AppKit
import ExplorerCore

/// クリック処理の時刻記録(デバッグビルドで MX_TRACE=<ログファイル> のときだけ動く)
func trace(_ s: @autoclosure () -> String) {
    #if DEBUG
    guard let f = Trace.file else { return }
    f.write(String(format: "%.1f %@\n", ProcessInfo.processInfo.systemUptime * 1000, s()).data(using: .utf8)!)
    #endif
}

#if DEBUG
enum Trace {
    static let file: FileHandle? = ProcessInfo.processInfo.environment["MX_TRACE"].flatMap { FileManager.default.createFile(atPath: $0, contents: nil); return FileHandle(forWritingAtPath: $0) }
    static var monitor: Any?
    static func start() {
        guard file != nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { e in
            trace("\(e.type == .leftMouseDown ? "DOWN" : "UP") clicks=\(e.clickCount) 配送遅れ=\(String(format: "%.1f", (ProcessInfo.processInfo.systemUptime - e.timestamp) * 1000))"); return e
        }
        NotificationCenter.default.addObserver(forName: NSTableView.selectionDidChangeNotification, object: nil, queue: nil) { n in trace("SELECT \(type(of: n.object!))") }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            guard let t = (NSApp.windows.first { $0 is ExplorerWindow } as? ExplorerWindow)?.browser?.list.table else { return }
            for g in t.gestureRecognizers { trace("GR \(type(of: g)) clicks=\((g as? NSClickGestureRecognizer)?.numberOfClicksRequired ?? 0) delays=\(g.delaysPrimaryMouseButtonEvents) enabled=\(g.isEnabled)") }
            trace("doubleClickInterval=\(NSEvent.doubleClickInterval)")
        }
    }
}
/// クリックの応答時間を測る。 MX_BENCH=<フォルダー> MX_PASTEBOARD=mxtest で実行
@MainActor enum Bench {
    static func ms(_ f: () -> Void) -> Double { let t = DispatchTime.now().uptimeNanoseconds; f(); return Double(DispatchTime.now().uptimeNanoseconds - t) / 1e6 }
    static func line(_ n: String, _ v: [Double]) { let s = v.sorted(); print(n, String(format: "median %.1f ms  max %.1f ms  (n=%d)", s[s.count / 2], s.last!, s.count)); fflush(stdout) }
    static func run(_ app: AppDelegate, _ dir: String) async {
        let u = URL(fileURLWithPath: dir).clean
        app.open(.folder(u), tabOf: nil)
        let w = app.testWindow!, b = w.browser!, t = b.list.table
        try? await Task.sleep(nanoseconds: 2_500_000_000)
        let n = min(b.list.items.count, 20); print("items", b.list.items.count)
        guard n > 1 else { exit(1) }
        print("active", NSApp.isActive, "key", w.isKeyWindow, "gestures", t.gestureRecognizers.map { type(of: $0) })
        for direct in [false, true] {
            var lat: [Double] = [], block: [Double] = [], missed = 0
            for i in 0..<10 {
                let r = (i * 2 + 1) % n
                let p = t.convert(NSPoint(x: 120, y: t.rect(ofRow: r).midY), to: nil)
                func e(_ k: NSEvent.EventType, _ dt: Double) -> NSEvent { NSEvent.mouseEvent(with: k, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime + dt, windowNumber: w.windowNumber, context: nil, eventNumber: i, clickCount: 1, pressure: k == .leftMouseDown ? 1 : 0)! }
                let hit = w.contentView!.superview!.hitTest(p)
                if i == 0 { print("hit", hit.map { "\(type(of: $0))" } ?? "nil", "firstMouse", hit?.acceptsFirstMouse(for: nil) ?? false) }
                let t0 = DispatchTime.now().uptimeNanoseconds
                func since() -> Double { Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6 }
                // 実際のクリックと同じく 80ms 後にボタンを離す
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.08) { let up = e(.leftMouseUp, 0); DispatchQueue.main.async { NSApp.postEvent(up, atStart: false) }; CFRunLoopWakeUp(CFRunLoopGetMain()) }
                b.list.select([], scroll: false)
                var seen: Double?
                let obs = NotificationCenter.default.addObserver(forName: NSTableView.selectionDidChangeNotification, object: t, queue: nil) { _ in if seen == nil { seen = since() } }
                if direct { (hit ?? t).mouseDown(with: e(.leftMouseDown, 0)) } else { NSApp.sendEvent(e(.leftMouseDown, 0)) }
                block.append(since())
                while seen == nil && since() < 900 { try? await Task.sleep(nanoseconds: 2_000_000) }
                NotificationCenter.default.removeObserver(obs)
                if let x = seen { lat.append(x) } else { missed += 1 }
                try? await Task.sleep(nanoseconds: 120_000_000)
            }
            print(direct ? "[直接]" : "[ウィンドウ経由]", "反応なし", missed); line("  mouseDown の占有", block); if !lat.isEmpty { line("  選択までの時間", lat) }
        }
        line("selectionChanged", (0..<20).map { _ in ms { b.selectionChanged() } })
        line("  hasFiles", (0..<20).map { _ in ms { _ = FileClipboard.hasFiles } })
        line("  空き容量", (0..<20).map { _ in ms { _ = try? URL(fileURLWithPath: u.path).resourceValues(forKeys: [.volumeAvailableCapacityKey]) } })
        line("tree.refresh", (0..<5).map { _ in ms { b.tree.refresh(u) } })
        line("Lister.list", (0..<5).map { _ in ms { _ = try? Lister.list(u, hidden: false, ext: true) } })
        let items = b.list.items
        line("setItems+描画", (0..<5).map { _ in ms { b.list.setItems(items, select: nil, search: false, resetScroll: false); w.layoutIfNeeded(); w.displayIfNeeded() } })
        // 放置中にメインスレッドが止まる時間と再読み込み回数
        var stall = 0.0, last = Date(); let r0 = b.reloads
        let end = Date().addingTimeInterval(5)
        while Date() < end { try? await Task.sleep(nanoseconds: 5_000_000); stall = max(stall, Date().timeIntervalSince(last)); last = Date() }
        print(String(format: "放置5秒: 最大停止 %.0f ms, 再読み込み %d 回", stall * 1000, b.reloads - r0))
        exit(0)
    }
}
#endif
