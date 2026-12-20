import Foundation

// Journey resolves duplicate car timestamps using the latest checked snapshot.
struct RestStudy {
    struct Span: Identifiable {
        let first: CarReading
        let last: CarReading
        let samples: Int
        var id: Date { first.at }
        var duration: TimeInterval { last.at.timeIntervalSince(first.at) }
        var change: Double { last.soc - first.soc }
        func netKWh(capacity: Double) -> Double { change * capacity / 100 }
    }

    private(set) var events = [Span]()
    private(set) var coverage = Array(repeating: 0.0, count: 30)
    private(set) var stableCount = 0
    private(set) var baselineDays = 0
    private(set) var typicalDrop: Double?
    var observed: TimeInterval { coverage.reduce(0, +) }

    init(_ journey: Journey, now: Date = Date()) {
        let lower = now.addingTimeInterval(-30 * 86400)
        var run = [CarReading]()
        var peakKM = 0.0
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        var longStops = [Date: Span]()

        func finish() {
            defer { run.removeAll(keepingCapacity: true) }
            guard run.count >= 3, let first = run.first, let last = run.last else { return }
            let segment = Span(first: first, last: last, samples: run.count)
            guard segment.duration >= 300 else { return }
            stableCount += 1
            var high = first.soc, low = first.soc, fall = 0.0, rise = 0.0
            var upSteps = 0, downSteps = 0
            for (a,b) in zip(run,run.dropFirst()) {
                fall = max(fall, high - b.soc)
                rise = max(rise, b.soc - low)
                high = max(high, b.soc)
                low = min(low, b.soc)
                if b.soc - a.soc >= 0.1 - 1e-8 { upSteps += 1 }
                if a.soc - b.soc >= 0.1 - 1e-8 { downSteps += 1 }
            }
            // Require a sustained change, never a lone endpoint spike.
            let beforeEnd = run[run.count - 2].soc
            let gain = segment.change >= 5 && fall <= 1 && upSteps >= 2 &&
                beforeEnd >= first.soc + 1 && run[1].soc <= last.soc - 1
            let loss = segment.duration >= 3600 && segment.change <= -2 && rise <= 0.5 &&
                downSteps >= 2 && beforeEnd <= first.soc - 0.5 && run[1].soc >= last.soc + 0.5
            if gain || loss { events.append(segment) }

            // Include flat periods to avoid selecting only days with observable losses.
            if segment.duration >= 4 * 3600, rise <= 0.5, segment.change <= 0,
               abs(first.soc - run[1].soc) <= 1, abs(last.soc - beforeEnd) <= 1,
               segment.change > -2 || loss {
                let day = calendar.startOfDay(for: first.at)
                if segment.duration > (longStops[day]?.duration ?? 0) { longStops[day] = segment }
            }
        }

        for point in journey.points {
            guard point.at >= lower, point.at <= now, point.checked >= point.at, point.checked <= now,
                  (0...100).contains(point.soc), let km = point.odometer, (peakKM...9_999_999).contains(km)
            else { finish(); continue }
            peakKM = km
            if let prev = run.last, let old = prev.odometer {
                let delta = point.at.timeIntervalSince(prev.at)
                let joined = delta > 0 && delta <= 600 && km - old <= 180 * delta / 3600
                if joined {
                    // Coverage counts valid adjacent pairs, moving or stationary. Split at day boundaries.
                    let start = prev.at.timeIntervalSince(lower)
                    let index = min(29, Int(start / 86400))
                    let firstPart = min(delta, Double(index + 1)*86400 - start)
                    coverage[index] += firstPart
                    if index < 29 { coverage[index + 1] += delta - firstPart }
                }
                if !joined || km != old { finish() }
            }
            run.append(point)
        }
        finish()
        events.reverse()
        baselineDays = longStops.count
        if baselineDays >= 5 {
            let rates = longStops.values.map { -$0.change * 3600 / $0.duration }.sorted()
            typicalDrop = (rates[(rates.count-1)/2] + rates[rates.count/2]) / 2
        }
    }
}

import SwiftUI

struct RestInsights: View {
    let journey: Journey
    let panel: DrivePanel
    let capacity: Double
    let capacityText: String
    @Environment(\.colorScheme) private var scheme
    @State private var all = false

    private var ice: Color { scheme == .dark ? Color(red: 0.6, green: 214/255, blue: 1) : Color(red: 0, green: 0.32, blue: 0.6) }
    private var positive: Color { scheme == .dark ? Color(red: 127/255, green: 244/255, blue: 222/255) : Color(red: 0, green: 0.39, blue: 0.33) }
    private static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 8 * 3600)
        f.dateFormat = "MM.dd HH:mm"
        return f
    }()
    private func duration(_ seconds: Double) -> String {
        let mins = Int(seconds / 60)
        if mins == 0 && seconds > 0 { return "不足 1 分钟" }
        if mins < 60 { return "\(mins) 分钟" }
        return "\(mins/60) 小时" + (mins%60 == 0 ? "" : " \(mins%60) 分")
    }
    private func value(_ n: Double) -> String {
        n.formatted(.number.precision(.fractionLength(0...2)))
    }

    var body: some View {
        let study = RestStudy(journey)
        VStack(alignment: .leading, spacing: 20) {
            if panel != .trailing { summary(study) }
            if panel != .leading { details(study) }
        }
        .font(.system(.body, design: .rounded)).monospacedDigit()
        .foregroundStyle(Color.primary).tint(ice)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func summary(_ study: RestStudy) -> some View {
        let gains = study.events.filter { $0.change > 0 }.count
        let fraction = study.observed / (30 * 86400)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("近 30 天 · 车况覆盖").font(.subheadline.weight(.medium))
                Spacer()
                if study.observed > 0 {
                    Text(fraction < 0.001 ? "<0.1%" : fraction.formatted(.percent.precision(.fractionLength(1))))
                        .foregroundStyle(ice).font(.headline)
                }
            }
            if study.observed > 0 {
                Text(duration(study.observed)).font(.system(.title2, design: .rounded, weight: .semibold))
                HStack(alignment: .bottom, spacing: 3) {
                    ForEach(study.coverage.indices, id: \.self) { i in
                        GeometryReader { g in
                            let span = study.coverage[i]
                            Capsule().fill(Color.primary.opacity(0.08)).overlay(alignment: .bottom) {
                                Capsule().fill(ice.gradient).frame(height: span > 0 ? max(2,g.size.height * span/86400) : 0)
                            }
                        }
                    }
                }
                .frame(height: 58)
                .accessibilityLabel("每柱代表 24 小时内的车况覆盖时长")
                HStack { Text("30 天前"); Spacer(); Text("每柱 24 小时"); Spacer(); Text("现在") }
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Label("等待连续车况", systemImage: "clock.badge.questionmark").font(.title3.weight(.semibold))
                Text("停车后可保存读数。相邻车况间隔在 10 分钟以内，且都有总里程，才能比较。")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
        if study.stableCount > 0 {
            HStack(spacing: 16) {
                metric("疑似补电", gains, positive)
                metric("静置掉电", study.events.count - gains, ice)
            }
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                Text("个人长停参考").font(.headline)
                if let drop = study.typicalDrop {
                    Text(drop == 0 ? "典型长停时段表显电量未下降" :
                         "每小时降幅" + (drop < 0.01 ? "不足 0.01" : "约 " + value(drop)) + " 个百分点")
                    Text("取 \(study.baselineDays) 天各自最长的合格片段，按小时降幅取中位数，包含表显未变的时段。")
                        .font(.footnote).foregroundStyle(.secondary)
                } else {
                    Text("已积累 \(study.baselineDays)/5 天。每天至少一段连续 4 小时的稳定记录，才计入参考。")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func metric(_ title: String, _ count: Int, _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.subheadline).foregroundStyle(.secondary)
            Text("\(count) 段").font(.title2.weight(.semibold)).foregroundStyle(count > 0 ? tint : Color.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func details(_ study: RestStudy) -> some View {
        HStack {
            Text("电量变化").font(.headline)
            Spacer()
            Text("北京时间").font(.caption).foregroundStyle(.secondary)
        }
        if study.events.isEmpty {
            Text(study.stableCount == 0 ? "暂无可比较的停放片段" : "已观察 \(study.stableCount) 段里程不变的记录，尚无明确变化。")
                .foregroundStyle(.secondary).font(.subheadline)
        } else {
            LazyVStack(alignment: .leading, spacing: 12) {
                ForEach(study.events.prefix(all ? study.events.count : 5)) { event in
                    let gain = event.change > 0
                    let sign = gain ? "+" : "−"
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(gain ? "疑似补电" : "静置掉电").font(.subheadline.weight(.medium)).foregroundStyle(Color.primary)
                            Spacer()
                            Text("≈ " + sign + value(abs(event.netKWh(capacity: capacity))) + " kWh").foregroundStyle(gain ? positive : ice).font(.headline)
                        }
                        Text(Self.stamp.string(from: event.first.at) + " – " + Self.stamp.string(from: event.last.at))
                        Text(value(event.first.soc) + "% → " + value(event.last.soc) + "% · " + duration(event.duration) + " · \(event.samples) 条")
                    }.font(.footnote).foregroundStyle(.secondary)
                    Divider()
                }
            }
            if study.events.count > 5 { Button(all ? "收起" : "查看全部 \(study.events.count) 段") { all.toggle() } }
        }
        Text("按标称 \(capacityText) kWh 估算电池净变化。未获取插枪或充电量，时长仅指观察区间。")
            .font(.footnote).foregroundStyle(.secondary)
        DisclosureGroup("如何判断") {
            Text("覆盖率按可比较的相邻车况时长计算，含行驶和停放。间隔超过 10 分钟、里程缺失或回退均断开。总里程不变且至少 3 条记录时，观察满 5 分钟、上升至少 5 个百分点才标为疑似补电。观察满 1 小时、下降至少 2 个百分点才标为静置掉电。单次跳变和明显反向波动不计入。温度和车辆用电都会影响读数。")
                .font(.footnote).foregroundStyle(.secondary).padding(.top, 5)
        }.font(.subheadline)
    }
}
