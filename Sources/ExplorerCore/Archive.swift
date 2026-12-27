import Foundation
import RenameCore

public enum Archive {
    public static let extensions: Set<String> = ["zip", "tar", "gz", "tgz", "bz2", "tbz", "xz", "txz", "7z", "rar", "lzh", "cab", "iso"]
    public static func canExtract(_ url: URL) -> Bool {
        let e = url.pathExtension.lowercased()
        // 単体の .gz 等は tar で展開できないため tar 形式のみ対象
        if ["gz", "bz2", "xz"].contains(e) { return url.deletingPathExtension().pathExtension.lowercased() == "tar" }
        return extensions.contains(e)
    }

    private static func run(_ tool: String, _ args: [String]) throws {
        let p = Process(), err = Pipe()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        var env = ProcessInfo.processInfo.environment
        env["LC_ALL"] = "en_US.UTF-8"
        p.environment = env
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        p.standardError = err
        try p.run()
        let msg = err.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        if p.terminationStatus != 0 {
            let text = String(decoding: msg.prefix(600), as: UTF8.self)
            throw FileOpError(text.isEmpty ? L("圧縮ファイルの処理に失敗しました。", "The archive could not be processed.") : text)
        }
    }

    public static func compress(_ urls: [URL], in dir: URL) throws -> URL {
        let first = urls[0]
        var isDir: ObjCBool = false
        FileManager.default.fileExists(atPath: first.path, isDirectory: &isDir)
        let stem = Naming.split(first.lastPathComponent, isFolder: isDir.boolValue).stem
        let out = Naming.unique(in: dir, name: stem + ".zip")
        do {
            if urls.count == 1 {
                try run("/usr/bin/ditto", ["-c", "-k", "--sequesterRsrc", "--keepParent", first.path, out.path])
            } else {
                let stage = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: dir, create: true)
                defer { try? FileManager.default.removeItem(at: stage) }
                let r = FileTransfer(.copy, sources: urls, to: stage).run()
                if let f = r.failures.first { throw f.1 }
                try run("/usr/bin/ditto", ["-c", "-k", "--sequesterRsrc", stage.path, out.path])
            }
        } catch { try? FileManager.default.removeItem(at: out); throw error }
        return out
    }

    /// 同名の新しいフォルダーに展開する。Windows 製 ZIP の Shift_JIS 名にも対応。
    public static func extract(_ url: URL, in dir: URL) throws -> URL {
        let out = Naming.unique(in: dir, name: Naming.split(url.lastPathComponent).stem, isFolder: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: false)
        do {
            if url.pathExtension.lowercased() == "zip" {
                if zipUsesLegacyNames(url) {
                    try run("/usr/bin/tar", ["-x", "-f", url.path, "-C", out.path, "--options", "zip:hdrcharset=CP932"])
                } else {
                    try run("/usr/bin/ditto", ["-x", "-k", url.path, out.path])
                }
            } else {
                try run("/usr/bin/tar", ["-x", "-f", url.path, "-C", out.path])
            }
        } catch { try? FileManager.default.removeItem(at: out); throw error }
        return out
    }

    /// 中央ディレクトリに、UTF-8 として読めないファイル名があるか。
    static func zipUsesLegacyNames(_ url: URL) -> Bool {
        guard let d = try? Data(contentsOf: url, options: .alwaysMapped), d.count > 22 else { return false }
        func u16(_ i: Int) -> Int { Int(d[i]) | Int(d[i + 1]) << 8 }
        func u32(_ i: Int) -> Int { u16(i) | u16(i + 2) << 16 }
        var e = d.count - 22
        let low = max(0, d.count - 65_557)
        while e >= low, u32(e) != 0x0605_4b50 { e -= 1 }
        guard e >= low else { return false }
        var p = u32(e + 16)
        for _ in 0..<u16(e + 10) {
            guard p + 46 <= d.count, u32(p) == 0x0201_4b50 else { return false }
            let n = u16(p + 28)
            guard p + 46 + n <= d.count else { return false }
            if u16(p + 8) & 0x800 == 0, String(data: d.subdata(in: p + 46..<p + 46 + n), encoding: .utf8) == nil { return true }
            p += 46 + n + u16(p + 30) + u16(p + 32)
        }
        return false
    }
}
