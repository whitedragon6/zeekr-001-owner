import Foundation

// Run from the project directory: swiftc EnergyModel.swift ReportRecord.swift Tests/ReportTest.swift -o /tmp/report-test && /tmp/report-test
@main struct ReportTest {
    static func main() throws {
        func load(_ name: String) throws -> [ReportRecord] {
            try ReportRecord.csv(Data(contentsOf: URL(fileURLWithPath: "Examples/\(name).csv")))
        }
        let months = try load("months"), trips = try load("trips")
        precondition(months.count == 2 && !months[0].partial && months[1].partial)
        precondition(trips.count == 2 && trips.allSatisfy { $0.trip && $0.month == nil })
        let saved = try ReportRecord.merged(existing: months, batch: trips + trips)
        precondition(saved.count == 4 && EnergyModel(months: saved.compactMap(\.month)).km == 150)
        let removed = try ReportRecord.merged(existing: saved, batch: trips, removing: true)
        precondition(removed == months)
        let missing = "出发时间,里程,电耗\n2024-02-29 08:00,20,"
        precondition((try? ReportRecord.csv(Data(missing.utf8))) == nil)
        let mixed = "年月,出发时间,里程,电耗\n2024-02,2024-02-29 08:00,20,4"
        precondition((try? ReportRecord.csv(Data(mixed.utf8))) == nil)
        let frame = ["行程详情", "2024-02-29 08:00", "行程里程 20 km", "耗电量 4 kWh"]
        precondition(ReportRecord.recognize(frame) == trips[0])

        var old = months[0]
        old.partial = true
        let day = ReportDay(day: 7, km: 18, minutes: 42, moving: 3, stationary: 1)
        old.detail = MonthDetail(trips: 3, hours: 5, farthest: 50, longest: 2, moving: 20, charges: 1, daily: [day])
        let summary = ReportRecord(old.stamp, old.distance, old.energy, nil)
        let closed = try ReportRecord.merged(existing: [old], batch: [summary])
        precondition(!closed[0].partial && closed[0].detail == old.detail && closed[0].dynamic == old.dynamic)
        precondition((try? ReportRecord.merged(existing: closed, batch: [old])) == nil)
        var more = ReportRecord(old.stamp, 150, 35, 20)
        precondition((try? ReportRecord.merged(existing: [old], batch: [more])) == nil)
        more.detail = MonthDetail(trips: 4, hours: 6, farthest: 50, longest: 2, moving: 30, charges: 1)
        let updated = try ReportRecord.merged(existing: [old], batch: [more])
        precondition(updated[0].detail?.daily == [day] && updated[0].detail?.trips == 4)
        more.detail?.daily = [ReportDay(day: 7, km: 19, minutes: 42, moving: 3, stationary: 1)]
        precondition((try? ReportRecord.merged(existing: [old], batch: [more])) == nil)
        print("CSV, recognition and merge checks passed.")
    }
}
