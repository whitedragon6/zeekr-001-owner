import SwiftUI

struct ArrivalArchive: Codable, Equatable {
    struct Plan: Codable, Equatable, Identifiable {
        let id: UUID
        let started: Date
        let start: CarReading
        let targetKM: Double
        let predicted: Double
        let reserve: Double
        var end: CarReading?
        var errorPoints: Double? { end.map { $0.soc - predicted } }
        var travelled: Double? {
            guard let a = start.odometer, let b = end?.odometer else { return nil }
            return b - a
        }
        var tolerance: Double { min(3, max(1, targetKM * 0.02)) }
    }

    private(set) var pending: Plan?
    private(set) var confirmed: [Plan] = []
    private(set) var pause: String?
    init() {}

    static func blocked(_ start: CarReading?, estimate: RouteEstimate, now: Date) -> String? {
        guard let start, let odo = start.odometer, (0...9_999_999).contains(odo),
              let range = start.range, (0...3000).contains(range), (0...100).contains(start.soc),
              start.at <= start.checked, start.checked <= now, (0...600).contains(now.timeIntervalSince(start.at))
        else { return "需要 10 分钟内记录的电量、表显续航和总里程。" }
        guard estimate.distance >= 20 else { return "全程至少 20 km 才适合复盘。" }
        guard let predicted = estimate.arrival else { return "有可用的个人续航估算后即可开始。" }
        guard !estimate.needsCharge, predicted >= 0 else { return "请选择能保留目标电量、途中不用补电的计划。" }
        return nil
    }

    @discardableResult
    mutating func begin(_ journey: Journey, km: Double, round: Bool, reserve: Double, rate: Double?, now: Date = Date()) -> Bool {
        guard pending == nil, let start = journey.points.last else { return false }
        let estimate = RouteEstimate(km: km, round: round, soc: start.soc, rate: rate, reserve: reserve)
        guard Self.blocked(start, estimate: estimate, now: now) == nil, let predicted = estimate.arrival else { return false }
        pending = Plan(id: UUID(), started: now, start: start, targetKM: estimate.distance, predicted: predicted, reserve: reserve)
        pause = nil
        return true
    }

    mutating func update(_ journey: Journey) { update(journey, now: Date()) }

    mutating func update(_ journey: Journey, now: Date) {
        guard var plan = pending else { return }
        plan.end = nil
        pause = nil
        defer { pending = plan }
        guard (0...43_200).contains(now.timeIntervalSince(plan.started)) else {
            pause = "计划已超过 12 小时。"; return
        }
        let start = plan.start
        guard let index = journey.points.firstIndex(where: { $0.at == start.at }),
              journey.points[index].soc == start.soc, journey.points[index].odometer == start.odometer,
              let base = start.odometer else { pause = "缺少与出发时一致的起点记录。"; return }

        // Validate every observation, including stationary ones. Never jump over
        // a charging event or a data gap to find a better endpoint further on.
        var previous = start
        var lastMove: CarReading?
        for point in journey.points.dropFirst(index + 1) {
            let seconds = point.at.timeIntervalSince(previous.at)
            guard let a = previous.odometer, let b = point.odometer, (a...9_999_999).contains(b),
                  seconds > 0, seconds <= 600, b - a <= 180 * seconds / 3600,
                  point.at <= point.checked, point.checked <= now, (0...100).contains(point.soc)
            else { pause = "车况有断档或里程不连续。"; return }
            guard point.soc <= previous.soc else { pause = "途中电量有回升，无法确认是否补电。"; return }
            guard b - base <= plan.targetKM + plan.tolerance else { pause = "实际里程已超过计划范围。"; return }
            if b > a {
                guard point.at >= plan.started,
                      point.at.timeIntervalSince(lastMove?.at ?? start.at) <= 600
                else { pause = "行程中断，无法确定这段计划的终点。"; return }
                lastMove = point
            }
            previous = point
        }
        guard let end = lastMove, let odometer = end.odometer else { return }
        guard !journey.intervals.contains(where: { $0.excluded && $0.start.at < end.at && $0.end.at > start.at })
        else { pause = "对应行程已从续航样本中排除。"; return }
        let distance = odometer - base
        guard distance >= 20, abs(distance - plan.targetKM) <= plan.tolerance else { return }
        let drop = start.soc - end.soc
        guard drop >= 10 - 1e-8, (0.5...15).contains(distance / drop)
        else { pause = "需下降至少 10 个百分点，且里程与降幅相符。"; return }
        // A mileage match is only a proposal. Ignore trailing parked drain.
        plan.end = end
    }

    @discardableResult
    mutating func confirm(_ expected: Plan, journey: Journey, now: Date = Date()) -> Bool {
        update(journey, now: now)
        guard let plan = pending, expected == plan, plan.end != nil, pause == nil else { return false }
        confirmed = [plan] + confirmed.prefix(4)
        cancel()
        return true
    }

    mutating func cancel() { pending = nil; pause = nil }
    mutating func undo(_ id: UUID) { confirmed.removeAll { $0.id == id } }
}

struct ArrivalReview: View {
    let journey: Journey
    let km: Double
    let round: Bool
    let reserve: Double
    let rate: Double?
    @Binding var archive: ArrivalArchive

    @Environment(\.colorScheme) private var scheme
    @State private var checking: ArrivalArchive.Plan?
    @State private var showHistory = false
    private var accent: Color {
        scheme == .dark ? Color(red: 0.6, green: 0.84, blue: 1) : Color(red: 0.02, green: 0.34, blue: 0.72)
    }

    private func n(_ x: Double) -> String {
        x.formatted(.number.grouping(.never).precision(.fractionLength(0...1)))
    }

    private func change(_ operation: (inout ArrivalArchive) -> Void) {
        var copy = archive
        operation(&copy)
        if copy != archive { archive = copy }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Divider()
            Label("抵达复盘", systemImage: "flag.checkered").font(.headline)
            TimelineView(.periodic(from: .now, by: 60)) { tick in
                if let plan = archive.pending {
                    pending(plan, now: tick.date)
                } else {
                    start(tick.date)
                }
            }
            if !archive.confirmed.isEmpty {
                DisclosureGroup("已确认 · 最近 \(archive.confirmed.count) 次", isExpanded: $showHistory) {
                    ForEach(archive.confirmed) { item in
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text(item.started.formatted(.dateTime.month().day().hour().minute()))
                                Spacer()
                                Button("撤销确认", role: .destructive) { change { $0.undo(item.id) } }
                                    .font(.caption).frame(minHeight: 38)
                            }
                            summary(item)
                        }.padding(.bottom, 8)
                    }
                }.font(.subheadline)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .font(.system(.subheadline, design: .rounded)).monospacedDigit().tint(accent)
        .confirmationDialog("这条记录是实际到达时的车况，途中没有补电吗？", isPresented: Binding(
            get: { checking != nil }, set: { if !$0 { checking = nil } }
        ), titleVisibility: .visible, presenting: checking) { plan in
            Button("确认到达且未补电") { change { _ = $0.confirm(plan, journey: journey) } }
            Button("返回", role: .cancel) {}
        } message: { plan in
            if let at = plan.end?.at { Text("请核对记录时间 " + at.formatted(date: .abbreviated, time: .shortened)) }
        }
    }

    private func start(_ now: Date) -> some View {
        let car = journey.points.last
        let estimate = RouteEstimate(km: km, round: round, soc: car?.soc, rate: rate, reserve: reserve)
        let reason = ArrivalArchive.blocked(car, estimate: estimate, now: now)
        return VStack(alignment: .leading, spacing: 8) {
            Text(reason ?? "出发时保存预测。里程接近计划后，请核对是否已抵达。")
                .font(.footnote).foregroundStyle(.secondary)
            Button {
                change { _ = $0.begin(journey, km: km, round: round, reserve: reserve, rate: rate) }
            } label: {
                Text("用本次计划复盘").frame(maxWidth: .infinity, minHeight: 32)
            }.arrivalButton().disabled(reason != nil)
        }
    }

    @ViewBuilder private func pending(_ plan: ArrivalArchive.Plan, now: Date) -> some View {
        let expired = now.timeIntervalSince(plan.started) > 43_200
        VStack(alignment: .leading, spacing: 10) {
            Text("计划 \(n(plan.targetKM)) km · 出发 \(n(plan.start.soc))% · 预留 \(n(plan.reserve))%")
                .font(.footnote).foregroundStyle(.secondary)
            if expired || archive.pause != nil {
                Text((expired ? "计划已超过 12 小时。" : archive.pause ?? "") + "暂不估算偏差。")
            } else if let end = plan.end {
                Text("里程接近计划 · 待核对 " + end.at.formatted(.dateTime.hour().minute())).font(.caption).foregroundStyle(accent)
                summary(plan)
                Button("核对到达记录") { checking = plan }.arrivalButton()
            } else {
                Text("预计抵达 \(n(plan.predicted))% · 等待连续行驶记录")
            }
            Button("不计这次", role: .destructive) { change { $0.cancel() } }.frame(minHeight: 36)
        }
    }

    private func summary(_ plan: ArrivalArchive.Plan) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            if let actual = plan.end, let km = plan.travelled, let delta = plan.errorPoints {
                Text("行驶 \(n(km)) km · 预计 \(n(plan.predicted))% · 记录 \(n(actual.soc))%")
                Text(abs(delta) < 0.05 ? "与预计电量一致" : "记录比预计\(delta > 0 ? "多" : "少") \(n(abs(delta))) 个百分点")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(accent)
            }
        }
    }
}

private extension View {
    @ViewBuilder func arrivalButton() -> some View {
        if #available(iOS 26.0, *) { self.buttonStyle(.glass) }
        else { self.buttonStyle(.bordered) }
    }
}
