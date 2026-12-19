import XCTest
@testable import Runner

final class RunnerTests: XCTestCase {
    func testLunarMonth() throws {
        let february = try DeviceBridge.lunar(year: 2024, month: 2)
        XCTAssertEqual(february.count, 29)
        XCTAssertEqual(february[9], "正月")
        XCTAssertEqual(february[10], "初二")
        XCTAssertThrowsError(try DeviceBridge.lunar(year: 2024, month: 13))
    }

    func testBackupDirectoryConflictPreservesUserFile() throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: folder) }
        let original = Data("preserve".utf8)
        try original.write(to: folder)
        XCTAssertThrowsError(try LocalFiles.prepareBackup(at: folder))
        XCTAssertEqual(try Data(contentsOf: folder), original)
        try fm.removeItem(at: folder)
        try LocalFiles.prepareBackup(at: folder)
        try LocalFiles.prepareBackup(at: folder)
        XCTAssertTrue(fm.isWritableFile(atPath:folder.path))
    }

    func testCSVEncodingsAndLimits() throws {
        XCTAssertEqual(try LocalFiles.decodeCSV(Data("\u{feff}名称,数量".utf8)), "名称,数量")
        XCTAssertEqual(try LocalFiles.decodeCSV(Data([0xc3,0xfb,0xb3,0xc6])), "名称")
        XCTAssertThrowsError(try LocalFiles.decodeCSV(Data([0x41,0x00,0x42])))
        XCTAssertThrowsError(try LocalFiles.decodeCSV(Data(count: 16 * 1024 * 1024 + 1)))
    }

    func testCountsAtMinuteBoundary() throws {
        let today = "2026-12-19"
        func row(_ id: Int, _ batch: Int, _ time: String, archived: Bool = false) -> StockRow {
            StockRow(id: id, batch: batch, name: "样品", included: true, archived: archived,
                     expiry: time.isEmpty ? "" : today, time: time, critical: today)
        }
        let original = StockSnapshot(language: "English", space: 1, node: 0, scopeTitle: "", valid: true, rows: [
            row(1,1,"10:00"), row(2,1,"10:00"), row(3,3,"10:01"), row(4,4,""),
            row(5,5,"09:30",archived: true)
        ])
        let data = try JSONEncoder().encode(original)
        let snapshot = try JSONDecoder().decode(StockSnapshot.self, from: data)
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-19T10:00:00Z"))
        let zone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let summary = snapshot.summary(at: now, zone: zone)
        XCTAssertEqual(summary.first.map { $0.id }, [1,3,4])
        XCTAssertEqual(summary.counts, [3,1,1,1])
        XCTAssertEqual(summary.today, 2)
        XCTAssertEqual(summary.next, now.addingTimeInterval(60))
        XCTAssertEqual(snapshot.summary(at: summary.next, zone: zone).counts, [3,0,2,1])
        XCTAssertEqual(StockSnapshot.empty.summary(at: now, zone: zone).counts, [0,0,0,0])
    }

    func testWidgetScopeLeavesOverviewIntact() throws {
        let row = StockRow(id: 1, batch: 1, name: "", included: false, archived: false,
                           expiry: "", time: "", critical: "")
        let snapshot = StockSnapshot(language: "", space: 2, node: 3, scopeTitle: "冰箱", valid: true, rows: [row])
        XCTAssertEqual(snapshot.summary(at: Date()).counts[0], 0)
        XCTAssertEqual(snapshot.summary(at: Date(), overview: true).counts[0], 1)
        let url = try XCTUnwrap(URL(string:"expiry-local://stock?space=2&node=3&filter=0&lot=0"))
        XCTAssertEqual(StockSnapshot.destination(url)?["node"] as? Int, 3)
        for extra in ["&node=4", "&unexpected=3"] {
            let invalid = try XCTUnwrap(URL(string:url.absoluteString + extra))
            XCTAssertNil(StockSnapshot.destination(invalid))
        }
    }

    func testReadOnlyWidgetLinks() throws {
        let link = try XCTUnwrap(URL(string: "expiry-local://stock?space=1&filter=1&lot=42"))
        let target = try XCTUnwrap(StockSnapshot.destination(link))
        XCTAssertEqual(target["lot"] as? Int, 42)
        XCTAssertEqual(target["state"] as? String, "临期")
        for invalid in ["expiry-local://stock?filter=0", "expiry-local://stock?space=1&filter=4&lot=1",
                        "expiry-local://stock?space=1&filter=0&lot=-1", "https://stock?space=1&filter=0&lot=1"] {
            XCTAssertNil(StockSnapshot.destination(try XCTUnwrap(URL(string: invalid))))
        }
    }
}
