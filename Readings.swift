import Foundation

struct CarReading: Codable, Equatable, Sendable {
    let at: Date
    let checked: Date
    let soc: Double
    let range: Double?
    let odometer: Double?
}

enum VehicleLinkError: Error { case invalid, storage }
