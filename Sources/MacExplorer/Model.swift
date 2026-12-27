import AppKit
import RenameCore
import ExplorerCore
import UniformTypeIdentifiers

enum Location: Equatable {
    case pc
    case folder(URL)
    case search(URL, String)

    /// URL の末尾 "/" の有無に左右されないようパスで比べる
    static func == (a: Location, b: Location) -> Bool {
        switch (a, b) {
        case (.pc, .pc): return true
        case (.folder(let x), .folder(let y)): return x.path == y.path
        case (.search(let x, let p), .search(let y, let q)): return x.path == y.path && p == q
        default: return false
        }
    }
    var folder: URL? { if case .folder(let u) = self { return u }; return nil }
    var title: String {
        switch self {
        case .pc: return "PC"
        case .folder(let u): return Location.name(of: u)
        case .search(let u, let q): return L("“\(q)” - \(Location.name(of: u)) の検索結果", "“\(q)” - Search results in \(Location.name(of: u))")
        }
    }
    static func name(of u: URL) -> String {
        if u.path == Trash.home.path { return L("ごみ箱", "Trash") }
        if u.path == "/" { return (try? u.resourceValues(forKeys: [.volumeNameKey]))?.volumeName ?? "Macintosh HD" }
        if let c = CloudDrives.name(ofRoot: u) { return c }
        return (try? u.resourceValues(forKeys: [.localizedNameKey]))?.localizedName ?? Naming.shownName(u.lastPathComponent)
    }
}

extension URL {
    /// 末尾の "/" や ".." を除いた比較用・表示用の URL
    var clean: URL { URL(fileURLWithPath: standardizedFileURL.path) }
}

struct FileItem: Equatable {
    let url: URL
    let shown: String
    let isDirectory: Bool      // リンク先も含めてフォルダーとして開けるか
    let isPackage: Bool
    let isSymlink: Bool
    let isAlias: Bool
    let isHidden: Bool
    let size: Int64?
    let modified: Date?
    let created: Date?
    let kind: String

    var isFolder: Bool { isDirectory && !isPackage }

    static let keys: Set<URLResourceKey> = [
        .isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .isAliasFileKey, .isHiddenKey, .fileSizeKey,
        .contentModificationDateKey, .creationDateKey, .localizedTypeDescriptionKey, .localizedNameKey,
    ]

    /// source: 属性を先読み済みの URL(url と同じ項目を指す別表記)
    init(_ url: URL, showExtensions: Bool, source: URL? = nil) {
        self.url = url
        let v = try? (source ?? url).resourceValues(forKeys: Self.keys)
        isSymlink = v?.isSymbolicLink ?? false
        var dir = v?.isDirectory ?? false, pkg = v?.isPackage ?? false
        if isSymlink {
            let t = try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
            dir = t?.isDirectory ?? false; pkg = t?.isPackage ?? false
        }
        isDirectory = dir; isPackage = pkg
        isAlias = (v?.isAliasFile ?? false) && !isSymlink
        isHidden = (v?.isHidden ?? false) || url.lastPathComponent.hasPrefix(".")
        size = dir ? nil : v?.fileSize.map(Int64.init)
        modified = v?.contentModificationDate
        created = v?.creationDate
        let raw = Naming.shownName(url.lastPathComponent)
        if dir && (!pkg || url.pathExtension == "app") {
            shown = v?.localizedName ?? raw
        } else if showExtensions {
            shown = raw
        } else {
            shown = Naming.shownName(Naming.split(url.lastPathComponent).stem)
        }
        if isSymlink || isAlias { kind = L("ショートカット", "Shortcut") }
        else if dir && !pkg { kind = L("ファイル フォルダー", "File folder") }
        else { kind = v?.localizedTypeDescription ?? L("ファイル", "File") }
    }
}

enum SortKey: String, CaseIterable {
    case name, modified, kind, size, created
    var title: String {
        switch self {
        case .name: return L("名前", "Name")
        case .modified: return L("更新日時", "Date Modified")
        case .kind: return L("種類", "Type")
        case .size: return L("サイズ", "Size")
        case .created: return L("作成日時", "Date Created")
        }
    }
}

enum ViewMode: Int, CaseIterable {
    case extraLarge, large, medium, small, list, details
    var title: String { [L("特大アイコン", "Extra Large Icons"), L("大アイコン", "Large Icons"), L("中アイコン", "Medium Icons"), L("小アイコン", "Small Icons"), L("一覧", "List"), L("詳細", "Details")][rawValue] }
    var iconSize: CGFloat { [192, 96, 48, 16, 16, 16][rawValue] }
    var isTile: Bool { rawValue <= 2 }
    var symbol: String { ["square", "square.grid.2x2", "square.grid.3x2", "list.bullet.below.rectangle", "list.bullet", "list.bullet.rectangle"][rawValue] }
}

extension Array where Element == FileItem {
    /// Windows と同様にフォルダーを先頭にまとめて並べる
    func sorted(by key: SortKey, ascending: Bool) -> [FileItem] {
        sorted { a, b in
            if a.isFolder != b.isFolder { return a.isFolder }
            func name() -> ComparisonResult { a.shown.localizedStandardCompare(b.shown) }
            var r: ComparisonResult
            switch key {
            case .name: r = name()
            case .modified: r = (a.modified ?? .distantPast).compare(b.modified ?? .distantPast)
            case .created: r = (a.created ?? .distantPast).compare(b.created ?? .distantPast)
            case .kind: r = a.kind.localizedStandardCompare(b.kind)
            case .size: r = (a.size ?? -1) < (b.size ?? -1) ? .orderedAscending : (a.size ?? -1) > (b.size ?? -1) ? .orderedDescending : .orderedSame
            }
            if r == .orderedSame { return name() == .orderedAscending }
            return r == (ascending ? .orderedAscending : .orderedDescending)
        }
    }
}

enum Prefs {
    static let d = UserDefaults.standard
    static let changed = Notification.Name("MXPrefsChanged")
    static func register() {
        d.register(defaults: ["showExt": true, "viewMode": ViewMode.details.rawValue, "sortKey": "name", "sortAsc": true,
                              "showTree": true, "showStatus": true, "confirmTrash": false, "expandTree": true])
    }
    static func flag(_ k: String) -> Bool { d.bool(forKey: k) }
    static func toggle(_ k: String) { d.set(!d.bool(forKey: k), forKey: k); NotificationCenter.default.post(name: changed, object: nil) }
    static var showHidden: Bool { flag("showHidden") }
    static var showExtensions: Bool { flag("showExt") }
    static var viewMode: ViewMode {
        get { ViewMode(rawValue: d.integer(forKey: "viewMode")) ?? .details }
        set { d.set(newValue.rawValue, forKey: "viewMode") }
    }
    static var sortKey: SortKey {
        get { SortKey(rawValue: d.string(forKey: "sortKey") ?? "") ?? .name }
        set { d.set(newValue.rawValue, forKey: "sortKey") }
    }
    static var sortAscending: Bool { get { flag("sortAsc") } set { d.set(newValue, forKey: "sortAsc") } }
    static var pinned: [URL] {
        get {
            if let p = d.stringArray(forKey: "pinned") { return p.map { URL(fileURLWithPath: $0) } }
            let home = FileManager.default.homeDirectoryForCurrentUser
            return ["Desktop", "Downloads", "Documents", "Pictures", "Music", "Movies"].map { home.appendingPathComponent($0) }
                + [URL(fileURLWithPath: "/Applications")]
        }
        set { d.set(newValue.map(\.path), forKey: "pinned"); NotificationCenter.default.post(name: changed, object: nil) }
    }
}

enum Fmt {
    static let date: DateFormatter = { let f = DateFormatter(); f.dateFormat = "yyyy/MM/dd HH:mm"; return f }()
    /// エクスプローラーの「サイズ」列と同じ KB 切り上げ表記
    static func kb(_ n: Int64) -> String { NumberFormatter.localizedString(from: NSNumber(value: (n + 1023) / 1024), number: .decimal) + " KB" }
    static func bytes(_ n: Int64) -> String {
        var v = Double(n); let units = [L("バイト", "bytes"), "KB", "MB", "GB", "TB", "PB"]; var i = 0
        while v >= 1024 && i < 5 { v /= 1024; i += 1 }
        return i == 0 ? L("\(n) バイト", "\(counted(Int(n), "byte"))") : String(format: v >= 100 ? "%.0f %@" : v >= 10 ? "%.1f %@" : "%.2f %@", v, units[i])
    }
}

/// ディスク上の一覧を読む。メインスレッド外で呼ぶ。
enum Lister {
    static func list(_ dir: URL, hidden: Bool, ext: Bool) throws -> [FileItem] {
        let urls = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: Array(FileItem.keys), options: [])
        // /tmp や /var では "/private/…" で返ってくるので、表示中フォルダー基準のパスにそろえる
        let rebase = urls.first.map { $0.deletingLastPathComponent().path != dir.path } ?? false
        return urls.compactMap { x in
            let u = rebase ? dir.appendingPathComponent(x.lastPathComponent) : x
            let i = FileItem(u, showExtensions: ext, source: x)
            if u.lastPathComponent == ".DS_Store" || u.lastPathComponent == ".localized" || u.lastPathComponent.hasPrefix(".mx-") { return nil }
            return i.isHidden && !hidden ? nil : i
        }
    }
    static func volumes() -> [URL] {
        (FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: [.skipHiddenVolumes]) ?? [])
            .filter { $0.path == "/" || $0.path.hasPrefix("/Volumes/") }
    }
}

/// 表示中フォルダーの変更監視(FSEvents)
final class FolderWatcher {
    private var stream: FSEventStreamRef?
    private let real: String
    private let onChange: () -> Void
    init(_ url: URL, onChange: @escaping () -> Void) {
        real = (Darwin.realpath(url.path, nil).map { p in defer { free(p) }; return String(cString: p) }) ?? url.path
        self.onChange = onChange
        var ctx = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let cb: FSEventStreamCallback = { _, info, n, paths, flags, _ in
            let me = Unmanaged<FolderWatcher>.fromOpaque(info!).takeUnretainedValue()
            let list = unsafeBitCast(paths, to: NSArray.self) as? [String] ?? []
            let must = FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagRootChanged)
            for i in 0..<n {
                let p = list[i].count > 1 && list[i].hasSuffix("/") ? String(list[i].dropLast()) : list[i]
                if p == me.real || flags[i] & must != 0 { me.onChange(); return }
            }
        }
        stream = FSEventStreamCreate(nil, cb, &ctx, [real] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.4,
                                     FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagWatchRoot))
        if let s = stream { FSEventStreamSetDispatchQueue(s, .main); FSEventStreamStart(s) }
    }
    deinit { if let s = stream { FSEventStreamStop(s); FSEventStreamInvalidate(s); FSEventStreamRelease(s) } }
}

enum Icons {
    private static let cache = NSCache<NSString, NSImage>()
    static func icon(_ item: FileItem) -> NSImage {
        let ext = item.url.pathExtension.lowercased()
        // アプリ・フォルダー・拡張子なしは個別アイコンを持ち得る
        if item.isDirectory || item.isAlias || item.isSymlink || ext.isEmpty { return icon(path: item.url.path, stamp: item.modified) }
        let key = "ext:\(ext)" as NSString
        if let i = cache.object(forKey: key) { return i }
        let i = NSWorkspace.shared.icon(for: UTType(filenameExtension: ext) ?? .data)
        cache.setObject(i, forKey: key)
        return i
    }
    static func icon(path: String, stamp: Date? = nil) -> NSImage {
        let key = "\(path)|\(stamp?.timeIntervalSince1970 ?? 0)" as NSString
        if let i = cache.object(forKey: key) { return i }
        let i = NSWorkspace.shared.icon(forFile: path)
        cache.setObject(i, forKey: key)
        return i
    }
}

func symbol(_ name: String, _ size: CGFloat = 14) -> NSImage {
    let i = NSImage(systemSymbolName: name, accessibilityDescription: nil) ?? NSImage(systemSymbolName: "questionmark", accessibilityDescription: nil)!
    return i.withSymbolConfiguration(.init(pointSize: size, weight: .regular)) ?? i
}

extension NSMenu {
    /// クロージャで動くメニュー項目
    @discardableResult
    func add(_ title: String, symbol s: String? = nil, on: Bool = false, enabled: Bool = true, _ run: @escaping () -> Void) -> NSMenuItem {
        autoenablesItems = false
        let t = MenuAction(run)
        let i = NSMenuItem(title: title, action: #selector(MenuAction.fire), keyEquivalent: "")
        i.target = t; i.representedObject = t; i.state = on ? .on : .off; i.isEnabled = enabled
        if let s { i.image = symbol(s, 13) }
        addItem(i)
        return i
    }
    func submenu(_ title: String, symbol s: String? = nil, _ build: (NSMenu) -> Void) {
        let i = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        if let s { i.image = symbol(s, 13) }
        let m = NSMenu(title: title); m.autoenablesItems = false; build(m); i.submenu = m; addItem(i)
    }
    func line() { if let l = items.last, !l.isSeparatorItem { addItem(.separator()) } }
}
final class MenuAction: NSObject {
    let run: () -> Void
    init(_ r: @escaping () -> Void) { run = r }
    @objc func fire() { run() }
}
