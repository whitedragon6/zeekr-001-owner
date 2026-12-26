import Foundation
import CryptoKit

// swiftc Readings.swift OwnerFeed.swift Tests/OwnerFeedTest.swift -o /tmp/owner-feed-test
// For a synthetic writer fixture, pass --fixture <file> and supply the code on stdin.
@main struct OwnerFeedTest {
    static func reject<T>(_ test: () throws -> T, line: UInt = #line) {
        do { _ = try test(); fatalError("Invalid fixture accepted at line \(line)") }
        catch is OwnerFeed.Issue {}
        catch { fatalError("Unexpected error at line \(line)") }
    }

    static func main() throws {
        if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--fixture" {
            do {
                let input = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2]))
                guard let code = readLine() else { throw OwnerFeed.Issue.code }
                let batch = try OwnerFeed.decode(input, code: code)
                print("Decoded \(batch.readings.count) readings, tyres: \(batch.tyres != nil), cabin: \(batch.cabin != nil)")
            } catch {
                print("Invalid test fixture.")
                exit(1)
            }
            return
        }
        precondition(CommandLine.arguments.count == 1)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let vehicle = UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: "")
        let key = SymmetricKey(size: .bits256)
        func pairingCode(_ key: SymmetricKey) -> String {
            key.withUnsafeBytes { Data($0) }.base64EncodedString()
                .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "=", with: "")
        }
        let code = pairingCode(key)
        let row = #"{"at":1799999999000,"checked":1800000000000,"battery_pct":58.75,"range_km":null,"odometer_km":1234.5}"#
        let payload = #"{"v":1,"vehicle":"\#(vehicle)","issued":1800000000000,"readings":[\#(row)]}"#
        func pack(_ text: String, aad: String = "zeekr-owner-journal/feed/v1") throws -> Data {
            let sealed = try AES.GCM.seal(Data(text.utf8), using: key, authenticating: Data(aad.utf8))
            let nonce = sealed.nonce.withUnsafeBytes { Data($0) }.base64EncodedString()
            let cipher = (sealed.ciphertext + sealed.tag).base64EncodedString()
            return Data(#"{"v":1,"nonce":"\#(nonce)","ciphertext":"\#(cipher)"}"#.utf8)
        }
        func parse(_ data: Data) throws -> OwnerBatch {
            try OwnerFeed.decode(data, code: code, expectedVehicle: vehicle, now: now)
        }
        let good = try pack(payload)
        let first = try parse(good)
        precondition(first.issued == now && first.vehicle == vehicle && first.tyres == nil && first.cabin == nil)
        precondition(first.readings == [CarReading(at: now.addingTimeInterval(-1), checked: now,
                                                 soc: 58.75, range: nil, odometer: 1234.5)])
        let extra = String(payload.dropLast()) + #","details":{"tyres_kpa":[100,230,240.5,500],"cabin_c":-12.5}}"#
        let detail = try parse(pack(extra))
        precondition(detail.tyres == [100,230,240.5,500] && detail.cabin == -12.5)
        let stored=try SyncedVehicle(batch:detail,previous:nil,now:now)
        let reopened=try JSONDecoder().decode(SyncedVehicle.self,from:JSONEncoder().encode(stored))
        let repeated=try SyncedVehicle(batch:detail,previous:reopened,now:now)
        precondition(repeated.readings.count==1 && repeated.tyres==detail.tyres)
        let different=OwnerBatch(vehicle:String(repeating:"z",count:32),issued:now,readings:first.readings,tyres:nil,cabin:nil)
        reject {try SyncedVehicle(batch:different,previous:stored,now:now)}
        let stale=OwnerBatch(vehicle:first.vehicle,issued:now.addingTimeInterval(-10),readings:first.readings,tyres:nil,cabin:nil)
        reject {try SyncedVehicle(batch:stale,previous:stored,now:now)}
        // Irregularly spaced Mac snapshots can fill a gap and append in the same fetch.
        func sample(_ offset:Int,soc:Double=60)->CarReading {
            let at=now.addingTimeInterval(Double(offset-61000))
            return CarReading(at:at,checked:now,soc:soc,range:nil,odometer:nil)
        }
        func batch(_ samples:[CarReading])->OwnerBatch {
            OwnerBatch(vehicle:vehicle,issued:now,readings:samples,tyres:nil,cabin:nil)
        }
        let oldSeries=try SyncedVehicle(batch:batch([sample(0),sample(2),sample(4)]),previous:nil,now:now)
        let filled=try SyncedVehicle(batch:batch([sample(1),sample(2),sample(3),sample(5)]),previous:oldSeries,now:now)
        precondition(filled.readings == (0...5).map {sample($0)})
        for bad in [[sample(2,soc:61),sample(5)], [sample(4),sample(4)], [sample(5),sample(4)]] {
            reject {try SyncedVehicle(batch:batch(bad),previous:oldSeries,now:now)}
        }
        let full=try SyncedVehicle(batch:batch((0..<60_000).map{sample($0)}),previous:nil,now:now)
        let capped=try SyncedVehicle(batch:batch([sample(59_999),sample(60_000)]),previous:full,now:now)
        precondition(capped.readings.count==60_000 && capped.readings.first==sample(1) &&
                     capped.readings.last==sample(60_000) && full.readings.first==sample(0))
        let empty = try parse(pack(String(payload.dropLast()) + #","details":{"tyres_kpa":null,"cabin_c":null}}"#))
        precondition(empty.tyres == nil && empty.cabin == nil)
        reject { try OwnerFeed.decode(good, code: pairingCode(SymmetricKey(size: .bits256)), now: now) }
        reject { try OwnerFeed.decode(good, code: code + "=", now: now) }
        reject { try OwnerFeed.decode(good, code: code, expectedVehicle: "wrong", now: now) }
        reject { try parse(pack(payload, aad: "wrong-domain")) }
        var tampered = good
        tampered[tampered.count-12] = tampered[tampered.count-12] == 65 ? 66 : 65
        reject { try parse(tampered) }
        reject { try parse(Data((#"{"v":1,"# + String(decoding: good.dropFirst(), as: UTF8.self)).utf8)) }
        reject { try parse(Data(count: 2 * 1024 * 1024 + 1)) }
        for (token, replacement) in [
            (#""v":1"#, #""v":true"#), (#""v":1"#, #""v":1,"v":1"#), (vehicle, "invalid"),
            ("58.75", "true"), ("58.75", "null"), ("58.75", "101"), ("1234.5", "-1"), ("null", "3001"),
            ("1799999999000", "1800000000001"), ("1799999999000", "1.25"),
            ("1799999999000", "1799999999"),
            (#""checked":1800000000000"#, #""checked":1800000000001"#),
            (#""range_km":null"#, #""other":null"#), (row, ""), (row, row+","+row),
            (row, row+","+row.replacingOccurrences(of:"1799999999000",with:"1799999998000"))
        ] {
            let invalid = try pack(payload.replacingOccurrences(of: token, with: replacement))
            reject { try parse(invalid) }
        }
        for (token, replacement) in [("500","501"), ("230","null"), ("100,",""), ("-12.5","-51"), ("-12.5","true")] {
            let invalid = try pack(extra.replacingOccurrences(of: token, with: replacement))
            reject { try parse(invalid) }
        }
        _ = try OwnerFeed.decode(good, code: code, now: now.addingTimeInterval(-180))
        reject { try OwnerFeed.decode(good, code: code, now: now.addingTimeInterval(-180.01)) }
        let rows = (0...5000).map { row.replacingOccurrences(of: "1799999999000", with: String(1799999990000 + $0)) }
        let maximum = try parse(pack(payload.replacingOccurrences(of: row, with: rows.dropLast().joined(separator: ","))))
        precondition(maximum.readings.count == 5000)
        reject { try parse(pack(payload.replacingOccurrences(of: row, with: rows.joined(separator: ",")))) }

        // Local temporary directory only. Tests never call Keychain or the picker.
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: root) }
        let file = root.appendingPathComponent("owner-feed.json")
        reject { try OwnerFeed.read(from: URL(string: "data:,nothing")!) }
        reject { try OwnerFeed.read(from: root) }
        try good.write(to: file)
        let reread = try OwnerFeed.read(from: root)
        precondition(reread == good)
        let alias = root.appendingPathComponent("alias")
        try fm.createSymbolicLink(at: alias, withDestinationURL: root)
        reject { try OwnerFeed.read(from: alias) }
        try Data(count: 2 * 1024 * 1024 + 1).write(to: file)
        reject { try OwnerFeed.read(from: root) }
        try fm.removeItem(at: file)
        let other = root.appendingPathComponent("other")
        try good.write(to: other)
        try fm.createSymbolicLink(at: file, withDestinationURL: other)
        reject { try OwnerFeed.read(from: root) }
        print("Owner feed synthetic checks passed.")
    }
}
