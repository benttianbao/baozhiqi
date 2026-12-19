import UIKit
import Flutter
import WidgetKit
import UserNotifications

final class DeviceBridge {
    private weak var presenter: FlutterViewController?
    private let files = LocalFiles()
    private let media = MediaInput()
    private let device: FlutterMethodChannel
    private let widgets: FlutterMethodChannel
    private let prefs = UserDefaults.standard
    private let center = UNUserNotificationCenter.current()
    private let dailyID = "expiry.daily"
    private var destination: [String:Any]?
    private let writer = DispatchQueue(label: "expiry.widget.writer")
    private var previous: Data?

    init(controller: FlutterViewController) {
        presenter = controller
        device = FlutterMethodChannel(name:"expiry/device",binaryMessenger:controller.binaryMessenger)
        widgets = FlutterMethodChannel(name:"expiry/widget",binaryMessenger:controller.binaryMessenger)
        device.setMethodCallHandler { [weak self] call, result in self?.call(call, reply:result) }
        widgets.setMethodCallHandler { [weak self] call, result in self?.widget(call, reply:result) }
    }

    func open(_ url: URL) -> Bool {
        guard let next = StockSnapshot.destination(url) else { return false }
        destination = next
        widgets.invokeMethod("openWidget",arguments:nil)
        return true
    }

    private func widget(_ call: FlutterMethodCall, reply: @escaping FlutterResult) {
        switch call.method {
        case "destination":
            let next = destination
            destination = nil
            reply(next)
        case "scope":
            guard let args = call.arguments as? [String:Any], let space = args["space"] as? Int, space > 0 else {
                reply(FlutterError(code:"scope",message:"组件范围已失效",details:nil)); return
            }
            reply(prefs.integer(forKey:"widget.node.\(space)"))
        case "refresh", "setScope":
            let saveScope = call.method == "setScope"
            guard let raw = call.arguments as? [String:Any], JSONSerialization.isValidJSONObject(raw) else {
                reply(FlutterError(code:"snapshot",message:"组件数据无效",details:nil)); return
            }
            writer.async {
                do {
                    guard let file = StockSnapshot.file else { throw LocalError.unavailable }
                    let bytes = try JSONSerialization.data(withJSONObject: raw, options: [.sortedKeys])
                    let data = try JSONDecoder().decode(StockSnapshot.self, from: bytes)
                    guard data.space > 0, data.node >= 0, !saveScope || data.valid else { throw LocalError.invalid }
                    if bytes != self.previous || !FileManager.default.fileExists(atPath:file.path) {
                        try bytes.write(to:file,options:[.atomic,.completeFileProtectionUntilFirstUserAuthentication])
                        var url = file
                        var values = URLResourceValues()
                        values.isExcludedFromBackup = true
                        try url.setResourceValues(values)
                        self.previous = bytes
                        WidgetCenter.shared.reloadAllTimelines()
                    }
                    if saveScope { self.prefs.set(data.node, forKey:"widget.node.\(data.space)") }
                    DispatchQueue.main.async { reply(nil) }
                } catch {
                    DispatchQueue.main.async { reply(FlutterError(code:"widgets",message:"组件共享目录不可用",details:nil)) }
                }
            }
        default: reply(FlutterMethodNotImplemented)
        }
    }

    private func call(_ call: FlutterMethodCall, reply: @escaping FlutterResult) {
        guard let vc = presenter else { reply(FlutterError(code:"inactive",message:"设备操作失败",details:nil)); return }
        let args = call.arguments as? [String:Any] ?? [:]
        let method = call.method
        do {
            switch method {
            case "settings":
                try files.prepare()
                let count = try FileManager.default.contentsOfDirectory(atPath:files.images.path)
                    .filter { $0.hasPrefix("product-") && $0.hasSuffix(".jpg") }.count
                center.getNotificationSettings { status in
                    DispatchQueue.main.async {
                        reply(["allowed":status.authorizationStatus == .authorized,
                               "enabled":self.prefs.bool(forKey:"reminder"),
                               "version":Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "",
                               "hour":self.prefs.object(forKey:"hour") as? Int ?? 9,
                               "minute":self.prefs.integer(forKey:"minute"),"lead":7,
                               "imageCount":count,"store":self.files.root.path,"images":self.files.images.path])
                    }
                }
            case "camera","pick","readCode","scan":
                guard !files.busy else { throw LocalError.unavailable }
                try files.prepare()
                media.open(method,beep:args["beep"] as? Bool == true,images:files.images,from:vc,reply:reply)
            case "backupPaths": try files.prepare(); reply([files.images.path,files.backup.path])
            case "csvPath": try files.prepare(); reply(files.csv.path)
            case "readCsv","writeCsv","readBackup","writeBackup":
                guard !media.busy else { throw LocalError.unavailable }
                try files.pick(method,name:args["name"] as? String,presenter:vc,reply:reply)
            case "clearCache": reply(try files.cleanup())
            case "periodicStatus": reply(files.periodicStatus())
            case "periodicConfigure":
                try files.configure(args["days"] as? Int ?? -1); reply(true)
            case "periodicResult": files.recordBackup(args["ok"] as? Bool == true); reply(nil)
            case "launcherIcon": reply(UIApplication.shared.alternateIconName == "Ocean" ? "海蓝日历" : "经典时钟")
            case "changeIcon":
                guard UIApplication.shared.supportsAlternateIcons, let name = args["name"] as? String,
                      ["海蓝日历","经典时钟"].contains(name) else { throw LocalError.invalid }
                UIApplication.shared.setAlternateIconName(name == "海蓝日历" ? "Ocean" : nil) { error in
                    DispatchQueue.main.async {
                        if error != nil { reply(FlutterError(code:"icon",message:"无法切换图标",details:nil)) }
                        else { reply(name) }
                    }
                }
            case "lunarMonth":
                reply(try Self.lunar(year: args["year"] as? Int ?? 0, month: args["month"] as? Int ?? 0))
            case "system":
                UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!)
                reply(nil)
            case "permission":
                center.requestAuthorization(options: [.alert,.sound]) { ok,_ in DispatchQueue.main.async { reply(ok) } }
            case "schedule","test": try schedule(args, test:method == "test",reply:reply)
            default: reply(FlutterMethodNotImplemented)
            }
        } catch { reply(FlutterError(code:method,message:"设备操作失败",details:nil)) }
    }

    // 仅在用户开启后申请本机排程。取消只移除本应用的每日请求。
    private func schedule(_ args: [String:Any], test: Bool, reply: @escaping FlutterResult) throws {
        let hour = args["hour"] as? Int ?? 9
        let minute = args["minute"] as? Int ?? 0
        guard (0..<24).contains(hour), (0..<60).contains(minute) else { throw LocalError.invalid }
        let enabled = args["enabled"] as? Bool == true
        func save(_ active: Bool) {
            self.prefs.set(active,forKey:"reminder")
            self.prefs.set(hour,forKey:"hour")
            self.prefs.set(minute,forKey:"minute")
        }
        if !test && !enabled {
            center.removePendingNotificationRequests(withIdentifiers:[dailyID])
            save(false); reply(nil); return
        }
        center.getNotificationSettings { status in
            DispatchQueue.main.async {
                guard status.authorizationStatus == .authorized else {
                    if !test { save(false); self.center.removePendingNotificationRequests(withIdentifiers:[self.dailyID]) }
                    reply(FlutterError(code:"permission",message:"未获通知权限",details:nil)); return
                }
                let content = UNMutableNotificationContent()
                content.title = "保质期管家"
                content.body = test ? "本机测试提醒" : "请查看今天临期和已过期的库存。"
                content.sound = .default
                let trigger: UNNotificationTrigger
                if test { trigger = UNTimeIntervalNotificationTrigger(timeInterval:1,repeats:false) }
                else { trigger = UNCalendarNotificationTrigger(dateMatching:DateComponents(hour:hour,minute:minute),repeats:true) }
                let request = UNNotificationRequest(identifier:test ? "expiry.test" : self.dailyID,content:content,trigger:trigger)
                self.center.add(request) { error in
                    DispatchQueue.main.async {
                        if error != nil { reply(FlutterError(code:"schedule",message:"设备操作失败",details:nil)); return }
                        if !test { save(true) }
                        reply(nil)
                    }
                }
            }
        }
    }

    static func lunar(year:Int, month:Int) throws -> [String] {
        guard (1...9999).contains(year), (1...12).contains(month) else { throw LocalError.invalid }
        var solar = Calendar(identifier:.gregorian)
        var lunar = Calendar(identifier:.chinese)
        solar.timeZone = TimeZone(identifier:"Asia/Shanghai")!
        lunar.timeZone = solar.timeZone
        guard let first = solar.date(from:DateComponents(year:year,month:month,day:1,hour:12)),
              let range = solar.range(of:.day,in:.month,for:first) else { throw LocalError.invalid }
        let months = Array("正二三四五六七八九十冬腊")
        let digits = Array("一二三四五六七八九十")
        return try range.map { index in
            guard let date = solar.date(byAdding:.day,value:index-1,to:first) else { throw LocalError.invalid }
            let fields = lunar.dateComponents([.month,.day],from:date)
            guard let m = fields.month, let d = fields.day, (1...12).contains(m), (1...30).contains(d) else { throw LocalError.invalid }
            if d == 1 { return (fields.isLeapMonth == true ? "闰" : "") + String(months[m-1]) + "月" }
            if d == 20 || d == 30 { return d == 20 ? "二十" : "三十" }
            return (d <= 10 ? "初" : (d < 20 ? "十" : "廿")) + String(digits[(d-1)%10])
        }
    }
}
