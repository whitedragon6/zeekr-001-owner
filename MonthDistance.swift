import Foundation

struct MonthDistance {
    let km: Double?
    let partial: Bool

    init(points: [CarReading], months: [EnergyMonth], now: Date) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let start = calendar.dateInterval(of: .month, for: now)!.start
        let previous = calendar.date(byAdding: .month, value: -1, to: start)!
        let month = String(format: "%04d-%02d", calendar.component(.year, from: start),
                           calendar.component(.month, from: start))
        let report = months.last { $0.month == month && (0...100_000).contains($0.distance) }
        if let report, !report.partial {
            km = report.distance; partial = false; return
        }
        var prior: Double?, values = [Double]()
        for point in points.reversed() {
            if point.at < previous { break }
            guard point.at <= now, point.checked <= now,
                  let value = point.odometer, value > 0, value <= 9_999_999 else { continue }
            if point.at < start { prior = value; break }
            values.append(value)
        }
        let known = report?.distance
        // Newest first. Do not bridge odometer rollbacks or attribute a midnight drive to one month.
        guard let latest = values.first, let first = values.last,
              !zip(values, values.dropFirst()).contains(where: { $0 < $1 }) else {
            km = known; partial = true; return
        }
        let measured: Double?
        if prior == first {
            measured = latest - first
        } else {
            measured = nil
        }
        if let measured, measured >= (known ?? 0) {
            km = measured; partial = false
        } else {
            km = known ?? (values.count > 1 ? latest - first : nil)
            partial = true
        }
    }
}
