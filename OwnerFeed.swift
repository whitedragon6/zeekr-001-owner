import Foundation
import CryptoKit
import Security
import Darwin

struct OwnerBatch: Sendable {
    let vehicle: String
    let issued: Date
    let readings: [CarReading]
    // Optional details refer only to readings.last.
    let tyres: [Double]?
    let cabin: Double?
    var signals: [String: Double]? = nil
}

actor OwnerFeed {
    enum Issue: LocalizedError {
        case code, damaged, clock, different, paired, unpaired, keychain, folder, file, downloading, size

        var errorDescription: String? {
            switch self {
            case .code: return "配对码格式不对，请从自己的 Mac 重新复制完整配对码。"
            case .damaged: return "配对码不匹配或快照校验未通过，请核对配对码和同步文件。"
            case .clock: return "同步文件的时间超前，请核对 Mac 和手机的日期与时间。"
            case .different: return "采集来源已改变，未合并。如果 Mac 已重新绑定，请先确认原记录是否还要保留。"
            case .paired: return "本机已经配对。更换同步目录前，请先解除原配对。"
            case .unpaired: return "请先选取同步文件夹并输入配对码。"
            case .keychain: return "无法访问本机钥匙串，请解锁手机后重试。"
            case .folder: return "无法访问同步文件夹，请在「文件」中检查授权。若目录已移动，请解除配对后重新选取。"
            case .file: return "未能读取 owner-feed.json。请确认 Mac 已写入文件，且文件在所选目录下，不是链接。"
            case .downloading: return "iCloud 正在更新同步文件，请稍后重试。"
            case .size: return "同步文件超过 2 MiB，请在 Mac 上缩小快照后重试。"
            }
        }
    }

    private struct Pair: Codable {
        var bookmark: Data
        let key: Data
        let vehicle: String
    }

    private static let limit = 2 * 1024 * 1024
    private static let name = "owner-feed.json"
    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "owner-feed.v1",
         kSecAttrAccount as String: "local",
         kSecAttrSynchronizable as String: false]
    }

    private func saved() throws -> Pair? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var value: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &value)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = value as? Data,
              let pair = try? PropertyListDecoder().decode(Pair.self, from: data),
              pair.key.count == 32 else { throw Issue.keychain }
        return pair
    }

    func isPaired() throws -> Bool { try saved() != nil }

    func unpair() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Issue.keychain }
    }

    func pair(folder: URL, code: String) async throws -> OwnerBatch {
        guard try !isPaired() else { throw Issue.paired }
        let key = try Self.parseCode(code)
        guard folder.isFileURL, folder.startAccessingSecurityScopedResource() else { throw Issue.folder }
        defer { folder.stopAccessingSecurityScopedResource() }
        let bytes:Data
        do {bytes=try Self.read(from:folder)}
        catch Issue.downloading {
            try await Task.sleep(for:.seconds(2))
            bytes=try Self.read(from:folder)
        }
        guard try !isPaired() else {throw Issue.paired}
        let batch = try Self.open(bytes, key: key, expectedVehicle: nil, now: Date())
        let pair = Pair(bookmark: try Self.bookmark(folder), key: key, vehicle: batch.vehicle)
        var request = query
        request[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        request[kSecValueData as String] = try PropertyListEncoder().encode(pair)
        try Task.checkCancellation()
        let status = SecItemAdd(request as CFDictionary, nil)
        if status == errSecDuplicateItem { throw Issue.paired }
        guard status == errSecSuccess else { throw Issue.keychain }
        return batch
    }

    func fetch() async throws -> OwnerBatch {
        guard var pair = try saved() else { throw Issue.unpaired }
        var stale = false
        guard let folder = try? URL(resolvingBookmarkData: pair.bookmark,
                                    options: [.withoutUI, .withoutImplicitStartAccessing],
                                    relativeTo: nil, bookmarkDataIsStale: &stale),
              folder.isFileURL, folder.startAccessingSecurityScopedResource() else { throw Issue.folder }
        defer { folder.stopAccessingSecurityScopedResource() }
        let batch = try Self.open(Self.read(from: folder), key: pair.key, expectedVehicle: pair.vehicle, now: Date())
        try Task.checkCancellation()
        if stale {
            pair.bookmark = try Self.bookmark(folder)
            let update = [kSecValueData as String: try PropertyListEncoder().encode(pair)]
            guard SecItemUpdate(query as CFDictionary, update as CFDictionary) == errSecSuccess else { throw Issue.keychain }
        }
        return batch
    }

    private static func bookmark(_ folder: URL) throws -> Data {
        guard let data = try? folder.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil,
                                                 relativeTo: nil) else { throw Issue.folder }
        return data
    }

    // The caller holds the scope for the selected directory throughout coordination.
    static func read(from folder: URL) throws -> Data {
        guard folder.isFileURL, folder.host == nil || folder.host == "" || folder.host == "localhost" else { throw Issue.folder }
        let directory = Darwin.open(folder.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard directory >= 0 else { throw Issue.folder }
        defer { Darwin.close(directory) }
        let file = folder.appendingPathComponent(name)
        var attributes = stat()
        if fstatat(directory, name, &attributes, AT_SYMLINK_NOFOLLOW) == 0 {
            guard attributes.st_mode & S_IFMT == S_IFREG else { throw Issue.file }
            guard attributes.st_size <= limit else { throw Issue.size }
        }
        let info = try? file.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey, .isAliasFileKey])
        if info?.isAliasFile == true { throw Issue.file }
        if let status = info?.ubiquitousItemDownloadingStatus, status != .current {
            do { try FileManager.default.startDownloadingUbiquitousItem(at: file) }
            catch { throw Issue.file }
            throw Issue.downloading
        }
        var coordinationError: NSError?
        var result: Result<Data, Error> = .failure(Issue.file)
        NSFileCoordinator().coordinate(readingItemAt: file, options: .withoutChanges, error: &coordinationError) { url in
            result = Result {
                guard url.standardizedFileURL.path == file.standardizedFileURL.path else { throw Issue.file }
                // Recheck after coordination and open relative to the pinned directory, never following a replacement link.
                let fd = openat(directory, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
                guard fd >= 0 else { throw Issue.file }
                let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
                defer { try? handle.close() }
                var statInfo = stat()
                guard fstat(fd, &statInfo) == 0, statInfo.st_mode & S_IFMT == S_IFREG else { throw Issue.file }
                guard statInfo.st_size <= limit else { throw Issue.size }
                guard let data = try? handle.read(upToCount: limit + 1), !data.isEmpty else { throw Issue.file }
                guard data.count <= limit else { throw Issue.size }
                guard data.count == statInfo.st_size else { throw Issue.file }
                return data
            }
        }
        guard coordinationError == nil else { throw Issue.file }
        return try result.get()
    }

    private static func parseCode(_ code: String) throws -> Data {
        let code = code.trimmingCharacters(in: .whitespacesAndNewlines)
        let base64 = code.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/") + "="
        guard code.utf8.count == 43, !code.contains("+"), !code.contains("/"),
              let data = Data(base64Encoded: base64), data.count == 32,
              data.base64EncodedString() == base64 else { throw Issue.code }
        return data
    }

    static func decode(_ data: Data, code: String, expectedVehicle: String? = nil, now: Date = Date()) throws -> OwnerBatch {
        try open(data, key: parseCode(code), expectedVehicle: expectedVehicle, now: now)
    }

    private static func open(_ data: Data, key: Data, expectedVehicle: String?, now: Date) throws -> OwnerBatch {
        guard data.count <= limit else { throw Issue.size }
        let (envelope, count) = try object(data)
        guard count == 3, integer(envelope["v"]) == 1,
              let nonce = binary(envelope["nonce"]), nonce.count == 12,
              let cipher = binary(envelope["ciphertext"]), cipher.count > 16,
              let box = try? AES.GCM.SealedBox(combined: nonce + cipher),
              let clear = try? AES.GCM.open(box, using: SymmetricKey(data: key),
                                            authenticating: Data("zeekr-owner-journal/feed/v1".utf8)) else { throw Issue.damaged }
        let (payload, fields) = try object(clear)
        guard integer(payload["v"]) == 1, let vehicle = payload["vehicle"] as? String,
              vehicle.utf8.count == 32, vehicle.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              let issued = integer(payload["issued"]), issued > 0,
              let rows = payload["readings"] as? [[String: Any]], (1...5000).contains(rows.count),
              fields == 4 + 5 * rows.count + (payload["details"] == nil ? 0 : 3) else { throw Issue.damaged }
        if let expectedVehicle, expectedVehicle != vehicle { throw Issue.different }
        let timestamp = Date(timeIntervalSince1970: Double(issued) / 1000)
        guard timestamp.timeIntervalSince(now) <= 180 else { throw Issue.clock }
        var previous: Int64 = 999_999_999_999
        var lastCheck: Int64 = 0
        let readings = try rows.map { row -> CarReading in
            guard row.count == 5, let at = integer(row["at"]), let checked = integer(row["checked"]),
                  previous < at, at <= checked, lastCheck <= checked, checked <= issued,
                  let soc = try number(row["battery_pct"], limit: 100) else { throw Issue.damaged }
            previous = at
            lastCheck = checked
            return CarReading(at: Date(timeIntervalSince1970: Double(at) / 1000),
                              checked: Date(timeIntervalSince1970: Double(checked) / 1000), soc: soc,
                              range: try number(row["range_km"], limit: 3000),
                              odometer: try number(row["odometer_km"], limit: 9_999_999))
        }
        var tyres: [Double]?, cabin: Double?
        if let raw = payload["details"] {
            guard let detail = raw as? [String: Any], detail.count == 2 else { throw Issue.damaged }
            cabin = try number(detail["cabin_c"], lower: -50, limit: 85)
            if !(detail["tyres_kpa"] is NSNull) {
                guard let values = detail["tyres_kpa"] as? [Any], values.count == 4 else { throw Issue.damaged }
                tyres = try values.map {
                    guard let value = try number($0, lower: 100, limit: 500) else { throw Issue.damaged }
                    return value
                }
            }
        }
        return OwnerBatch(vehicle: vehicle, issued: timestamp, readings: readings, tyres: tyres, cabin: cabin)
    }

    // JSONSerialization collapses duplicate keys. Count separators outside strings before accepting either schema.
    private static func object(_ bytes: Data) throws -> ([String: Any], Int) {
        guard String(data: bytes, encoding: .utf8) != nil,
              let value = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any] else { throw Issue.damaged }
        var quoted = false, escaped = false, fields = 0
        for byte in bytes {
            if escaped { escaped = false }
            else if quoted && byte == 92 { escaped = true }
            else if byte == 34 { quoted.toggle() }
            else if !quoted && byte == 58 { fields += 1 }
        }
        return (value, fields)
    }

    private static func binary(_ value: Any?) -> Data? {
        guard let s = value as? String, let data = Data(base64Encoded: s), data.base64EncodedString() == s else { return nil }
        return data
    }

    private static func integer(_ value: Any?) -> Int64? {
        guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
              let i = Int64(n.stringValue) else { return nil }
        return i
    }

    private static func number(_ value: Any?, lower: Double = 0, limit: Double) throws -> Double? {
        if value is NSNull { return nil }
        guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), (lower...limit).contains(n.doubleValue)
        else { throw Issue.damaged }
        return n.doubleValue
    }
}
