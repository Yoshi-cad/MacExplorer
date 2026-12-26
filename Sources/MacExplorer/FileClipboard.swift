import AppKit

/// Finder と相互にコピーできるクリップボード。「切り取り」の印だけ独自形式で付ける。
enum FileClipboard {
    static let cutType = NSPasteboard.PasteboardType("jp.local.macexplorer.cut")
    static let changed = Notification.Name("MXClipboardChanged")
    /// MX_PASTEBOARD を指定すると、自動テストがユーザーのクリップボードに触れない
    private static let board: NSPasteboard = ProcessInfo.processInfo.environment["MX_PASTEBOARD"].map { NSPasteboard(name: .init($0)) } ?? .general
    private static var cutCount = -1
    private static var cutSet: Set<String> = []

    static func write(_ urls: [URL], cut: Bool) {
        let pb = board
        pb.clearContents()
        let items = urls.enumerated().map { i, u -> NSPasteboardItem in
            let it = NSPasteboardItem()
            it.setString(u.absoluteString, forType: .fileURL)
            it.setString(u.path, forType: .string)
            if cut && i == 0 { it.setString("1", forType: cutType) }
            return it
        }
        pb.writeObjects(items)
        cutCount = cut ? pb.changeCount : -1
        cutSet = cut ? Set(urls.map(\.path)) : []
        NotificationCenter.default.post(name: changed, object: nil)
    }
    static func read() -> (urls: [URL], cut: Bool) {
        let pb = board
        let urls = (pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? [])
            .map { (($0 as NSURL).filePathURL ?? $0).clean }
        return (urls, pb.types?.contains(cutType) ?? false)
    }
    private static var checked: (count: Int, has: Bool) = (-1, false)
    /// 選択のたびに呼ばれるので、クリップボードが変わったときだけ中身を調べる
    static var hasFiles: Bool {
        let n = board.changeCount
        if checked.count != n { checked = (n, board.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])) }
        return checked.has
    }
    static func isCut(_ u: URL) -> Bool { cutCount == board.changeCount && cutSet.contains(u.path) }
    static func clearCut() {
        if board.types?.contains(cutType) ?? false { board.clearContents() }
        cutSet = []; cutCount = -1
        NotificationCenter.default.post(name: changed, object: nil)
    }
    static func copyText(_ s: String) {
        board.clearContents(); board.setString(s, forType: .string)
        NotificationCenter.default.post(name: changed, object: nil)
    }
}

/// ドラッグ＆ドロップの規則。同じボリュームなら移動、別ボリュームならコピー。
enum DropRules {
    static let types: [NSPasteboard.PasteboardType] = [.fileURL] + NSFilePromiseReceiver.readableDraggedTypes.map { .init($0) }

    static func urls(_ info: NSDraggingInfo) -> [URL] {
        (info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? [])
            .map { (($0 as NSURL).filePathURL ?? $0).clean }
    }
    static func operation(_ info: NSDraggingInfo, to dest: URL) -> NSDragOperation {
        let src = urls(info), mask = info.draggingSourceOperationMask
        if src.isEmpty {
            return info.draggingPasteboard.canReadObject(forClasses: [NSFilePromiseReceiver.self]) ? .copy : []
        }
        let d = dest.path
        for s in src where d == s.path || d.hasPrefix(s.path + "/") { return [] }
        let f = NSEvent.modifierFlags
        var op: NSDragOperation
        if f.contains(.option) && f.contains(.command) || f.contains(.control) { op = .link }
        else if f.contains(.option) { op = .copy }
        else if f.contains(.command) || f.contains(.shift) { op = .move }
        else {
            func vol(_ u: URL) -> NSObject? { (try? u.resourceValues(forKeys: [.volumeIdentifierKey]))?.volumeIdentifier as? NSObject }
            op = vol(src[0]) == vol(dest) ? .move : .copy
        }
        if op == .move && src.allSatisfy({ $0.deletingLastPathComponent().path == d }) { return [] }
        if !mask.contains(op) { op = mask.contains(.copy) ? .copy : mask.contains(.move) ? .move : [] }
        return op
    }
}
