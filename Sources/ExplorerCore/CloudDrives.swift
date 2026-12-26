import Foundation

/// Finder の「場所」に出るクラウド ドライブ。
/// OneDrive / Google Drive / Dropbox / Box などは ~/Library/CloudStorage/<サービス>-<アカウント> に現れる。
public enum CloudDrives {
    public struct Drive: Equatable { public let url: URL; public let name: String }

    private static let home = FileManager.default.homeDirectoryForCurrentUser
    public static let iCloud = home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs")
    public static let storage: URL = {
        #if DEBUG
        if let p = ProcessInfo.processInfo.environment["MX_CLOUDROOT"] { return URL(fileURLWithPath: p).standardizedFileURL }
        #endif
        return home.appendingPathComponent("Library/CloudStorage")
    }()

    public static func all() -> [Drive] {
        (Naming.exists(iCloud) ? [Drive(url: iCloud, name: "iCloud Drive")] : []) + list(in: storage)
    }
    /// path がクラウド ドライブの最上位なら、その表示名
    public static func name(ofRoot url: URL) -> String? {
        if url.path == iCloud.path { return "iCloud Drive" }
        guard url.deletingLastPathComponent().path == storage.path else { return nil }
        return list(in: storage).first { $0.url.lastPathComponent == url.lastPathComponent }?.name
    }
    /// path を含むクラウド ドライブの最上位
    public static func root(containing path: String) -> String? {
        if path == iCloud.path || path.hasPrefix(iCloud.path + "/") { return iCloud.path }
        guard path.hasPrefix(storage.path + "/") else { return nil }
        let first = path.dropFirst(storage.path.count + 1).prefix { $0 != "/" }
        return first.isEmpty ? nil : storage.path + "/" + first
    }

    static func list(in dir: URL) -> [Drive] {
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).filter { n in
            var d: ObjCBool = false
            return !n.hasPrefix(".") && FileManager.default.fileExists(atPath: dir.path + "/" + n, isDirectory: &d) && d.boolValue
        }
        let parts = names.map { split($0) }
        return zip(names, parts).map { raw, p in
            let alone = parts.filter { $0.service == p.service }.count == 1
            // Google Drive 等はアカウント名(メールアドレス)なので、1 つだけなら省く
            let hide = p.account.isEmpty || p.account == "Personal" || (alone && p.account.contains("@"))
            return Drive(url: dir.appendingPathComponent(raw, isDirectory: true), name: hide ? p.service : "\(p.service) - \(p.account)")
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    private static func split(_ raw: String) -> (service: String, account: String) {
        let i = raw.firstIndex(of: "-") ?? raw.endIndex
        let s = String(raw[..<i]), a = i == raw.endIndex ? "" : String(raw[raw.index(after: i)...])
        return ((["GoogleDrive": "Google Drive", "ProtonDrive": "Proton Drive"][s] ?? s), Naming.shownName(a))
    }
}
