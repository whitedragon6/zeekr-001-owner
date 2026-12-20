import Foundation

struct UsageSummary {
    struct Day: Identifiable {
        let id: Date
        let label: String
        var reports = 0
        var km: Double?
        var incomplete = false
        var excluded = false
    }

    let rows: [Day]
    let skipped: Int
    var observedDays: Int { rows.filter { $0.reports > 0 }.count }
    var coveredDays: Int { rows.compactMap(\.km).count }
    var km: Double? { coveredDays > 0 ? rows.compactMap(\.km).reduce(0,+) : nil }
    var drivingDays: [Day] { rows.filter { ($0.km ?? 0) > 0 } }
    var referenceDays: [Day] { drivingDays.filter { !$0.incomplete && !$0.excluded && $0.id != rows.last?.id } }
    var median: Double? { Self.middle(drivingDays) }
    var typical: Double? { referenceDays.count >= 5 ? Self.middle(referenceDays) : nil }

    private static func middle(_ days: [Day]) -> Double? {
        let values = days.compactMap(\.km).sorted()
        guard !values.isEmpty else { return nil }
        return (values[(values.count-1)/2] + values[values.count/2]) / 2
    }

    init(_ journey: Journey, days: Int, now: Date = Date()) {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let today = cal.startOfDay(for: now)
        let count = days == 30 ? 30 : 7
        var days = (1-count...0).map { offset -> Day in
            let d = cal.date(byAdding: .day, value: offset, to: today)!
            return Day(id: d, label: "\(cal.component(.month, from: d))/\(cal.component(.day, from: d))")
        }
        let first = days[0].id
        let indices = Dictionary(uniqueKeysWithValues: days.indices.map { (days[$0].id, $0) })
        var previous: CarReading?
        var skipped = 0
        for point in journey.points where point.at <= now {
            defer { previous = point }
            guard point.at >= first, let i = indices[cal.startOfDay(for: point.at)] else { continue }
            days[i].reports += 1
            guard let prior = previous else { continue }
            let seconds = point.at.timeIntervalSince(prior.at)
            // Only adjacent readings can establish distance. Leave missing days empty.
            if let a = prior.odometer, let b = point.odometer,
               (0...9_999_999).contains(a), (a...9_999_999).contains(b) {
                if prior.at >= days[i].id, seconds > 0, seconds <= 600, b-a <= 180*seconds/3600 {
                    days[i].km = (days[i].km ?? 0) + (b-a)
                    continue
                }
                if b == a { continue }
            }
            skipped += 1
            days[i].incomplete = true
            if let j = indices[cal.startOfDay(for: prior.at)] { days[j].incomplete = true }
        }
        for segment in journey.intervals where segment.excluded && segment.end.at >= first {
            for i in days.indices where days[i].id <= segment.end.at &&
                cal.date(byAdding: .day, value: 1, to: days[i].id)! > segment.start.at {
                days[i].excluded = true
            }
        }
        rows = days
        self.skipped = skipped
    }
}

#if !USAGE_TESTS
import SwiftUI
import Charts

struct UsageInsights: View {
    let journey: Journey
    let panel: DrivePanel
    @Binding var days: Int
    let setup: (Double) -> Void
    @Environment(\.colorScheme) private var scheme

    private var accent: Color {
        scheme == .dark ? Color(red: 0.6, green: 0.84, blue: 1) : Color(red: 0, green: 0.37, blue: 0.79)
    }
    private func km(_ value: Double?) -> String {
        guard let value else { return "—" }
        if value > 0 && value < 0.1 { return "<0.1 km" }
        return value.formatted(.number.precision(.fractionLength(0...1))) + " km"
    }

    var body: some View {
        let s = UsageSummary(journey, days: days)
        VStack(alignment: .leading, spacing: 16) {
            if panel != .trailing {
                Picker("观察天数", selection: $days) {
                    Text("近 7 天").tag(7)
                    Text("近 30 天").tag(30)
                }.pickerStyle(.segmented)
                overview(s).usageSurface()
            }
            if panel != .leading {
                reference(s).usageSurface()
                recent(s).usageSurface()
            }
        }
        .font(.system(.body, design: .rounded)).monospacedDigit()
        .foregroundStyle(.primary).tint(accent)
    }

    private func overview(_ s: UsageSummary) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("已观察行驶里程").font(.headline)
            Text(km(s.km)).font(.system(size: 35, weight: .semibold, design: .rounded))
                .foregroundStyle(accent).lineLimit(1).minimumScaleFactor(0.65)
            HStack {
                Text("有车况 \(s.observedDays) 天")
                Spacer()
                Text("有效覆盖 \(s.coveredDays) 天")
            }.font(.subheadline)
            if s.coveredDays > 0 {
                chart(s)
                Text("横轴为北京时间日期。灰点表示观察到里程未变，空白表示没有可比读数。")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text(s.observedDays == 0 ? "近 \(days) 天暂无车况。保存电量后可在这里查看变化。" :
                        "还没有同一天内相隔不超过 10 分钟的有效里程读数。")
                    .foregroundStyle(.secondary).font(.subheadline)
            }
            Divider()
            Text("同日相邻读数间隔不超过 10 分钟、总里程可比，才算有效覆盖。只统计观察到的部分，可能低于全天实际里程。")
                .font(.caption).foregroundStyle(.secondary)
            if s.skipped > 0 {
                Text("\(s.skipped) 段跨日、缺测或异常读数未计入。")
                    .font(.caption.weight(.medium))
            }
        }
    }

    private func chart(_ s: UsageSummary) -> some View {
        let last = s.rows.count - 1
        let ticks = [0, last / 3, 2 * last / 3, last]
        return Chart {
            ForEach(s.rows.indices, id: \.self) { i in
                if let distance = s.rows[i].km {
                    if distance > 0 {
                        BarMark(x: .value("日期", i), y: .value("公里", distance),
                                width: .fixed(last == 6 ? 14 : 4))
                            .foregroundStyle(accent).cornerRadius(3)
                            .accessibilityLabel(s.rows[i].label).accessibilityValue(km(distance))
                    } else {
                        PointMark(x: .value("日期", i), y: .value("公里", 0.0))
                            .foregroundStyle(.secondary).symbolSize(14)
                            .accessibilityLabel(s.rows[i].label).accessibilityValue("观测里程未变")
                    }
                }
            }
        }
        .chartXScale(domain: 0...last, range: .plotDimension(startPadding: 16, endPadding: 16))
        .chartYScale(domain: 0.0...max(1, (s.rows.compactMap(\.km).max() ?? 0) * 1.1))
        .chartXAxis {
            AxisMarks(values: ticks) { value in
                AxisValueLabel {
                    if let i = value.as(Int.self), s.rows.indices.contains(i) { Text(s.rows[i].label) }
                }
            }
        }
        .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) }
        .frame(height: 165)
    }

    private func reference(_ s: UsageSummary) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("出行日里程中位数").font(.headline)
            Text(km(s.median)).font(.title.bold())
            Text("近 \(days) 天有 \(s.drivingDays.count) 天记录到行驶。未行驶或缺少读数的日期不参与中位数。")
                .font(.caption).foregroundStyle(.secondary)
            if let value = s.typical {
                Button { setup(value) } label: {
                    Text("用 \(km(value)) 试算出行").frame(maxWidth: .infinity).padding(.vertical, 4)
                }.buttonStyle(.bordered)
                Text("参考值取 \(s.referenceDays.count) 个出行日的中位数，按整日总里程带入。")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text("可供参考 \(s.referenceDays.count) / 5 天").font(.subheadline.weight(.medium))
            }
            Text("试算参考排除今天、已知里程有缺口或手动排除过区间的日期，至少需要 5 个出行日。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func recent(_ s: UsageSummary) -> some View {
        let entries = s.rows.reversed().filter { $0.reports > 0 }.prefix(7)
        return VStack(alignment: .leading, spacing: 12) {
            Text("最近有车况的日期").font(.headline)
            if entries.isEmpty { Text("暂无记录").foregroundStyle(.secondary) }
            ForEach(entries) { day in
                Divider()
                HStack {
                    Text(day.label)
                    Text("\(day.reports) 条记录").foregroundStyle(.secondary).font(.caption)
                    Spacer()
                    Text(day.km == nil ? "无可比里程" : km(day.km)).font(.subheadline.weight(.medium))
                }.lineLimit(1).minimumScaleFactor(0.75)
            }
        }
    }
}

private extension View {
    func usageSurface() -> some View {
        padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 23, style: .continuous))
    }
}
#endif
