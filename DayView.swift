import SwiftUI
import Charts

struct MonthlyDays: View {
    let month: EnergyMonth
    @Environment(\.colorScheme) private var scheme
    @State private var measure: Measure = .distance
    @State private var selection: Int?

    private enum Measure: String, CaseIterable {
        case distance = "里程", time = "时长", moving = "动态", stationary = "静态"

        var title: String {
            switch self {
            case .distance: "行驶里程"
            case .time: "用车时长"
            case .moving: "动态耗电"
            case .stationary: "静态耗电"
            }
        }
        var unit: String {
            switch self {
            case .distance: "km"
            case .time: "分钟"
            case .moving, .stationary: "kWh"
            }
        }
        func value(_ row: ReportDay?) -> Double? {
            switch self {
            case .distance: row?.km
            case .time: row?.minutes
            case .moving: row?.moving
            case .stationary: row?.stationary
            }
        }
    }

    private var blue: Color {
        scheme == .dark ? Color(red: 0.5, green: 0.84, blue: 1) : Color(red: 0, green: 0.34, blue: 0.73)
    }
    private var dayCount: Int {
        let calendar = Calendar(identifier: .gregorian)
        guard let y = Int(month.month.prefix(4)), let m = Int(month.month.suffix(2)),
              let date = calendar.date(from: DateComponents(year: y, month: m, day: 1)) else { return 31 }
        return calendar.range(of: .day, in: .month, for: date)?.count ?? 31
    }

    var body: some View {
        Group {
            if let daily = month.detail?.daily, !daily.isEmpty {
                let count = dayCount
                let rows = Dictionary(daily.filter { (1...count).contains($0.day) }.map { ($0.day, $0) },
                                      uniquingKeysWith: { _, last in last })
                if !rows.isEmpty {
                    let farthest = (1...count).compactMap { day in
                        rows[day]?.km.map { (day: day, km: $0) }
                    }.max { $0.km < $1.km }?.day
                    let picked = selection ?? farthest ?? rows.keys.max() ?? 1
                    VStack(alignment: .leading, spacing: 10) {
                        Divider()
                        HStack {
                            Label("逐日记录", systemImage: "chart.bar").font(.subheadline.weight(.semibold))
                            Spacer(minLength: 4)
                            Text("\(Int(month.month.suffix(2)) ?? 0)月\(picked)日")
                                .font(.subheadline.weight(.semibold)).foregroundStyle(blue)
                        }
                        Picker("逐日指标", selection: $measure) {
                            ForEach(Measure.allCases, id: \.self) { item in
                                Text(item.rawValue).tag(item)
                            }
                        }.pickerStyle(.segmented)
                        plot(rows, count: count, picked: picked)
                        HStack {
                            reading(.distance, rows[picked])
                            reading(.time, rows[picked])
                        }
                        HStack {
                            reading(.moving, rows[picked])
                            reading(.stationary, rows[picked])
                        }
                        if let total=rows[picked]?.total {
                            Text("当日总电耗 \(total.formatted()) kWh，未拆分动态和静态。")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Text("圆点表示 0，空缺表示无记录。每日数值经舍入后，加总可能与月报略有差异。")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    .monospacedDigit()
                }
            }
        }.onChange(of: month.month) { _, _ in selection = nil }
    }

    private func plot(_ rows: [Int: ReportDay], count: Int, picked: Int) -> some View {
        let values = rows.values.compactMap { measure.value($0) }
        let upper = max(values.max() ?? 0, 0.001)
        let target = Binding<Double?>(get: { Double(picked) }, set: { x in
            if let x, x.isFinite { selection = min(count, max(1, Int(x.rounded()))) }
        })
        return VStack(spacing: 5) {
            Chart {
                RuleMark(x: .value("日期", Double(picked))).foregroundStyle(blue.opacity(0.24))
                    .lineStyle(StrokeStyle(lineWidth: 3))
                ForEach(1...count, id: \.self) { day in
                    if let v = measure.value(rows[day]) {
                        if v == 0 {
                            PointMark(x: .value("日期", Double(day)), y: .value(measure.title, 0.0))
                                .symbolSize(13).foregroundStyle(blue.opacity(day == picked ? 1 : 0.55))
                        } else {
                            BarMark(xStart: .value("起点", Double(day) - 0.34),
                                    xEnd: .value("终点", Double(day) + 0.34),
                                    y: .value(measure.title, v))
                                .cornerRadius(2).foregroundStyle(blue.opacity(day == picked ? 1 : 0.43))
                                .accessibilityLabel("\(day)日" + measure.title)
                                .accessibilityValue(v.formatted() + " " + measure.unit)
                        }
                    }
                }
            }
            .chartXScale(domain: 0.5...(Double(count) + 0.5))
            .chartYScale(domain: 0.0...upper, range: .plotDimension(startPadding: 4, endPadding: 4))
            .chartXAxis(.hidden).chartYAxis(.hidden)
            .chartXSelection(value: target)
            .frame(height: 88)
            .overlay {
                if values.isEmpty {
                    Text("本月缺少" + measure.title + "记录").font(.caption).foregroundStyle(.secondary)
                        .allowsHitTesting(false)
                }
            }
            HStack {
                Text("1日")
                Spacer()
                Text("轻点或滑动选日")
                Spacer()
                Text("\(count)日")
            }.font(.caption2).foregroundStyle(.secondary)
        }
    }

    private func reading(_ item: Measure, _ row: ReportDay?) -> some View {
        let value = item.value(row)
        return VStack(alignment: .leading, spacing: 3) {
            Text(item.title).font(.caption).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value?.formatted(.number.precision(.fractionLength(0...3))) ?? "—")
                    .font(.system(.headline, design: .rounded)).foregroundStyle(item == measure ? blue : Color.primary)
                if value != nil { Text(item.unit).font(.caption).foregroundStyle(.secondary) }
            }.lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
