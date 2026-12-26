import AppIntents
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

struct CaptureReading: Decodable {
    let id: String
    let battery_pct: Double
    let range_km: Double?
    let odometer_km: Double?
    let at: String

    var fields: [String: Any] {
        ["id": id, "battery_pct": battery_pct, "range_km": range_km as Any? ?? NSNull(),
         "odometer_km": odometer_km as Any? ?? NSNull(), "at": at]
    }

    private static var china: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return cal
    }

    private static var iso: ISO8601DateFormatter {
        let format = ISO8601DateFormatter()
        format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return format
    }

    func fresh(_ now: Date) -> Bool {
        guard UUID(uuidString: id) != nil, (0...100).contains(battery_pct),
              range_km.map({ (0...3000).contains($0) }) ?? true,
              odometer_km.map({ (0...9_999_999).contains($0) }) ?? true,
              let stamp = Self.iso.date(from: at), Self.china.isDate(stamp, inSameDayAs: now)
        else { return false }
        return (0...1800).contains(now.timeIntervalSince(stamp))
    }

    static func parse(_ text: [String], now: Date) -> CaptureReading? {
        let rows = text.flatMap { line in
            line.precomposedStringWithCompatibilityMapping.lowercased()
                .components(separatedBy: CharacterSet(charactersIn: "|•·\n"))
                .map { $0.filter { !$0.isWhitespace } }
        }.filter { !$0.isEmpty }
        let state = ["已驻车", "充电中", "已锁车", "行驶中"]
        guard rows.contains("能量管理"), Set(rows.filter(state.contains)).count == 1,
              !rows.contains(where: { $0.range(of: #"昨天|昨日|昨晚|前天|前日|前一天|上一天|上一日|前一日|明天|明日|行程统计"#, options: .regularExpression) != nil })
        else { return nil }

        let text = rows.joined(separator: "\n")
        // Only a same-day HH:mm card is supported. Never strip a visible calendar date.
        let datePattern = #"(?<![0-9])(?:[12][0-9]{3}(?:[年./-]\n?[0-9]{1,2}[月./-]\n?[0-9]{1,2}|[0-9]{4})|[0-9]{1,2}[-/月]\n?[0-9]{1,2})(?![0-9])"#
        guard text.range(of:datePattern,options:.regularExpression) == nil else { return nil }
        // Pair adjacent lines once so a mileage figure cannot be used by two labels.
        let kmLabel = #"(?:[^\n0-9]+(?:里程|续航)|里程|续航|位置|目的地|距离)"#
        let kmValue = #"[0-9]+(?:[.][0-9]+)?(?:km|公里)"#
        let source = text.replacingOccurrences(
            of: "(?m)^(\(kmLabel):?)\n(\(kmValue))$|^(\(kmValue))\n(\(kmLabel))$",
            with: "$1$2$3$4", options: .regularExpression)
        func values(_ pattern: String) -> [String] {
            guard let re = try? NSRegularExpression(pattern: "(?m)^" + pattern + "$") else { return [] }
            return re.matches(in: source, range: NSRange(source.startIndex..., in: source)).compactMap {
                Range($0.range(at: 1), in: source).map { String(source[$0]) }
            }
        }
        let times = values(#"更新于:?\n?((?:[01][0-9]|2[0-3]):[0-5][0-9])"#)
        guard times.count == 1, rows.filter({ $0.contains("更新于") }).count == 1,
              let hour = Int(times[0].prefix(2)), let minute = Int(times[0].suffix(2)),
              let stamp = china.date(bySettingHour: hour, minute: minute, second: 0, of: now)
        else { return nil }

        func metric(_ label: String, _ unit: String) -> [String] {
            let amount = #"([0-9]{1,7}(?:\.[0-9]{1,3})?)\n?(?:"# + unit + ")"
            let name = "(?:" + label + ")"
            return values(name + ":?\n?" + amount) + values(amount + "\n?" + name)
        }
        let battery = metric("剩余电量", "%")
        let odometer = metric("总里程|车辆总里程|累计总里程", "km|公里")
        var distance = metric("剩余续航|剩余续航里程|表显续航|续航里程|电池续航|可续航里程", "km|公里")
        // A bare km figure just above 更新于 is used by the vehicle card.
        if distance.isEmpty,let i = rows.firstIndex(where: { $0.hasPrefix("更新于") }), i >= 2,
           rows[i-2].hasSuffix("%") || rows[i-2] == "剩余电量" || state.contains(rows[i-2]),
           rows[i-1].range(of: #"^[0-9]{1,4}(?:km|公里)$"#, options: .regularExpression) != nil {
            distance.append(String(rows[i-1].dropLast(2)))
        }
        guard battery.count == 1, let soc = Double(battery[0]),
              Set(distance.compactMap(Double.init)).count <= 1,
              Set(odometer.compactMap(Double.init)).count <= 1 else { return nil }
        let observation = CaptureReading(id: UUID().uuidString, battery_pct: soc,
            range_km: distance.first.flatMap(Double.init), odometer_km: odometer.first.flatMap(Double.init),
            at: iso.string(from: stamp))
        return observation.fresh(now) ? observation : nil
    }
}

enum CaptureInbox {
    static var automatic: Bool { UserDefaults.standard.bool(forKey: "automaticVehicle") }
    static let updated = Notification.Name("local.xingzhi.owner.capture")
    // Serialize the in-app intent and UI. The file is replaced atomically.
    private static let lock = NSLock()
    private static var url: URL {
        URL.applicationSupportDirectory.appending(path: "CaptureInbox/pending.json")
    }

    private static func read() throws -> CaptureReading? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let data = try Data(contentsOf: url)
        return try? JSONDecoder().decode(CaptureReading.self, from: data)
    }

    static func save(_ reading: CaptureReading) throws -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let now = Date()
        guard !automatic, reading.fresh(now) else { return false }
        if let previous = try read(), previous.fresh(now), previous.at >= reading.at { return false }
        var folder = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var attrs = URLResourceValues()
        attrs.isExcludedFromBackup = true
        try folder.setResourceValues(attrs)
        let data = try JSONSerialization.data(withJSONObject: reading.fields)
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        return true
    }

    static func pending() -> [String: Any]? {
        lock.lock()
        defer { lock.unlock() }
        guard !automatic, let item = try? read() else { return nil }
        guard item.fresh(Date()) else {
            try? FileManager.default.removeItem(at: url)
            return nil
        }
        return item.fields
    }

    static func consume(id: String) {
        lock.lock()
        defer { lock.unlock() }
        guard let item = try? read(), item.id == id else { return }
        try? FileManager.default.removeItem(at: url)
    }
}

struct ReadVehicleCapture: AppIntent {
    static var title: LocalizedStringResource { "读取极氪车况截图" }
    static var description: IntentDescription {
        IntentDescription("请选择今天刚截取的极氪能量管理截图。仅凭时分无法判断是否为旧图，请先核对日期。")
    }
    @Parameter(title: "车况截图", supportedTypeIdentifiers: ["public.image"])
    var image: IntentFile

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard UserDefaults.standard.bool(forKey: "ownerMode") else {
            return .result(dialog: "请先打开「极氪车主手记」连接车辆，开始自动同步。")
        }
        guard !CaptureInbox.automatic else {
            return .result(dialog: "当前车况来自自动同步，不能用截图覆盖。请在「极氪车主手记」查看上报时间。")
        }
        let data = image.data
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 3600]
        guard data.count <= 25 * 1024 * 1024, let source = CGImageSourceCreateWithData(data as CFData, nil),
              let type = CGImageSourceGetType(source) as String?, ["public.png", "public.jpeg", "public.heic"].contains(type),
              let frame = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { return .result(dialog: "请提供一张不超过 25 MB 的 PNG、JPEG 或 HEIC 截图。") }

        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.usesLanguageCorrection = false
        do {
            try VNImageRequestHandler(cgImage: frame, options: [:]).perform([request])
            let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
            guard let reading = CaptureReading.parse(lines, now: Date()) else {
                return .result(dialog: "仅支持今天 30 分钟内更新、只标时分的完整能量管理截图。标有日期的图片请在 App 内手动核对。")
            }
            guard try CaptureInbox.save(reading) else {
                return .result(dialog: "截图过期或已有相同时间或更新的待核对车况。")
            }
            await MainActor.run { NotificationCenter.default.post(name: CaptureInbox.updated, object: nil) }
            return .result(dialog: "请打开「极氪车主手记」核对。时分按北京时间今天推算，无法分辨昨天同一时间的截图。")
        } catch {
            return .result(dialog: "未能读取或暂存车况，请解锁手机后重试。")
        }
    }
}

struct RefreshOwnerVehicle: AppIntent {
    static var title: LocalizedStringResource { "手机刷新车况" }
    static var description: IntentDescription {
        IntentDescription("使用已连接的分享副账号查询极氪云端上报，不发送车控指令。可用于个人自动化。")
    }
    func perform() async throws -> some IntentResult & ProvidesDialog {
        do {
            guard let previous=try await PhoneFeed.shared.snapshot(),previous.authorized else {
                return .result(dialog:"请先在「极氪车主手记」中设置手机直连。")
            }
            guard let next=try await PhoneFeed.shared.fetch(manual:true),let last=next.queue.last else {
                return .result(dialog:"当前没有可用的直连车况。")
            }
            if previous.queue.last?.checked != last.checked {
                NotificationCenter.default.post(name:PhoneRefresh.changed,object:nil)
            }
            if previous.queue.last?.checked == last.checked {
                return .result(dialog:"刚刚已查询，已保留最近的车况。")
            }
            if previous.queue.last?.at == last.at {
                return .result(dialog:"已查询，车辆暂无新上报。")
            }
            return .result(dialog:"已保存新的车辆上报。")
        } catch PhoneIssue.auth {
            return .result(dialog:"副账号登录已失效，请在 App 内重新登录。")
        } catch PhoneIssue.limited {
            return .result(dialog:"服务限频，请稍后再试。")
        } catch {
            return .result(dialog:"本次没有取得新车况，已保留原记录。")
        }
    }
}
