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

    func testCSVEncodingsAndLimits() throws {
        XCTAssertEqual(try LocalFiles.decodeCSV(Data("\u{feff}名称,数量".utf8)), "名称,数量")
        XCTAssertEqual(try LocalFiles.decodeCSV(Data([0xc3,0xfb,0xb3,0xc6])), "名称")
        XCTAssertThrowsError(try LocalFiles.decodeCSV(Data([0x41,0x00,0x42])))
        XCTAssertThrowsError(try LocalFiles.decodeCSV(Data(count: 16 * 1024 * 1024 + 1)))
    }

    func testCountsAtMinuteBoundary() throws {
        let today = "2026-12-19"
        func row(_ id: Int, _ batch: Int, _ time: String, archived: Bool = false) -> StockRow {
            StockRow(id: id, batch: batch, name: "样品", archived: archived,
                     expiry: time.isEmpty ? "" : today, time: time, critical: today)
        }
        let original = StockSnapshot(language: "English", space: 1, rows: [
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
