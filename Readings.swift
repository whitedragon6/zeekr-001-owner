import Foundation

struct CarReading: Codable, Equatable, Sendable {
    let at: Date
    let checked: Date
    let soc: Double
    let range: Double?
    let odometer: Double?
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

    init(batch: OwnerBatch, previous: SyncedVehicle?, now: Date) throws {
        guard let end=batch.readings.last else {throw OwnerFeed.Issue.damaged}
        if let previous, let last=previous.readings.last {
            guard previous.vehicle==batch.vehicle else {throw OwnerFeed.Issue.different}
            guard batch.issued>=previous.issued, end.at>=last.at, end.checked>=last.checked else {
                throw OwnerFeed.Issue.clock
            }
        }
        var byTime=Dictionary(uniqueKeysWithValues:(previous?.readings ?? []).map { ($0.at,$0) })
        for point in batch.readings {
            if let last=byTime[point.at] {
                guard point.soc==last.soc, point.checked>=last.checked,
                      last.range==nil || last.range==point.range,
                      last.odometer==nil || last.odometer==point.odometer else {throw OwnerFeed.Issue.damaged}
            }
            byTime[point.at]=point
        }
        readings=Array(byTime.values.sorted{$0.at<$1.at}.suffix(60000))
        vehicle=batch.vehicle
        issued=batch.issued
        received=now
        tyres=batch.tyres
        cabin=batch.cabin
    }
}
