import Foundation

struct CarReading: Codable, Equatable, Sendable {
    let at: Date
    let checked: Date
    let soc: Double
    let range: Double?
    let odometer: Double?

    // Keep one display rule across both screens, the charge card and VoiceOver.
    // All driving and range calculations still use the original measurement.
    var batteryText:String {soc.formatted(.number.precision(.fractionLength(0...1)))+"%"}
}

enum VehicleLinkError: Error { case invalid, storage }

// A stream belongs to a single source and vehicle. Manual readings and demo fixtures
// never become automatic samples, including after restoring an older backup.
struct SyncedVehicle: Codable {
    let vehicle: String
    let issued: Date
    let received: Date
    let readings: [CarReading]
    let tyres: [Double]?
    let cabin: Double?
    let signals: [String: Double]?

    init(batch: OwnerBatch, previous: SyncedVehicle?, now: Date) throws {
        guard let end=batch.readings.last else {throw OwnerFeed.Issue.damaged}
        if let previous, let last=previous.readings.last {
            guard previous.vehicle==batch.vehicle else {throw OwnerFeed.Issue.different}
            guard batch.issued>=previous.issued, end.at>=last.at, end.checked>=last.checked else {
                throw OwnerFeed.Issue.clock
            }
        }
        // Both feeds deliver time-ordered samples. Keep the untouched prefix,
        // then merge only the overlapping tail, including holes in older snapshots.
        let history=previous?.readings ?? []
        let incoming=batch.readings
        guard zip(incoming,incoming.dropFirst()).allSatisfy({$0.at < $1.at}) else {
            throw OwnerFeed.Issue.damaged
        }
        let first=incoming[0].at
        var start=history.count
        while start>0 && history[start-1].at>=first {start-=1}
        var i=start
        var tail=[CarReading]()
        tail.reserveCapacity(incoming.count)
        for point in incoming {
            while i<history.count && history[i].at<point.at {
                tail.append(history[i])
                i+=1
            }
            if i<history.count && history[i].at==point.at {
                let last=history[i]
                guard point.soc==last.soc, point.checked>=last.checked,
                      last.range==nil || last.range==point.range,
                      last.odometer==nil || last.odometer==point.odometer else {throw OwnerFeed.Issue.damaged}
                i+=1
            }
            tail.append(point)
        }
        let limit=60000
        if tail.count>=limit {
            readings=Array(tail.suffix(limit))
        } else {
            let lower=max(0,start+tail.count-limit)
            readings=Array(history[lower..<start]+tail)
        }
        vehicle=batch.vehicle
        issued=batch.issued
        received=now
        tyres=batch.tyres
        cabin=batch.cabin
        signals=batch.signals
    }
}
