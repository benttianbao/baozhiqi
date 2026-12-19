import SwiftUI
import WidgetKit

private struct Entry: TimelineEntry {
    let date: Date
    let data: StockSnapshot
    let available: Bool
    let overview: Bool
    var report: StockSummary { data.summary(at: date, overview: overview) }
    func url(_ index: Int, lot: Int = 0) -> URL {
        URL(string: "expiry-local://stock?space=\(data.space)&node=\(overview ? 0 : data.node)&filter=\(index)&lot=\(lot)")!
    }
}

private struct Provider: TimelineProvider {
    let overview: Bool
    func placeholder(in context: Context) -> Entry { Entry(date: Date(), data: .empty, available: false, overview: overview) }
    func load() -> Entry {
        if let url = StockSnapshot.file, let bytes = try? Data(contentsOf: url),
           let snapshot = try? JSONDecoder().decode(StockSnapshot.self, from: bytes) {
            return Entry(date: Date(), data: snapshot, available: true, overview: overview)
        }
        return Entry(date: Date(), data: .empty, available: false, overview: overview)
    }
    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) { completion(load()) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        let first = load()
        var items = [first]
        var next = first.report.next
        for _ in 0..<12 {
            let entry = Entry(date: next, data: first.data, available: first.available, overview: overview)
            items.append(entry)
            next = entry.report.next
        }
        completion(Timeline(entries: items, policy: .after(first.report.next)))
    }
}

private struct StockView: View {
    let entry: Entry
    let overview: Bool
    var data: StockSnapshot { entry.data }
    var body: some View {
        let report = entry.report
        let labels = [data.text("在用","在用","Active"),data.text("临期","臨期","Due soon"),
                      data.text("已过期","已過期","Expired"),data.text("已归档","已歸檔","Archived")]
        let dueToday = data.text("今天到期","今天到期","Due today")
        let colors: [Color] = [.primary,.orange,.red,.secondary]
        VStack(alignment: .leading, spacing: 6) {
            let title = overview ? data.text("库存概览","庫存概覽","Overview") : data.text("今日库存","今日庫存","Today")
            Text(!overview && data.valid && data.node > 0 ? title + " · " + data.scopeTitle : title)
                .font(.headline).foregroundColor(.green).lineLimit(1).truncationMode(.middle)
            if !entry.available {
                Text(data.text("请打开保质期管家","請開啟保質期管家","Open Shelf Life"))
            } else if !overview && !data.valid {
                Text(data.text("范围已失效，请在应用内重新选择","範圍已失效，請在應用內重新選擇","Choose another scope in the app"))
            } else if overview {
                ForEach(0..<4, id: \.self) { i in
                    Link(destination: entry.url(i)) {
                        HStack { Text(labels[i]); Spacer(); Text("\(report.counts[i])").bold() }
                            .foregroundColor(colors[i])
                    }
                }
            } else {
                Text("\(labels[1]) \(report.counts[1]) · \(labels[2]) \(report.counts[2]) · \(dueToday) \(report.today)").lineLimit(1)
                ForEach(report.first, id: \.id) { row in
                    Link(destination: entry.url(0, lot: row.id)) {
                        HStack {
                            Text(row.name).lineLimit(1)
                            Spacer()
                            Text(row.expiry.isEmpty ? "—" : row.expiry + " " + row.time).foregroundColor(.secondary)
                        }
                    }
                }
                if report.first.isEmpty { Text(data.text("暂无在用库存","暫無在用庫存","No active stock")) }
            }
        }.frame(maxWidth:.infinity,alignment:.leading).font(.caption).minimumScaleFactor(0.8)
         .privacySensitive().widgetURL(entry.available ? entry.url(0) : nil)
    }
}

private struct InventoryWidget: Widget {
    let overview: Bool
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: overview ? "StockOverview" : "StockToday", provider: Provider(overview: overview)) { entry in
            if #available(iOS 17.0, *) {
                StockView(entry: entry, overview: overview).containerBackground(for: .widget) { Color(uiColor: .systemBackground) }
            } else {
                StockView(entry: entry, overview: overview).padding()
            }
        }.configurationDisplayName(overview ? "库存概览" : "今日库存")
         .description(overview ? "点按状态进入库存清单" : "查看最近到期的批次")
         .supportedFamilies([.systemMedium])
    }
}

@main
struct ExpiryWidgets: WidgetBundle {
    var body: some Widget {
        InventoryWidget(overview: false)
        InventoryWidget(overview: true)
    }
}
