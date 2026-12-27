import Foundation
import RenameCore

/// ファイル操作の取り消し。どの操作も「ごみ箱へ入れる」か「移動し直す」で戻せる形で記録する。
public enum UndoStep {
    case moveBack([(at: URL, to: URL)])
    case trash([URL])
    case rename(RenameBatch)   // 全部戻すか、何も変えないかのどちらか
}

public struct UndoEntry {
    public let title: String
    public let steps: [UndoStep]
    public init(_ title: String, _ steps: [UndoStep]) { self.title = title; self.steps = steps }

    /// 実行して逆操作を返す。既存項目は上書きしない。
    public func perform() -> (inverse: UndoEntry?, errors: [Error], touched: [URL]) {
        var inv: [UndoStep] = [], errors: [Error] = [], touched: [URL] = []
        for step in steps.reversed() {
            switch step {
            case .moveBack(let pairs):
                var back: [(at: URL, to: URL)] = [], retrash: [URL] = []
                for p in pairs.reversed() {
                    do {
                        if Naming.exists(p.to) { throw PosixError(EEXIST, p.to.path) }
                        try FileManager.default.moveItem(at: p.at, to: p.to)
                        touched.append(p.to)
                        if Trash.contains(p.at) { retrash.append(p.to) } else { back.append((p.to, p.at)) }
                    } catch { errors.append(error) }
                }
                if !back.isEmpty { inv.append(.moveBack(back)) }
                if !retrash.isEmpty { inv.append(.trash(retrash)) }
            case .rename(let b):
                do {
                    try Renamer.undo(b)
                    let i = b.inverted
                    inv.append(.rename(i)); touched += i.finalPaths.values.map { URL(fileURLWithPath: $0) }
                } catch { errors.append(error) }
            case .trash(let urls):
                var back: [(at: URL, to: URL)] = []
                for u in urls.reversed() {
                    do { back.append((try Trash.put(u), u)) } catch { errors.append(error) }
                }
                if !back.isEmpty { inv.append(.moveBack(back)) }
            }
        }
        return (inv.isEmpty ? nil : UndoEntry(title, inv), errors, touched)
    }
}

public enum Trash {
    public static let home = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash")
    public static func contains(_ url: URL) -> Bool {
        url.pathComponents.contains { $0 == ".Trash" || $0 == ".Trashes" }
    }
    public static func put(_ url: URL) throws -> URL {
        var out: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &out)
        return (out as URL?) ?? home.appendingPathComponent(url.lastPathComponent)
    }
}
