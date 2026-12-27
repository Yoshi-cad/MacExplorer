import Foundation
import RenameCore

public struct PosixError: LocalizedError {
    public let code: Int32
    public let path: String
    public init(_ code: Int32, _ path: String) { self.code = code; self.path = path }
    public var errorDescription: String? {
        switch code {
        case EACCES, EPERM: return L("アクセスが拒否されました。この操作を行う権限がありません。", "Access denied. You do not have permission to do this.")
        case ENOSPC: return L("ディスクの空き領域が不足しています。", "There is not enough space on the disk.")
        case EROFS: return L("ディスクは書き込み禁止になっています。", "The disk is write-protected.")
        case ENOENT: return L("項目が見つかりません。移動または削除された可能性があります。", "The item was not found. It may have been moved or deleted.")
        case EEXIST: return L("同じ名前の項目が既に存在します。", "An item with the same name already exists.")
        case ENAMETOOLONG: return L("ファイル名が長すぎます。", "The file name is too long.")
        case EBUSY: return L("項目は使用中です。", "The item is in use.")
        default: return String(cString: strerror(code))
        }
    }
}

public struct FileOpError: LocalizedError {
    public let message: String
    public init(_ m: String) { message = m }
    public var errorDescription: String? { message }
}

enum Posix {
    static func lstatOf(_ path: String) -> stat? {
        var s = stat()
        return lstat(path, &s) == 0 ? s : nil
    }
    static func statOf(_ path: String) -> stat? {
        var s = stat()
        return stat(path, &s) == 0 ? s : nil
    }
    static func realpathOf(_ path: String) -> String {
        guard let p = Darwin.realpath(path, nil) else { return path }
        defer { free(p) }
        return String(cString: p)
    }
    /// 既存の項目を絶対に上書きしない rename。
    static func renameExclusive(_ a: String, _ b: String) throws {
        if renamex_np(a, b, UInt32(RENAME_EXCL)) == 0 { return }
        let e = errno
        guard e == ENOTSUP || e == EINVAL else { throw PosixError(e, a) }
        // RENAME_EXCL 非対応のファイルシステム(SMB, exFAT など)
        if lstatOf(b) != nil { throw PosixError(EEXIST, b) }
        if Darwin.rename(a, b) != 0 { throw PosixError(errno, a) }
    }
    static func readdir(_ path: String) throws -> [String] {
        guard let d = opendir(path) else { throw PosixError(errno, path) }
        defer { closedir(d) }
        var out: [String] = []
        while true {
            errno = 0
            guard let e = Darwin.readdir(d) else {
                if errno != 0 { throw PosixError(errno, path) }
                break
            }
            let name = withUnsafePointer(to: &e.pointee.d_name) {
                $0.withMemoryRebound(to: CChar.self, capacity: Int(e.pointee.d_namlen) + 1) { String(cString: $0) }
            }
            if name != "." && name != ".." { out.append(name) }
        }
        return out
    }
}

extension stat {
    var isDir: Bool { st_mode & S_IFMT == S_IFDIR }
    var isRegular: Bool { st_mode & S_IFMT == S_IFREG }
    var isLink: Bool { st_mode & S_IFMT == S_IFLNK }
}
