import Foundation
import RenameCore

/// コピー／移動を 1 件実行するエンジン。バックグラウンドスレッドで run() を呼ぶ。
/// 上書きは必ず「別名で書き込み → 入れ替え」で行い、失敗や中止で元ファイルを壊さない。
public final class FileTransfer {
    public enum Kind { case copy, move }
    public enum ConflictChoice { case replace, skip, keepBoth, cancel }
    public enum ErrorChoice { case retry, skip, cancel }
    public struct Conflict {
        public let source: URL, destination: URL
        public let isFolderMerge: Bool
        public let canReplace: Bool
    }
    public struct Progress {
        public var totalBytes: Int64 = 0, doneBytes: Int64 = 0
        public var totalItems = 0, doneItems = 0
        public var current = ""
        public var scanning = true
    }
    public struct Outcome {
        public var results: [URL] = []
        /// 丸ごと新規に作られた項目(取り消し = ごみ箱へ)
        public var created: [URL] = []
        /// 丸ごと移動した項目(取り消し = 元へ戻す)
        public var moved: [(from: URL, to: URL)] = []
        public var failures: [(URL, Error)] = []
        public var cancelled = false
    }

    public let kind: Kind, sources: [URL], destination: URL
    public var onConflict: (Conflict) -> (ConflictChoice, applyToAll: Bool) = { _ in (.skip, false) }
    public var onError: (URL, Error) -> ErrorChoice = { _, _ in .skip }

    private let lock = NSLock()
    private var _progress = Progress()
    private var _cancelled = false
    private var fileChoice: ConflictChoice?
    private var folderChoice: ConflictChoice?
    private var fileBase: Int64 = 0
    private var copyErrno: Int32 = 0
    private var outcome = Outcome()

    private struct Cancelled: Error {}

    public init(_ kind: Kind, sources: [URL], to destination: URL) {
        self.kind = kind; self.sources = sources; self.destination = destination
    }

    public var progress: Progress { lock.lock(); defer { lock.unlock() }; return _progress }
    public func cancel() { lock.lock(); _cancelled = true; lock.unlock() }
    private var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return _cancelled }
    private func update(_ f: (inout Progress) -> Void) { lock.lock(); f(&_progress); lock.unlock() }
    private func check() throws { if isCancelled { throw Cancelled() } }

    public func run() -> Outcome {
        do {
            let dstDev = Posix.statOf(destination.path)?.st_dev
            for s in sources {
                let sameDev = Posix.lstatOf(s.path)?.st_dev == dstDev
                if kind == .move && sameDev { update { $0.totalItems += 1 } } else { try scan(s.path) }
            }
            update { $0.scanning = false }
            for s in sources {
                try check()
                try topLevel(s)
            }
        } catch { outcome.cancelled = true }
        return outcome
    }

    private func scan(_ path: String) throws {
        try check()
        guard let s = Posix.lstatOf(path) else { return }
        update { $0.totalItems += 1; if s.isRegular { $0.totalBytes += s.st_size } }
        if s.isDir, let names = try? Posix.readdir(path) {
            for n in names { try scan(path + "/" + n) }
        }
    }

    // MARK: 最上位項目

    private func topLevel(_ src: URL) throws {
        let name = src.lastPathComponent
        guard let s = Posix.lstatOf(src.path) else {
            return try fail(src, PosixError(ENOENT, src.path))
        }
        let dstReal = Posix.realpathOf(destination.path)
        if s.isDir {
            let srcReal = Posix.realpathOf(src.path)
            if dstReal == srcReal || dstReal.hasPrefix(srcReal == "/" ? "/" : srcReal + "/") {
                return try fail(src, FileOpError(L("受け側のフォルダーは、送り側フォルダーのサブフォルダーです。", "The destination folder is a subfolder of the source folder.")))
            }
        }
        var dst = destination.appendingPathComponent(name)
        let parentA = Posix.statOf(src.deletingLastPathComponent().path), parentB = Posix.statOf(destination.path)
        if let a = parentA, let b = parentB, a.st_ino == b.st_ino, a.st_dev == b.st_dev {
            if kind == .move { outcome.results.append(src); return }
            dst = Naming.copyName(in: destination, name: name, isFolder: s.isDir && !Self.isPackage(src))
        }
        let before = Posix.lstatOf(dst.path) != nil
        var final = dst
        let ok = try transfer(src, &final, approvedMerge: false)
        guard Posix.lstatOf(final.path) != nil, ok || s.isDir else { return }
        if ok || !before { outcome.results.append(final) }
        let wasNew = !before || final.path != dst.path
        guard wasNew else { return }
        if kind == .copy { outcome.created.append(final) }
        else if ok { outcome.moved.append((src, final)) }
    }

    private func fail(_ url: URL, _ error: Error) throws {
        outcome.failures.append((url, error))
        if onError(url, error) == .cancel { throw Cancelled() }
    }

    /// 完全に処理できたら true。スキップ・失敗があれば false。
    private func transfer(_ src: URL, _ dst: inout URL, approvedMerge: Bool) throws -> Bool {
        while true {
            try check()
            update { $0.current = Naming.shownName(src.lastPathComponent) }
            let mark = progress
            do { return try attempt(src, &dst, approvedMerge: approvedMerge) }
            catch is Cancelled { throw Cancelled() }
            catch {
                update { $0.doneBytes = mark.doneBytes; $0.doneItems = mark.doneItems }
                switch onError(src, error) {
                case .retry: continue
                case .skip: outcome.failures.append((src, error)); return false
                case .cancel: outcome.failures.append((src, error)); throw Cancelled()
                }
            }
        }
    }

    private func attempt(_ src: URL, _ dst: inout URL, approvedMerge: Bool) throws -> Bool {
        guard let s = Posix.lstatOf(src.path) else { throw PosixError(ENOENT, src.path) }
        guard s.isDir || s.isRegular || s.isLink else { throw FileOpError(L("この種類の特殊ファイルはコピーできません。", "This type of special file cannot be copied.")) }

        if let d = Posix.lstatOf(dst.path) {
            if src.lastPathComponent == ".DS_Store" {
                if kind == .move { unlink(src.path) }
                return true
            }
            let srcFolder = s.isDir && !Self.isPackage(src), dstFolder = d.isDir && !Self.isPackage(dst)
            let merge = srcFolder && dstFolder
            if merge && approvedMerge { return try mergeFolder(src, dst) }
            let canReplace = merge || (!srcFolder && !dstFolder)
            var choice = merge ? folderChoice : fileChoice
            if choice == .replace && !canReplace { choice = nil }
            if choice == nil {
                let (c, all) = onConflict(Conflict(source: src, destination: dst, isFolderMerge: merge, canReplace: canReplace))
                choice = c
                if all { if merge { folderChoice = c } else { fileChoice = c } }
            }
            switch choice! {
            case .cancel: throw Cancelled()
            case .skip: return false
            case .keepBoth:
                dst = Naming.unique(in: dst.deletingLastPathComponent(), name: dst.lastPathComponent, isFolder: srcFolder)
            case .replace:
                guard canReplace else { return false }
                return merge ? try mergeFolder(src, dst) : try replace(src, dst)
            }
        }
        return try placeNew(src, dst)
    }

    // MARK: 実処理

    /// dst が存在しない前提で配置する。
    private func placeNew(_ src: URL, _ dst: URL) throws -> Bool {
        if kind == .move {
            do {
                try Posix.renameExclusive(src.path, dst.path)
                update { $0.doneItems += 1 }
                return true
            } catch let e as PosixError where e.code == EXDEV {}
        }
        let ok = try copyTree(src.path, dst.path)
        if ok && kind == .move { try FileManager.default.removeItem(at: src) }
        return ok
    }

    private func mergeFolder(_ src: URL, _ dst: URL) throws -> Bool {
        var all = true
        for n in try Posix.readdir(src.path) {
            var d = dst.appendingPathComponent(n)
            if try !transfer(src.appendingPathComponent(n), &d, approvedMerge: true) { all = false }
        }
        if kind == .move && all && rmdir(src.path) != 0 { throw PosixError(errno, src.path) }
        update { $0.doneItems += 1 }
        return all
    }

    private func replace(_ src: URL, _ dst: URL) throws -> Bool {
        let srcReal = Posix.realpathOf(src.deletingLastPathComponent().path) + "/" + src.lastPathComponent
        if srcReal.hasPrefix(Posix.realpathOf(dst.path) + "/") {
            throw FileOpError(L("置き換え先が送り側の項目を含んでいるため、置き換えできません。", "The item cannot be replaced because it contains the source item."))
        }
        let tmp = dst.deletingLastPathComponent().appendingPathComponent(".mx-\(UUID().uuidString)")
        if kind == .move {
            do {
                try Posix.renameExclusive(src.path, tmp.path)
                do { try Self.swapIn(tmp.path, dst.path) }
                catch { try? Posix.renameExclusive(tmp.path, src.path); throw error }
                update { $0.doneItems += 1 }
                return true
            } catch let e as PosixError where e.code == EXDEV {}
        }
        do {
            guard try copyTree(src.path, tmp.path) else {
                try? FileManager.default.removeItem(at: tmp)
                return false
            }
            try Self.swapIn(tmp.path, dst.path)
        } catch {
            try? FileManager.default.removeItem(at: tmp)
            throw error
        }
        if kind == .move { try FileManager.default.removeItem(at: src) }
        return true
    }

    /// 完成済みの tmp を dst の位置に入れ、古い dst を消す。
    private static func swapIn(_ tmp: String, _ dst: String) throws {
        guard let t = Posix.lstatOf(tmp), let d = Posix.lstatOf(dst) else { throw PosixError(ENOENT, dst) }
        if !t.isDir && !d.isDir {
            if Darwin.rename(tmp, dst) != 0 { throw PosixError(errno, dst) }
            return
        }
        let old = tmp + ".old"
        try Posix.renameExclusive(dst, old)
        do { try Posix.renameExclusive(tmp, dst) }
        catch { try? Posix.renameExclusive(old, dst); throw error }
        try? FileManager.default.removeItem(atPath: old)
    }

    private func copyTree(_ src: String, _ dst: String) throws -> Bool {
        try check()
        guard let s = Posix.lstatOf(src) else { throw PosixError(ENOENT, src) }
        guard s.isDir else {
            guard s.isRegular || s.isLink else { throw FileOpError(L("この種類の特殊ファイルはコピーできません。", "This type of special file cannot be copied.")) }
            try copyFile(src, dst, s)
            return true
        }
        let names = try Posix.readdir(src)
        if mkdir(dst, 0o700) != 0 { throw PosixError(errno, dst) }
        var all = true
        for n in names {
            var d = URL(fileURLWithPath: dst).appendingPathComponent(n)
            // 子のエラーは個別に再試行／スキップできるようにする
            if try !copyChild(URL(fileURLWithPath: src + "/" + n), &d) { all = false }
        }
        _ = copyfile(src, dst, nil, copyfile_flags_t(CF.acl | CF.stat | CF.xattr | CF.noFollowSrc))
        keepCreationDate(s, dst)
        update { $0.doneItems += 1 }
        return all
    }

    private func copyChild(_ src: URL, _ dst: inout URL) throws -> Bool {
        while true {
            let mark = progress
            update { $0.current = Naming.shownName(src.lastPathComponent) }
            do { return try copyTree(src.path, dst.path) }
            catch is Cancelled { throw Cancelled() }
            catch {
                update { $0.doneBytes = mark.doneBytes; $0.doneItems = mark.doneItems }
                switch onError(src, error) {
                case .retry: continue
                case .skip: outcome.failures.append((src, error)); return false
                case .cancel: outcome.failures.append((src, error)); throw Cancelled()
                }
            }
        }
    }

    private enum CF {
        static let acl: UInt32 = 1, stat: UInt32 = 2, xattr: UInt32 = 4, data: UInt32 = 8
        static let excl: UInt32 = 1 << 17, noFollowSrc: UInt32 = 1 << 18, clone: UInt32 = 1 << 24
    }

    private func copyFile(_ src: String, _ dst: String, _ s: stat) throws {
        let state = copyfile_state_alloc()
        defer { copyfile_state_free(state) }
        fileBase = progress.doneBytes
        let cb: copyfile_callback_t = { what, stage, st, _, _, ctx in
            let err = errno
            let me = Unmanaged<FileTransfer>.fromOpaque(ctx!).takeUnretainedValue()
            // ここで CONTINUE を返すと、容量不足などで同じ書き込みを無限に再試行してしまう
            if stage == COPYFILE_ERR { me.copyErrno = err; return COPYFILE_QUIT }
            if what == COPYFILE_COPY_DATA && stage == COPYFILE_PROGRESS {
                var n: off_t = 0
                copyfile_state_get(st, UInt32(COPYFILE_STATE_COPIED), &n)
                me.update { $0.doneBytes = me.fileBase + n }
            }
            return me.isCancelled ? COPYFILE_QUIT : COPYFILE_CONTINUE
        }
        copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CB), unsafeBitCast(cb, to: UnsafeRawPointer.self))
        copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CTX), Unmanaged.passUnretained(self).toOpaque())
        let flags = CF.acl | CF.stat | CF.xattr | CF.data | CF.excl | CF.noFollowSrc | CF.clone
        copyErrno = 0
        if copyfile(src, dst, state, copyfile_flags_t(flags)) != 0 {
            let e = copyErrno != 0 ? copyErrno : errno
            if e != EEXIST { unlink(dst) }  // 自分が作った書きかけだけを消す
            if isCancelled { throw Cancelled() }
            throw PosixError(e, src)
        }
        keepCreationDate(s, dst)
        update { $0.doneBytes = fileBase + (s.isRegular ? s.st_size : 0); $0.doneItems += 1 }
    }

    private func keepCreationDate(_ s: stat, _ dst: String) {
        guard let d = Posix.lstatOf(dst), !d.isLink, d.st_birthtimespec.tv_sec != s.st_birthtimespec.tv_sec else { return }
        let t = Double(s.st_birthtimespec.tv_sec) + Double(s.st_birthtimespec.tv_nsec) / 1e9
        try? FileManager.default.setAttributes([.creationDate: Date(timeIntervalSince1970: t)], ofItemAtPath: dst)
    }

    static func isPackage(_ url: URL) -> Bool {
        (try? URL(fileURLWithPath: url.path).resourceValues(forKeys: [.isPackageKey]))?.isPackage ?? false
    }
}
