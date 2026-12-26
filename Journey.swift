import Foundation

struct DriveInterval: Identifiable {
    let id: String
    let start: CarReading
    let end: CarReading
    let distance: Double
    let drop: Double
    let eligible: Bool
    let excluded: Bool
}

struct Journey {
    let points: [CarReading]
    let intervals: [DriveInterval]
    let observedKM: Double
    let suggestedRate: Double?
    let eligibleKM: Double
    let eligibleCount: Int

    // Supply readings from one car. Use vehicle report time, not the polling time.
    init(_ readings: [CarReading], excluding: Set<String> = []) {
        let ordered:[CarReading]
        if zip(readings,readings.dropFirst()).allSatisfy({$0.at<$1.at}) {
            ordered=readings
        } else {
            let latest = Dictionary(readings.map { ($0.at, $0) }, uniquingKeysWith: {
                $0.checked > $1.checked ? $0 : $1
            })
            ordered = latest.values.sorted { $0.at < $1.at }
        }
        let maxGap: TimeInterval = 10 * 60
        var segments: [DriveInterval] = []
        var active: (start: CarReading, end: CarReading)?

        func append(_ a: CarReading, _ b: CarReading, continuous: Bool) {
            guard let first = a.odometer, let last = b.odometer else { return }
            let distance = last - first
            let drop = a.soc - b.soc
            let eligible = continuous && distance >= 20 && drop >= 10 - 1e-8 &&
                (0.5...15).contains(distance / drop)
            // Keep exclusions stable when a later sample extends an ongoing drive.
            let id = String(a.at.timeIntervalSinceReferenceDate.bitPattern, radix: 16)
            segments.append(DriveInterval(id: id, start: a, end: b, distance: distance,
                                          drop: drop, eligible: eligible, excluded: excluding.contains(id)))
        }
        func finish() {
            if let active { append(active.start, active.end, continuous: true) }
            active = nil
        }

        for (a, b) in zip(ordered, ordered.dropFirst()) {
            let elapsed = b.at.timeIntervalSince(a.at)
            guard let first = a.odometer, let last = b.odometer,
                  (0...9_999_999).contains(first), (first...9_999_999).contains(last),
                  (0...100).contains(a.soc), (0...100).contains(b.soc),
                  elapsed > 0, last - first <= 180 * elapsed / 3600 else {
                finish()
                continue
            }
            if elapsed > maxGap || b.soc > a.soc {
                finish()
                if last > first { append(a, b, continuous: false) }
            } else if last == first {
                // A brief standstill need not split a journey. Never count trailing idle drain.
                if let active, b.at.timeIntervalSince(active.end.at) > maxGap { finish() }
            } else {
                active = (active?.start ?? a, b)
            }
        }
        finish()

        points = ordered
        intervals = segments.reversed()
        observedKM = segments.reduce(0) { $0 + $1.distance }
        let usable = segments.filter { $0.eligible && !$0.excluded }
        eligibleCount = usable.count
        eligibleKM = usable.reduce(0) { $0 + $1.distance }
        let drop = usable.reduce(0) { $0 + $1.drop }
        suggestedRate = drop > 0 ? eligibleKM / drop : nil
    }
}
