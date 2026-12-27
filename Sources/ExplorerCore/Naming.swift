import Foundation
import RenameCore

public enum Naming {
    public static func exists(_ url: URL) -> Bool { Posix.lstatOf(url.path) != nil }

    /// 「name.tar.gz」は (name, tar.gz)、ドットファイルは拡張子なしとして扱う。
    public static func split(_ name: String, isFolder: Bool = false) -> (stem: String, ext: String) {
        if isFolder { return (name, "") }
        let ns = name as NSString
        let ext = ns.pathExtension
        if ext.isEmpty || ns.deletingPathExtension.isEmpty { return (name, "") }
        let stem = ns.deletingPathExtension
        let inner = (stem as NSString).pathExtension.lowercased()
        if inner == "tar", !(stem as NSString).deletingPathExtension.isEmpty {
            return ((stem as NSString).deletingPathExtension, (stem as NSString).pathExtension + "." + ext)
        }
        return (stem, ext)
    }

    static func join(_ stem: String, _ ext: String) -> String { ext.isEmpty ? stem : stem + "." + ext }

    /// 「新しいフォルダー」「新しいフォルダー (2)」…
    public static func unique(in dir: URL, name: String, isFolder: Bool = false) -> URL {
        var url = dir.appendingPathComponent(name, isDirectory: isFolder)
        let (stem, ext) = split(name, isFolder: isFolder)
        var n = 2
        while exists(url) {
            url = dir.appendingPathComponent(join("\(stem) (\(n))", ext), isDirectory: isFolder)
            n += 1
        }
        return url
    }

    /// 同じフォルダーへの貼り付け: 「a - コピー.txt」「a - コピー (2).txt」…
    public static func copyName(in dir: URL, name: String, isFolder: Bool) -> URL {
        let (stem, ext) = split(name, isFolder: isFolder)
        return unique(in: dir, name: join(stem + L(" - コピー", " - Copy"), ext), isFolder: isFolder)
    }

    /// Finder と同じく、画面上の "/" はディスク上では ":" になる。
    public static func diskName(_ shown: String) -> String { shown.replacingOccurrences(of: "/", with: ":") }
    public static func shownName(_ disk: String) -> String { disk.replacingOccurrences(of: ":", with: "/") }

    public static func validate(_ shown: String) -> String? {
        if shown.trimmingCharacters(in: .whitespaces).isEmpty { return L("ファイル名を入力してください。", "Enter a file name.") }
        if shown == "." || shown == ".." { return L("この名前は使用できません。", "This name cannot be used.") }
        if shown.contains("\0") || shown.contains("\n") { return L("ファイル名に使用できない文字が含まれています。", "The file name contains characters that cannot be used.") }
        if shown.utf8.count > 255 && shown.utf16.count > 255 { return L("ファイル名が長すぎます。", "The file name is too long.") }
        return nil
    }
}

public enum Rename {
    /// 名前を変更する。既存項目は上書きしない。大文字小文字だけの変更も可。
    public static func perform(_ url: URL, toDiskName name: String) throws -> URL {
        let dst = url.deletingLastPathComponent().appendingPathComponent(name)
        if url.lastPathComponent == name { return url }
        if let a = Posix.lstatOf(url.path), let b = Posix.lstatOf(dst.path) {
            let onlyCaseOrForm = url.lastPathComponent.compare(name, options: [.caseInsensitive, .widthInsensitive]) == .orderedSame
            guard a.st_ino == b.st_ino, a.st_dev == b.st_dev, onlyCaseOrForm else { throw PosixError(EEXIST, dst.path) }
            if Darwin.rename(url.path, dst.path) != 0 { throw PosixError(errno, url.path) }
            return dst
        }
        try Posix.renameExclusive(url.path, dst.path)
        return dst
    }
}
