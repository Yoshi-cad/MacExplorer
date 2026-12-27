import XCTest
import RenameCore
@testable import ExplorerCore

final class CoreTests: XCTestCase {
    private let copy = L("コピー", "Copy")
    var root: URL!
    let fm = FileManager.default
    override func setUpWithError() throws {
        root = fm.temporaryDirectory.appendingPathComponent("mx-\(UUID().uuidString)")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDown() { try? fm.removeItem(at: root) }

    @discardableResult func put(_ p: String, _ s: String = "x") throws -> URL {
        let u = root.appendingPathComponent(p)
        try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try s.write(to: u, atomically: false, encoding: .utf8)
        return u
    }
    func dir(_ p: String) throws -> URL {
        let u = root.appendingPathComponent(p)
        try fm.createDirectory(at: u, withIntermediateDirectories: true); return u
    }
    func read(_ p: String) -> String? { try? String(contentsOf: root.appendingPathComponent(p), encoding: .utf8) }
    func names(_ p: String) -> [String] { ((try? fm.contentsOfDirectory(atPath: root.appendingPathComponent(p).path)) ?? []).sorted() }
    func op(_ k: FileTransfer.Kind, _ s: [URL], _ d: URL, _ c: FileTransfer.ConflictChoice = .skip) -> FileTransfer.Outcome {
        let t = FileTransfer(k, sources: s, to: d); t.onConflict = { _ in (c, false) }; return t.run()
    }

    func testCopyTreePreservesContentAndDates() throws {
        let f = try put("a/sub/日本語.txt", "hello"); let d = try dir("d")
        let old = Date(timeIntervalSince1970: 1_000_000_000)
        try fm.setAttributes([.modificationDate: old], ofItemAtPath: f.path)
        try fm.createSymbolicLink(atPath: root.path + "/a/link", withDestinationPath: "sub/日本語.txt")
        let r = op(.copy, [root.appendingPathComponent("a")], d)
        XCTAssertEqual(r.created.count, 1); XCTAssertTrue(r.failures.isEmpty)
        XCTAssertEqual(read("d/a/sub/日本語.txt"), "hello"); XCTAssertEqual(read("a/sub/日本語.txt"), "hello")
        XCTAssertEqual(try fm.destinationOfSymbolicLink(atPath: root.path + "/d/a/link"), "sub/日本語.txt")
        XCTAssertEqual(try fm.attributesOfItem(atPath: root.path + "/d/a/sub/日本語.txt")[.modificationDate] as? Date, old)
    }
    func testSameFolderCopyNames() throws {
        let f = try put("a.txt")
        _ = op(.copy, [f], root); _ = op(.copy, [f], root)
        XCTAssertEqual(names(""), ["a - \(copy) (2).txt", "a - \(copy).txt", "a.txt"])
    }
    func testMoveToSameFolderIsNoop() throws {
        let f = try put("a.txt"); XCTAssertTrue(op(.move, [f], root, .replace).moved.isEmpty); XCTAssertEqual(names(""), ["a.txt"])
    }
    func testSameFolderViaSymlinkNeverDestroys() throws {
        let f = try put("r/a.txt", "keep"); let l = root.appendingPathComponent("l")
        try fm.createSymbolicLink(at: l, withDestinationURL: root.appendingPathComponent("r"))
        _ = op(.move, [f], l, .replace); XCTAssertEqual(read("r/a.txt"), "keep")
        _ = op(.copy, [f], l, .replace); XCTAssertEqual(read("r/a - \(copy).txt"), "keep")
    }
    func testConflictChoices() throws {
        let f = try put("s/a.txt", "new"); try put("d/a.txt", "old"); let d = try dir("d")
        _ = op(.copy, [f], d, .skip); XCTAssertEqual(read("d/a.txt"), "old")
        _ = op(.copy, [f], d, .keepBoth); XCTAssertEqual(read("d/a (2).txt"), "new"); XCTAssertEqual(read("d/a.txt"), "old")
        let r = op(.move, [f], d, .replace); XCTAssertEqual(read("d/a.txt"), "new"); XCTAssertNil(read("s/a.txt"))
        XCTAssertTrue(r.moved.isEmpty, "置き換えは取り消し対象にしない")
        XCTAssertEqual(names("d"), ["a (2).txt", "a.txt"])
    }
    func testMoveSkipKeepsSource() throws {
        let f = try put("s/a.txt", "new"); try put("d/a.txt", "old")
        _ = op(.move, [f], try dir("d"), .skip)
        XCTAssertEqual(read("s/a.txt"), "new"); XCTAssertEqual(read("d/a.txt"), "old")
    }
    func testFolderMerge() throws {
        try put("s/f/a", "1"); try put("s/f/g/b", "2"); try put("d/f/c", "3"); try put("d/f/g/e", "4"); let d = try dir("d")
        _ = op(.move, [root.appendingPathComponent("s/f")], d, .replace)
        XCTAssertEqual(names("d/f"), ["a", "c", "g"]); XCTAssertEqual(names("d/f/g"), ["b", "e"]); XCTAssertEqual(names("s"), [])
    }
    func testFolderMergePartialSkipKeepsSkippedSource() throws {
        try put("s/f/a", "new"); try put("s/f/b", "2"); try put("d/f/a", "old")
        let t = FileTransfer(.move, sources: [root.appendingPathComponent("s/f")], to: try dir("d"))
        t.onConflict = { $0.isFolderMerge ? (.replace, false) : (.skip, false) }
        _ = t.run()
        XCTAssertEqual(read("s/f/a"), "new"); XCTAssertEqual(read("d/f/a"), "old"); XCTAssertEqual(read("d/f/b"), "2")
    }
    func testFileVersusFolderCannotReplace() throws {
        let f = try put("s/a", "file"); try put("d/a/x", "inside")
        let r = op(.copy, [f], try dir("d"), .replace)
        XCTAssertEqual(read("d/a/x"), "inside"); XCTAssertTrue(r.created.isEmpty)
    }
    func testIntoItselfRejected() throws {
        try put("a/b/c"); let r = op(.move, [root.appendingPathComponent("a")], root.appendingPathComponent("a/b"))
        XCTAssertEqual(r.failures.count, 1); XCTAssertEqual(read("a/b/c"), "x")
        XCTAssertEqual(op(.copy, [root.appendingPathComponent("a")], root.appendingPathComponent("a")).failures.count, 1)
    }
    func testPackageReplacedAsUnit() throws {
        try put("s/T.app/Contents/new", "n"); try put("d/T.app/Contents/old", "o")
        _ = op(.copy, [root.appendingPathComponent("s/T.app")], try dir("d"), .replace)
        XCTAssertEqual(names("d/T.app/Contents"), ["new"]); XCTAssertEqual(names("d"), ["T.app"])
    }
    func testUnreadableChildReportedAndMoveSourceKept() throws {
        let f = try put("s/f/a"); try put("s/f/b"); chmod(f.path, 0)
        let r = op(.copy, [root.appendingPathComponent("s/f")], try dir("d"))
        XCTAssertEqual(r.failures.count, 1); XCTAssertEqual(names("d/f"), ["b"]); XCTAssertEqual(names("s/f"), ["a", "b"])
    }
    func testRenameSafety() throws {
        let a = try put("a.txt", "A"); try put("b.txt", "B")
        XCTAssertThrowsError(try Rename.perform(a, toDiskName: "b.txt")); XCTAssertEqual(read("b.txt"), "B")
        _ = try Rename.perform(a, toDiskName: "A.TXT"); XCTAssertEqual(names(""), ["A.TXT", "b.txt"])
    }
    func testUndoMoveAndRedo() throws {
        let f = try put("s/a", "1"); let r = op(.move, [f], try dir("d"))
        let u = UndoEntry("移動", [.moveBack(r.moved.map { ($0.to, $0.from) })]).perform()
        XCTAssertEqual(read("s/a"), "1"); XCTAssertEqual(names("d"), [])
        _ = u.inverse!.perform(); XCTAssertEqual(read("d/a"), "1")
    }
    func testUndoNeverOverwrites() throws {
        let f = try put("s/a", "1"); let r = op(.move, [f], try dir("d")); try put("s/a", "other")
        let u = UndoEntry("移動", [.moveBack(r.moved.map { ($0.to, $0.from) })]).perform()
        XCTAssertEqual(u.errors.count, 1); XCTAssertEqual(read("s/a"), "other"); XCTAssertEqual(read("d/a"), "1")
    }
    func testTrashUndo() throws {
        let f = try put("ごみ-\(UUID().uuidString).txt", "T")
        let u = UndoEntry("削除", [.trash([f])]).perform()
        XCTAssertNil(try? String(contentsOf: f, encoding: .utf8)); XCTAssertTrue(u.errors.isEmpty)
        let back = u.inverse!.perform()
        XCTAssertTrue(back.errors.isEmpty, "\(back.errors)"); XCTAssertEqual(try String(contentsOf: f, encoding: .utf8), "T")
    }
    func testCrossVolumeMoveAndCancel() throws {
        let img = root.appendingPathComponent("v.dmg"), mnt = try dir("mnt")
        func sh(_ a: [String]) throws -> Int32 {
            let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil"); p.arguments = a
            p.standardOutput = FileHandle.nullDevice; try p.run(); p.waitUntilExit(); return p.terminationStatus
        }
        XCTAssertEqual(try sh(["create", "-size", "150m", "-fs", "APFS", "-volname", "mxtest", "-quiet", img.path]), 0)
        XCTAssertEqual(try sh(["attach", "-nobrowse", "-quiet", "-mountpoint", mnt.path, img.path]), 0)
        defer { _ = try? sh(["detach", "-force", "-quiet", mnt.path]) }
        try put("s/f/a", "1"); try put("s/f/g/b", "22")
        let r = op(.move, [root.appendingPathComponent("s/f")], mnt)
        XCTAssertEqual(r.moved.count, 1); XCTAssertEqual(read("mnt/f/g/b"), "22"); XCTAssertEqual(names("s"), [])
        // 置き換え中に中止しても既存ファイルと元ファイルが残る
        let big = root.appendingPathComponent("big.bin")
        try Data(count: 90_000_000).write(to: big); try put("mnt/big.bin", "original")
        let t = FileTransfer(.move, sources: [big], to: mnt)
        t.onConflict = { [unowned t] _ in t.cancel(); return (.replace, false) }
        XCTAssertTrue(t.run().cancelled)
        XCTAssertEqual(read("mnt/big.bin"), "original"); XCTAssertTrue(fm.fileExists(atPath: big.path))
        XCTAssertFalse(names("mnt").contains { $0.hasPrefix(".mx-") })
        // 容量不足: 既存・元ともに残る
        let huge = root.appendingPathComponent("huge.bin")
        try Data(count: 200_000_000).write(to: huge); try put("mnt/huge.bin", "original")
        let h = op(.move, [huge], mnt, .replace)
        XCTAssertEqual(h.failures.count, 1); XCTAssertEqual((h.failures.first?.1 as? PosixError)?.code, ENOSPC); XCTAssertEqual(read("mnt/huge.bin"), "original"); XCTAssertTrue(fm.fileExists(atPath: huge.path))
    }
    func testArchiveRoundTripAndShiftJIS() throws {
        let a = try put("s/あ.txt", "1"), b = try put("s/f/b", "2")
        let z = try Archive.compress([a, b.deletingLastPathComponent()], in: root)
        let out = try Archive.extract(z, in: root)
        XCTAssertEqual(try String(contentsOf: out.appendingPathComponent("あ.txt"), encoding: .utf8), "1")
        XCTAssertEqual(try String(contentsOf: out.appendingPathComponent("f/b"), encoding: .utf8), "2")
        // Windows 形式(CP932 名, 無圧縮)
        let n = Array("表示.txt".data(using: .shiftJIS)!)
        func le(_ v: Int, _ c: Int) -> [UInt8] { (0..<c).map { UInt8(v >> (8 * $0) & 255) } }
        let crc = 0x8CDC1683  // "x"
        let mid = le(0, 2) + le(0, 2) + le(0, 2) + le(0x5821, 2) + le(crc, 4) + le(1, 4) + le(1, 4) + le(n.count, 2) + le(0, 2)
        let local = le(0x04034b50, 4) + le(20, 2) + mid + n + Array("x".utf8)
        let cen = le(0x02014b50, 4) + le(20, 2) + le(20, 2) + mid + le(0, 2) + le(0, 2) + le(0, 2) + le(0, 4) + le(0, 4) + n
        let end = le(0x06054b50, 4) + le(0, 4) + le(1, 2) + le(1, 2) + le(cen.count, 4) + le(local.count, 4) + le(0, 2)
        let w = root.appendingPathComponent("win.zip"); try Data(local + cen + end).write(to: w)
        XCTAssertTrue(Archive.zipUsesLegacyNames(w))
        let wo = try Archive.extract(w, in: root)
        XCTAssertEqual(try String(contentsOf: wo.appendingPathComponent("表示.txt"), encoding: .utf8), "x")
    }
    func testCloudDriveNames() throws {
        for n in ["GoogleDrive-a@example.com", "OneDrive-Personal", "OneDrive-共有ライブラリ-会社", "Dropbox"] { _ = try dir("c/\(n)") }
        try put("c/.DS_Store"); try put("c/file")
        let c = root.appendingPathComponent("c")
        XCTAssertEqual(Set(CloudDrives.list(in: c).map(\.name)), ["Google Drive", "OneDrive", "OneDrive - 共有ライブラリ-会社", "Dropbox"])
        _ = try dir("c/GoogleDrive-b@example.com")
        XCTAssertEqual(CloudDrives.list(in: c).filter { $0.name.hasPrefix("Google Drive - ") }.count, 2)
    }
    func testNaming() {
        XCTAssertEqual(Naming.split("a.tar.gz").stem, "a"); XCTAssertEqual(Naming.split(".bashrc").ext, "")
        XCTAssertEqual(Naming.split("v1.2", isFolder: true).stem, "v1.2")
    }
}
