import Foundation
import CoreFoundation
import UIKit
import UniformTypeIdentifiers
import Flutter

enum LocalError: Error {
    case invalid, unavailable, tooLarge
}

final class LocalFiles: NSObject, UIDocumentPickerDelegate {
    private let fm = FileManager.default
    private let prefs = UserDefaults.standard
    private var operation: String?
    private var callback: FlutterResult?
    private var exportCopy: URL?
    var busy: Bool { callback != nil }
    var root: URL { fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Inventory") }
    var images: URL { root.appendingPathComponent("images") }
    var automatic: URL { fm.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Backups") }
    var scratch: URL { fm.temporaryDirectory.appendingPathComponent("StockExchange") }
    var csv: URL { scratch.appendingPathComponent("activities.csv") }
    var backup: URL { scratch.appendingPathComponent("inventory.bzq") }

    func prepare() throws {
        for var url in [root, images, scratch] {
            try fm.createDirectory(at: url, withIntermediateDirectories: true)
            if url == scratch { continue }
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try url.setResourceValues(values)
        }
    }

    // Documents 可由用户管理。备份目录故障不能阻塞启动、拍照和手动恢复。
    static func prepareBackup(at folder: URL) throws {
        var url = folder
        let fm = FileManager.default
        try fm.createDirectory(at: url, withIntermediateDirectories: true)
        let attrs = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard attrs.isDirectory == true, attrs.isSymbolicLink != true, fm.isWritableFile(atPath:url.path)
            else { throw LocalError.unavailable }
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
    }

    func cleanup() throws -> Int {
        guard !busy else { throw LocalError.unavailable }
        var count = 0
        for item in try fm.contentsOfDirectory(at: scratch, includingPropertiesForKeys: nil)
            where ["csv","bzq"].contains(item.pathExtension) {
            try fm.removeItem(at: item)
            count += 1
        }
        return count
    }

    func pick(_ action: String, name: String?, presenter: UIViewController, reply: @escaping FlutterResult) throws {
        guard !busy, presenter.presentedViewController == nil else { throw LocalError.unavailable }
        try prepare()
        let picker: UIDocumentPickerViewController
        if action.hasPrefix("read") {
            picker = UIDocumentPickerViewController(forOpeningContentTypes: [.data], asCopy: false)
            picker.allowsMultipleSelection = false
        } else {
            let isCSV = action == "writeCsv"
            let filename = isCSV ? (name ?? "inventory.csv") : "保质期-\(Int(Date().timeIntervalSince1970)).bzq"
            guard filename == (filename as NSString).lastPathComponent,
                  filename.lowercased().hasSuffix(isCSV ? ".csv" : ".bzq") else { throw LocalError.invalid }
            let original = isCSV ? csv : backup
            let target = scratch.appendingPathComponent(filename)
            if target != original {
                try fm.copyItem(at: original, to: target)
                exportCopy = target
            }
            picker = UIDocumentPickerViewController(forExporting: [target], asCopy: true)
        }
        if (try? Self.prepareBackup(at: automatic)) != nil { picker.directoryURL = automatic }
        picker.delegate = self
        picker.modalPresentationStyle = .fullScreen
        operation = action
        callback = reply
        presenter.present(picker, animated: true)
    }

    private func finish(_ value: Any?) {
        let reply = callback
        if let url = exportCopy { try? fm.removeItem(at: url) }
        exportCopy = nil
        callback = nil
        operation = nil
        reply?(value)
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { finish(nil) }

    static func decodeCSV(_ bytes: Data) throws -> String {
        guard bytes.count <= 16 * 1024 * 1024 else { throw LocalError.tooLarge }
        let gb = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
        guard let text = String(data: bytes, encoding: .utf8) ?? String(data: bytes, encoding: String.Encoding(rawValue: gb)),
              !text.contains("\0") else { throw LocalError.invalid }
        return text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first, let action = operation else { finish(nil); return }
        if action.hasPrefix("write") { finish(true); return }
        DispatchQueue.global(qos: .userInitiated).async {
            let granted = url.startAccessingSecurityScopedResource()
            defer { if granted { url.stopAccessingSecurityScopedResource() } }
            var coordinationError: NSError?
            var payload: Any?
            let coordinator = NSFileCoordinator()
            coordinator.coordinate(readingItemAt: url, options: [], error: &coordinationError) { local in
                do {
                    let attrs = try local.resourceValues(forKeys: [.isRegularFileKey,.isUbiquitousItemKey,.fileSizeKey])
                    guard attrs.isRegularFile == true, attrs.isUbiquitousItem != true else { throw LocalError.invalid }
                    if action == "readCsv" {
                        guard let size = attrs.fileSize, size <= 16 * 1024 * 1024 else { throw LocalError.tooLarge }
                        payload = try Self.decodeCSV(Data(contentsOf: local, options:.mappedIfSafe))
                    } else {
                        let destination = self.backup
                        if self.fm.fileExists(atPath: destination.path) { try self.fm.removeItem(at: destination) }
                        try self.fm.copyItem(at: local, to: destination)
                        payload = true
                    }
                } catch {
                    payload = FlutterError(code: "read", message: "文件为空或格式不对", details: nil)
                }
            }
            let result: Any = payload ?? FlutterError(code: "file", message: "读取失败", details: nil)
            DispatchQueue.main.async { self.finish(result) }
        }
    }

    func periodicStatus() -> [String:Any] {
        let days = prefs.integer(forKey: "backupDays")
        let valid = days == 0 || (try? Self.prepareBackup(at: automatic)) != nil
        return ["days": days, "last": prefs.double(forKey:"lastBackup") > 0 ? Int64(prefs.double(forKey:"lastBackup")) : 0,
                "folder":"保质期管家 / Backups", "valid":valid,
                "scheduled":days > 0, "error":prefs.string(forKey:"lastError") ?? "", "path": automatic.path]
    }

    func configure(_ days: Int) throws {
        guard [0,1,7].contains(days) else { throw LocalError.invalid }
        if days > 0 { try Self.prepareBackup(at: automatic) }
        else { prefs.removeObject(forKey:"lastBackup") }
        prefs.set(days, forKey:"backupDays")
        prefs.removeObject(forKey:"lastError")
    }

    func recordBackup(_ success: Bool) {
        guard prefs.integer(forKey:"backupDays") > 0 else { return }
        if success {
            prefs.set(Date().timeIntervalSince1970 * 1000, forKey:"lastBackup")
            prefs.removeObject(forKey:"lastError")
        } else { prefs.set("备份未完成", forKey:"lastError") }
    }
}
