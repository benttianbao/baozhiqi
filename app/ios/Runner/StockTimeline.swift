import Foundation

// 主程序只向扩展交付当前空间渲染所需字段，不共享 SQLite、图片或备注。
struct StockRow: Codable {
    let id: Int
    let batch: Int
    let name: String
    let archived: Bool
    let expiry: String
    let time: String
    let critical: String
}

struct StockSnapshot: Codable {
    static let group = "group.com.local.expiry"
    static let empty = StockSnapshot(language: "", space: 0, rows: [])
    let language: String
    let space: Int
    let rows: [StockRow]

    static var file: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?
            .appendingPathComponent("inventory-widget.json")
    }

    func text(_ cn: String, _ tw: String, _ en: String) -> String {
        language == "English" ? en : (language == "繁體中文" ? tw : cn)
    }

    func summary(at now: Date, zone: TimeZone = .current) -> StockSummary {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = zone
        let c = cal.dateComponents([.year,.month,.day,.hour,.minute], from: now)
        let day = String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
        let minute = String(format: "%02d:%02d", c.hour!, c.minute!)
        var next = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now))!
        var groups = Array(repeating: Set<Int>(), count: 4)
        var names = [StockRow]()
        var today = Set<Int>()
        for row in rows {
            if row.archived {
                groups[3].insert(row.batch)
                continue
            }
            if groups[0].insert(row.batch).inserted && names.count < 3 { names.append(row) }
            if row.expiry.isEmpty { continue }
            if row.expiry == day { today.insert(row.batch) }
            if row.expiry < day || (row.expiry == day && !row.time.isEmpty && row.time <= minute) {
                groups[2].insert(row.batch)
            } else {
                if !row.critical.isEmpty && row.critical <= day { groups[1].insert(row.batch) }
                if row.expiry == day && row.time.count == 5,
                   let h = Int(row.time.prefix(2)), let m = Int(row.time.suffix(2)),
                   let at = cal.date(bySettingHour: h, minute: m, second: 0, of: now), at > now {
                    next = min(next, at)
                }
            }
        }
        return StockSummary(counts: groups.map { $0.count }, first: names, today: today.count, next: next)
    }

    static let states = ["在用","临期","已过期","已归档"]
    static func destination(_ url: URL) -> [String:Any]? {
        guard url.scheme == "expiry-local", url.host == "stock",
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        let values = components.queryItems ?? []
        func number(_ key: String) -> Int? {
            guard let raw = values.first(where: { $0.name == key })?.value else { return nil }
            return Int(raw)
        }
        guard let index = number("filter"), states.indices.contains(index),
              let lot = number("lot"), lot >= 0, let space = number("space"), space > 0 else { return nil }
        return ["state": states[index], "lot":lot, "node":0, "space":space]
    }
}

struct StockSummary {
    let counts: [Int]
    let first: [StockRow]
    let today: Int
    let next: Date
}
