import SwiftUI
import Charts

struct HistoryPane: View {
    let journey: Journey
    @Binding var picked: Date?
    let panel: DrivePanel
    let toggle: (String) -> Void

    @State private var showPoints = false
    @Environment(\.colorScheme) private var scheme
    private var mint:Color { scheme == .dark ? Color(red:0.47,green:0.85,blue:1) : Color(red:0,green:0.37,blue:0.79) }
    private let quiet = Color.secondary
    private static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy.MM.dd HH:mm"
        return f
    }()

    private func time(_ at: Date) -> String { Self.stamp.string(from: at) }
    private func number(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "—" }
        return value.formatted(.number.precision(.fractionLength(0...2)))
    }

    private func nearest(_ date: Date?) -> CarReading? {
        let points = journey.points
        guard let date else { return points.last }
        var lo = 0, hi = points.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if points[mid].at < date { lo = mid + 1 } else { hi = mid }
        }
        guard lo > 0 else { return points.first }
        guard lo < points.count else { return points.last }
        return date.timeIntervalSince(points[lo-1].at) <= points[lo].at.timeIntervalSince(date)
            ? points[lo-1] : points[lo]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            if panel != .trailing {
                VStack(alignment:.leading,spacing:15) {
                    Label("电量走势",systemImage:"chart.xyaxis.line").font(.headline)
                    overview
                }.historySurface()
            }
            if panel != .leading{
                if panel == .trailing {Text("观察记录").font(.title2.bold())}
                records.historySurface()
            }
        }
        .font(.system(.body, design: .rounded)).monospacedDigit()
        .foregroundStyle(.primary).tint(mint)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var overview: some View {
        if let selected = nearest(picked), let first = journey.points.first, let last = journey.points.last {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(time(selected.at)).font(.subheadline.weight(.medium))
                    Spacer()
                    Button("最新") { picked = nil }
                        .foregroundStyle(mint).font(.subheadline).disabled(picked == nil)
                }
                HStack(alignment: .firstTextBaseline) {
                    Text(number(selected.soc) + "%").font(.system(size: 38, weight: .semibold, design: .rounded))
                        .foregroundStyle(mint)
                    Spacer()
                    metric("续航 km", selected.range)
                    Spacer()
                    metric("总里程 km", selected.odometer)
                }
                .lineLimit(1).minimumScaleFactor(0.65)
                graph(selected, first, last)
                HStack {
                    Text(time(first.at))
                    Spacer()
                    Text(first.at == last.at ? "仅一个观测点" : time(last.at))
                }
                .font(.caption2).foregroundStyle(quiet).lineLimit(1).minimumScaleFactor(0.75)

            }
        } else {
            Label("暂无车况记录", systemImage: "chart.xyaxis.line")
            Text("首次保存车况后显示电量、续航和总里程。").font(.subheadline).foregroundStyle(quiet)
        }
    }

    private func metric(_ label: String, _ value: Double?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption).foregroundStyle(quiet)
            Text(number(value)).font(.system(.headline, design: .rounded))
        }
    }

    private func graph(_ selected: CarReading, _ first: CarReading, _ last: CarReading) -> some View {
        let points = journey.points
        var group = 0
        let runs = points.indices.map { i -> Int in
            if i > 0 && points[i].at.timeIntervalSince(points[i-1].at) > 600 { group += 1 }
            return group
        }
        let lo=max(0, floor((points.map(\.soc).min() ?? 0)/5)*5-5)
        let hi=min(100,ceil((points.map(\.soc).max() ?? 100)/5)*5+5)
        let padding: TimeInterval = first.at == last.at ? 60 : 0
        return Chart {
            ForEach(points.indices, id: \.self) { i in
                AreaMark(x:.value("时间",points[i].at), yStart:.value("下界",lo), yEnd:.value("电量",points[i].soc),series:.value("区间",runs[i]))
                    .foregroundStyle(LinearGradient(colors:[mint.opacity(0.24),mint.opacity(0.01)],startPoint:.top,endPoint:.bottom))
                LineMark(x: .value("记录时间", points[i].at), y: .value("电量", points[i].soc),
                         series: .value("区间", runs[i]))
                    .lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                    .foregroundStyle(mint)
                    .symbol(.circle).symbolSize(points.count < 14 ? 22 : 0)
            }
            RuleMark(x: .value("选中时间", selected.at))
                .foregroundStyle(mint.opacity(0.55))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 4]))
            PointMark(x: .value("选中时间", selected.at), y: .value("选中电量", selected.soc))
                .symbolSize(115).foregroundStyle(mint.opacity(0.25))
            PointMark(x: .value("选中时间", selected.at), y: .value("选中电量", selected.soc))
                .symbolSize(42).foregroundStyle(.white)
        }
        .chartXScale(domain: first.at.addingTimeInterval(-padding)...last.at.addingTimeInterval(padding))
        .chartYScale(domain: lo...hi)
        .chartXAxis(.hidden)
        .chartYAxis {
            AxisMarks(position: .leading, values: [lo,(lo+hi)/2,hi]) { value in
                AxisGridLine().foregroundStyle(.primary.opacity(0.12))
                AxisValueLabel { Text(number(value.as(Double.self)) + "%").foregroundStyle(quiet) }
            }
        }
        .chartXSelection(value: Binding<Date?>(get: { picked }, set: { date in
            if let date { picked = nearest(date)?.at }
        }))
        .frame(height: panel == .compact ? 165:205)
    }

    private var records: some View {
        let selection = nearest(picked)?.at
        return VStack(alignment: .leading, spacing: 16) {
            if selection != nil {
                HStack {
                    metric("观测里程 km", journey.points.count < 2 ? nil : journey.observedKM)
                    Spacer()
                    metric("计入估算 km", journey.eligibleKM)
                    Spacer()
                    metric("每 1% 行驶 km", journey.suggestedRate)
                }
                Text("已纳入个人续航 \(journey.eligibleCount) 段")
                    .font(.caption).foregroundStyle(quiet)
            }
            if !journey.points.isEmpty {
                Picker("记录类型", selection: Binding(get:{showPoints || journey.intervals.isEmpty},set:{showPoints=$0})) {
                    Text("里程区间 \(journey.intervals.count)").tag(false)
                    Text("单点记录 \(journey.points.count)").tag(true)
                }.pickerStyle(.segmented)
                LazyVStack(alignment: .leading, spacing: 0) {
                    if showPoints || journey.intervals.isEmpty {
                        ForEach(journey.points.reversed(), id: \.at) { row in
                            Button { picked = row.at } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack {
                                        Text(time(row.at))
                                        Spacer()
                                        Text(number(row.soc) + "%").bold()
                                    }
                                    Text("续航 \(number(row.range)) km   ·   总里程 \(number(row.odometer)) km")
                                        .font(.caption).foregroundStyle(quiet)
                                }
                                .foregroundStyle(row.at == selection ? mint : .primary)
                                .contentShape(Rectangle()).padding(.vertical, 12)
                            }.buttonStyle(.plain)
                            Divider().overlay(.primary.opacity(0.10))
                        }
                    } else if journey.intervals.isEmpty {
                        Text("有相邻车况且总里程增加后，这里会显示行驶区间。")
                            .font(.subheadline).foregroundStyle(quiet)
                    } else {
                        Text("连续行驶至少 20 km 且电量下降至少 10 个百分点才参与估算。途中补过电的区间请手动排除。")
                            .font(.caption).foregroundStyle(quiet).padding(.bottom, 6)
                        ForEach(journey.intervals) { segment in
                            interval(segment, selection: selection)
                            Divider().overlay(.primary.opacity(0.10))
                        }
                    }
                }
            }
        }
    }

    private func interval(_ row: DriveInterval, selection: Date?) -> some View {
        let active = selection.map { row.start.at < $0 && $0 <= row.end.at } ?? false
        return VStack(alignment: .leading, spacing: 6) {
            Button { picked = row.end.at } label: {
                VStack(alignment: .leading, spacing: 6) {
                    Text(time(row.start.at) + " → " + time(row.end.at))
                        .font(.caption).lineLimit(1).minimumScaleFactor(0.72)
                    HStack {
                        Text(number(row.distance) + " km").font(.headline)
                        Spacer()
                        Text(number(row.start.soc) + "% → " + number(row.end.soc) + "%")
                    }
                    Text("总里程 \(number(row.start.odometer)) → \(number(row.end.odometer)) km")
                        .font(.caption).foregroundStyle(quiet)
                }
                .foregroundStyle(active ? mint : .primary).contentShape(Rectangle())
            }.buttonStyle(.plain)
            HStack {
                Text(row.excluded ? "已排除" : row.eligible ? "已计入估算" : "未达采样条件").foregroundStyle(quiet)
                Spacer()
                if row.eligible || row.excluded {
                    Button(row.excluded ? "恢复" : "排除") { toggle(row.id) }
                        .foregroundStyle(mint).frame(minHeight: 36)
                }
            }.font(.subheadline)
        }.padding(.vertical, 12)
    }
}

private extension View {
    func historySurface() -> some View {
        padding(16).frame(maxWidth:.infinity,alignment:.leading)
            .background(Color(uiColor:.secondarySystemGroupedBackground),in:RoundedRectangle(cornerRadius:23,style:.continuous))
    }
}
