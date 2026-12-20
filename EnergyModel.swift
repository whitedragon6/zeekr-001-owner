import Foundation

struct ReportDay: Codable, Hashable, Identifiable {
    let day: Int
    let km: Double?
    let minutes: Double?
    let moving: Double?
    let stationary: Double?
    var total: Double?
    var id: Int {day}
}

struct MonthDetail: Codable, Hashable {
    let trips: Int
    let hours: Double
    let farthest: Double
    let longest: Double
    let moving: Double
    let charges: Int
    var daily: [ReportDay]?
    var unsplitKM:Double { (daily ?? []).reduce(0) { $0 + ($1.total == nil ? 0 : $1.km ?? 0) } }
    var unsplitEnergy:Double { (daily ?? []).compactMap(\.total).reduce(0,+) }

    func valid(km: Double, kWh: Double, days:Int)->Bool {
        let entries=daily ?? []
        return (0...5000).contains(trips) && (0...744).contains(hours) && (0...744).contains(longest)
            && (0...km+1).contains(farthest) && (0...kWh+0.1).contains(moving) && (0...1000).contains(charges)
            && entries.count<=days && Set(entries.map(\.day)).count==entries.count
            && entries.allSatisfy { d in
                (1...days).contains(d.day) && (d.total==nil || (d.moving==nil && d.stationary==nil))
                    && [d.km,d.minutes,d.moving,d.stationary,d.total].compactMap{$0}.allSatisfy{(0...10000).contains($0)}
            }
    }
}

struct EnergyMonth: Codable, Identifiable, Equatable {
    let month: String
    let distance: Double
    let energy: Double
    let dynamic: Double?
    let partial: Bool
    var detail: MonthDetail?
    var id: String { month }

    var dayCount: Int? {
        guard month.utf8.count == 7, month.range(of: #"^[0-9]{4}-(0[1-9]|1[0-2])$"#, options: .regularExpression) != nil,
              let y = Int(month.prefix(4)), y > 0, let m = Int(month.suffix(2)) else { return nil }
        let calendar = Calendar(identifier: .gregorian)
        guard let date = calendar.date(from: DateComponents(year: y, month: m, day: 1)) else { return nil }
        return calendar.range(of: .day, in: .month, for: date)?.count
    }
}

struct EnergyModel {
    let months: [EnergyMonth]
    let km: Double
    let kWh: Double
    let overall: Double?
    let driving: Double?
    let extraPerDay: Double?
    let testedMonths: Int
    let mae: Double?
    let simpleMAE: Double?
    let drivingMAE: Double?
    let drivingTests: Int
    let recentBaseline: Bool
    let validation: DayValidation?

    struct DayValidation {
        let count:Int
        let mae:Double
        let wape:Double
        let trainingDays:Int
        init?(_ months:[EnergyMonth]) {
            guard months.count>=6 else {return nil}
            var km=0.0, energy=0.0, actual=0.0, error=0.0, train=0, test=0
            for (index,month) in months.enumerated() {
                for day in month.detail?.daily ?? [] {
                    guard let x=day.km,x>0,let y=day.moving else {continue}
                    if index<months.count-3 {km+=x;energy+=y;train+=1}
                    else if km>0 {test+=1;actual+=y;error+=abs(x*energy/km-y)}
                }
            }
            guard train>=30,test>=15,actual>0 else {return nil}
            count=test;trainingDays=train;mae=error/Double(test);wape=100*error/actual
        }
    }

    private struct Totals {
        var distance = 0.0, energy = 0.0, drivingKM = 0.0, drivingEnergy = 0.0
        var residual = 0.0, days = 0.0
        var overall: Double? { distance > 0 ? 100 * energy / distance : nil }
        var driving: Double? { drivingKM > 0 ? 100 * drivingEnergy / drivingKM : nil }
        var recent:Double?
        var extra: Double? { recent ?? (days > 0 ? residual / days : nil) }

        mutating func add(_ row: EnergyMonth, daysInMonth: Int) {
            distance += row.distance
            energy += row.energy
            guard let rate = row.dynamic, row.distance > 0 else { return }
            let used = row.detail?.moving ?? row.distance * rate / 100
            let covered = row.distance - (row.detail?.unsplitKM ?? 0)
            guard covered>0 else {return}
            let delta = row.energy - used - (row.detail?.unsplitEnergy ?? 0)
            // Allow display rounding of 1 km, 0.1 kWh and 0.1 kWh/100 km.
            let tolerance = 0.05 + 0.5 * rate / 100 + 0.05 * row.distance / 100
            guard delta >= -tolerance else { return }
            drivingKM += covered
            drivingEnergy += used
            if !row.partial {
                residual += max(0, delta)
                let knownDays=daysInMonth - (row.detail?.daily?.filter{$0.total != nil}.count ?? 0)
                days += Double(knownDays)
                recent = row.detail != nil && knownDays>0 ? max(0,delta)/Double(knownDays) : nil
            }
        }
    }

    init(months input: [EnergyMonth], undated: EnergyMonth? = nil) {
        var rows: [String: EnergyMonth] = [:]
        for row in input {
            guard row.dayCount != nil, row.distance.isFinite, row.distance >= 0,
                  row.energy.isFinite, row.energy >= 0 else { continue }
            if row.partial && rows[row.month]?.partial == false { continue }
            // A completed report supersedes a partial one. Otherwise prefer the last import.
            let detail = row.detail.flatMap { $0.valid(km:row.distance,kWh:row.energy,days:row.dayCount ?? 0) ? $0:nil }
            rows[row.month] = EnergyMonth(month: row.month, distance: row.distance, energy: row.energy,
                dynamic: row.dynamic.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }, partial: row.partial)
            rows[row.month]?.detail=detail
        }
        // A screenshot marked “this month” has no calendar date. It cannot be
        // stacked on dated reports, used for daily overhead, or backtested.
        if rows.isEmpty, let r=undated, r.month.isEmpty, r.partial,
           r.distance.isFinite, r.energy.isFinite, r.distance>0, r.energy>0 {
            rows[r.month]=r
        }
        months = rows.values.sorted { $0.month < $1.month }
        validation=DayValidation(months)
        var full = Totals(), all = Totals()
        var count = 0, error = 0.0, simpleError = 0.0, driveError = 0.0, driveCount = 0
        for row in months {
            if row.month.isEmpty {
                all.add(row, daysInMonth:0)
                continue
            }
            guard let days = row.dayCount else { continue }
            all.add(row, daysInMonth: days)
            guard !row.partial else { continue }
            // Score before adding this month. Never use a later month or a partial month to train this fold.
            if row.distance > 0, let estimate = Self.estimate(km: row.distance, days: Double(days),
                    overall: full.overall, driving: full.driving, extra: full.extra) {
                error += abs(estimate - row.energy) * 100 / row.distance
                if let avg=full.overall {simpleError += abs(avg - row.energy*100/row.distance)}
                if let drive=full.driving, let detail=row.detail, row.distance>detail.unsplitKM {
                    driveError += abs(drive - detail.moving*100/(row.distance-detail.unsplitKM))
                    driveCount += 1
                }
                count += 1
            }
            full.add(row, daysInMonth: days)
        }
        km = all.distance
        kWh = all.energy
        overall = all.overall
        driving = all.driving
        extraPerDay = all.extra
        recentBaseline = all.recent != nil
        testedMonths = count
        mae = count > 0 ? error / Double(count) : nil
        simpleMAE = count > 0 ? simpleError / Double(count) : nil
        drivingTests = driveCount
        drivingMAE = driveCount > 0 ? driveError / Double(driveCount) : nil
    }

    private static func estimate(km: Double, days: Double, overall: Double?,
                                 driving: Double?, extra: Double?) -> Double? {
        guard km.isFinite, days.isFinite, km >= 0, days >= 0 else { return nil }
        if let driving, let extra { return driving * km / 100 + extra * days }
        guard km > 0, let overall else { return nil }
        return overall * km / 100
    }

    // Estimated vehicle consumption in kWh. The residual does not isolate parking or charger losses.
    func predict(km: Double, days: Double) -> Double? {
        Self.estimate(km: km, days: days, overall: overall, driving: driving, extra: extraPerDay)
    }
}
