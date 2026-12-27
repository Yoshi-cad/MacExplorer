import XCTest
import RenameCore
@testable import ExplorerCore

final class BatchUndoTests: XCTestCase {
    func testUndoRedoSwapAndRollback() throws {
        let dir = FileManager.default.temporaryDirectory.standardizedFileURL.appendingPathComponent("mx-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        for n in ["p_001.txt", "p_002.txt", "p_003.txt"] { try n.write(to: dir.appendingPathComponent(n), atomically: false, encoding: .utf8) }
        func read() -> [String] { ["p_001.txt", "p_002.txt", "p_003.txt"].map { (try? String(contentsOf: dir.appendingPathComponent($0), encoding: .utf8)) ?? "-" } }
        let items = sortItems(Scanner.expand([dir], mode: .files), by: .name, ascending: false)
        var r = RenameRule(); r.base = .replace; r.newBase = "p"; r.numbering = true
        let b = try Renamer.execute(makePlan(items, rule: r, listing: Scanner.listing(for: items)))
        XCTAssertEqual(read(), ["p_003.txt", "p_002.txt", "p_001.txt"])
        let undo = UndoEntry("名前の一括変更", [.rename(b)]).perform()
        XCTAssertEqual(read(), ["p_001.txt", "p_002.txt", "p_003.txt"])
        XCTAssertTrue(undo.errors.isEmpty); XCTAssertEqual(undo.touched.count, 3)
        XCTAssertFalse(undo.touched.contains { $0.lastPathComponent.hasPrefix(".") })
        let redo = try XCTUnwrap(undo.inverse).perform()
        XCTAssertEqual(read(), ["p_003.txt", "p_002.txt", "p_001.txt"])
        // 1 個でも戻せないときは、全部そのままにする
        try FileManager.default.removeItem(at: dir.appendingPathComponent("p_001.txt"))
        let bad = try XCTUnwrap(redo.inverse).perform()
        XCTAssertNil(bad.inverse); XCTAssertEqual(bad.errors.count, 1)
        XCTAssertEqual(read(), ["-", "p_002.txt", "p_001.txt"])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path).count, 2)
    }
}
