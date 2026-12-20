import SwiftUI
import UserNotifications

struct RouteEstimate {
    let distance: Double
    let charge: Double?
    let arrival: Double?
    let goal: Double?
    let shortfall: Double?
    let enRoute: Double

    init(km: Double, round: Bool, soc: Double?, rate: Double?, reserve: Double) {
        distance = (0...9999.9).contains(km) ? km * (round ? 2 : 1) : 0
        charge = soc.flatMap { (0...100).contains($0) ? $0 : nil }
        guard distance > 0, let rate, rate.isFinite, rate > 0, (distance / rate).isFinite,
              (0...100).contains(reserve) else {
            arrival = nil; goal = nil; shortfall = nil; enRoute = 0
            return
        }
        let used = distance / rate
        let target = ceil(used + reserve - 1e-8)
        goal = min(100, target)
        enRoute = max(0, target - 100)
        arrival = charge.map { floor(($0 - used + 1e-8) * 10) / 10 }
        shortfall = charge.map { max(0, ceil(used + reserve - $0 - 1e-8)) }
    }
    func netEnergy(toKeep reserve:Double,capacity:Double)->Double? {
        guard let arrival else {return nil}
        // Arrival is rounded down to 0.1 pp. This is a planning figure, not a charger meter.
        return max(0,reserve-arrival)*capacity/100
    }
    var needsCharge: Bool { enRoute > 0 || (shortfall ?? 0) > 0 }
}

private struct RouteColors {
    let dark: Bool
    var blue: Color { dark ? Color(red: 0.60, green: 0.84, blue: 1) : Color(red: 0.02, green: 0.32, blue: 0.62) }
    var mint: Color { dark ? Color(red: 0.50, green: 0.96, blue: 0.87) : Color(red: 0.00, green: 0.40, blue: 0.31) }
    var amber: Color { dark ? Color(red: 1, green: 0.76, blue: 0.45) : Color(red: 0.61, green: 0.29, blue: 0.02) }
    var muted: Color { Color.primary.opacity(dark ? 0.65 : 0.72) }
}

struct RoutePane: View {
    let panel: DrivePanel
    let soc: Double?
    let rate: Double?
    let basis: String
    @Binding var km: Double
    @Binding var round: Bool
    @Binding var reserve: Double
    let stale: Bool
    let sourceTime:String
    let demo:Bool
    let capacity:Double
    let capacityText:String
    let openStations: () -> Void

    @State private var draft: String?
    @State private var invalidDistance = false
    @FocusState private var editing: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduced
    private var colors: RouteColors { RouteColors(dark: scheme == .dark) }
    private var plan: RouteEstimate { RouteEstimate(km: km, round: round, soc: soc, rate: rate, reserve: reserve) }
    private var motion: Animation? { reduced ? nil : .snappy(duration: 0.23) }

    private func number(_ value: Double) -> String {
        value.formatted(.number.locale(Locale(identifier: "en_US_POSIX")).grouping(.never).precision(.fractionLength(0...1)))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            switch panel {
            case .compact:
                result(plan).routeSurface()
                controls.routeSurface()
                journeyBreakdown
                distanceChoices
            case .leading:
                result(plan).routeSurface()
                journeyBreakdown
            case .trailing:
                Text("行程设置").font(.title2.bold())
                controls.routeSurface()
                distanceChoices
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(Color.primary).tint(colors.blue)
    }

    @ViewBuilder private var journeyBreakdown:some View {
        if let rate, rate>0 {
            VStack(alignment:.leading,spacing:16) {
                Label("里程预算", systemImage:"road.lanes").font(.headline)
                if let soc {
                    let budget=max(0,soc-reserve)*rate
                    let margin=budget-plan.distance
                    VStack(spacing:10) {
                        LabeledContent("预留后可用", value:"\(Int(floor(budget))) km")
                        LabeledContent("计划行驶",value:plan.distance>0 ? number(plan.distance)+" km" : "待设置")
                        Divider()
                        LabeledContent(margin>=0 ? "剩余里程" : "里程缺口",value:"\(Int(abs(floor(margin)))) km")
                            .font(.headline).foregroundStyle(margin>=0 ? colors.mint:colors.amber)
                    }.font(.subheadline)
                }
                HStack {
                    Text("每 1% 电量").font(.caption)
                    Spacer()
                    Text(String(format:"%.2f km",rate)).font(.subheadline.weight(.semibold))
                }.foregroundStyle(colors.muted)
            }.routeSurface()
        }
    }

    private var distanceChoices:some View {
        VStack(alignment:.leading,spacing:14){
            Text("快速试算").font(.headline)
            ForEach([30, 80, 150, 300],id:\.self){miles in
                Button {
                    draft=nil
                    km=Double(miles)
                    editing=false
                }label:{
                    HStack{
                        Image(systemName:km == Double(miles) ? "checkmark.circle.fill":"circle")
                            .foregroundStyle(km == Double(miles) ? colors.blue:Color.secondary.opacity(0.48))
                        Text("\(miles) km").fontWeight(.medium)
                        Spacer()
                        if let rate,rate>0,let soc {
                            let left=soc-(Double(miles)*(round ? 2:1)/rate)
                            Text(left<0 ? "需补能" : left<reserve ? "低于预留 · \(Int(floor(left)))%" : "抵达约 \(Int(floor(left)))%").font(.subheadline)
                                .foregroundStyle(left < reserve ? colors.amber:colors.mint)
                        }
                    }.frame(minHeight:32).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }.routeSurface()
    }

    private func stat(_ name: String, _ value: Double?, _ unit: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(name).font(.subheadline.weight(.medium)).foregroundStyle(colors.muted)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value.map(number) ?? "—")
                    .font(.system(size: panel == .compact ? 43 : 48, weight: .semibold, design: .rounded))
                    .tracking(-1.4).monospacedDigit().contentTransition(.numericText(value: value ?? 0))
                Text(unit).font(.system(size: unit.count > 2 ? 13 : 18, weight: .medium, design: .rounded))
                    .layoutPriority(1)
            }.foregroundStyle(color)
        }
        .lineLimit(1).minimumScaleFactor(0.54)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func result(_ p: RouteEstimate) -> some View {
        let idle = p.distance == 0
        let deficit = (p.arrival ?? 0) < 0
        let fallback = p.charge.flatMap { charge in
            rate.flatMap { $0.isFinite && $0 > 0 ? floor(max(0, charge - reserve) * $0) : nil }
        }
        return VStack(alignment: .leading, spacing: panel == .compact ? 8 : 12) {
            HStack(alignment: .top, spacing: 12) {
                stat(idle ? "预留后可行驶" : round ? "往返全程" : "单程里程",
                     idle ? fallback : p.distance, "km", colors.blue)
                if idle {
                    stat("当前电量", p.charge, "%", colors.mint)
                } else if p.enRoute > 0 || deficit {
                    stat(p.enRoute > 0 ? "途中至少补充" : "出发前需补",
                         p.enRoute > 0 ? p.enRoute : p.shortfall, "个百分点", colors.amber)
                } else {
                    stat("预计抵达电量", p.arrival, "%", p.needsCharge ? colors.amber : colors.mint)
                }
            }
            VStack(spacing: 3) {
                RouteTrack(level: p.charge ?? 0, target: p.goal ?? (idle ? reserve : 0),
                           showLevel: p.charge != nil, showTarget: idle || p.goal != nil, colors: colors)
                    .frame(height: 34).accessibilityHidden(true)
                HStack(spacing: 6) {
                    Label(p.charge.map { "当前 " + number($0) + "%" } ?? "电量未更新",systemImage:"circle")
                    Spacer(minLength: 0)
                    if idle {
                        Label("预留 " + number(reserve) + "%",systemImage:"rectangle.portrait.fill")
                    } else if let goal = p.goal {
                        Label("出发目标 " + number(goal) + "%",systemImage:"rectangle.portrait.fill")
                    }
                }
                .font(.system(.subheadline, design: .rounded).weight(.medium)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.8)
            }
            VStack(alignment: .leading, spacing: 4) {
                if p.needsCharge, let amount=p.netEnergy(toKeep:reserve,capacity:capacity),amount>0 {
                    Label("全程预计需补约 "+number(amount)+" kWh",systemImage:"bolt.fill")
                        .font(.headline).foregroundStyle(colors.amber)
                    Text("按 \(capacityText) kWh 标称容量估算的电池净缺口，不含充电损耗。").font(.caption).foregroundStyle(.secondary)
                }
                Text(advice(p)).font(.subheadline.weight(.medium))
                    .foregroundStyle(p.needsCharge ? colors.amber : Color.primary)
                HStack(spacing: 5) {
                    if p.charge != nil {
                        Label(sourceTime, systemImage:"clock").foregroundStyle(stale ? colors.amber:colors.muted)
                        Text("·")
                    }
                    Text(basis)
                }.font(.caption).foregroundStyle(colors.muted)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .animation(motion, value: p.distance)
        .animation(motion, value: reserve)
    }

    private func advice(_ p: RouteEstimate) -> String {
        if p.distance == 0 { return "输入单程距离，查看抵达电量。" }
        if p.goal == nil { return "请先补充个人实测或参考电耗。" }
        if p.enRoute > 0 { return "按满电出发，途中仍需安排补能。" }
        guard let gap = p.shortfall, let arrival = p.arrival else { return "更新当前电量后可估算抵达余量。" }
        if arrival < 0 { return "当前电量不足以直达，请先充电。" }
        if gap > 0 { return "低于预留，还差 " + number(gap) + " 个百分点。" }
        let margin = floor(max(0, arrival - reserve) * (rate ?? 0))
        return margin > 0 ? "扣除预留，抵达后预计还能行驶 " + number(margin) + " km。" : "预计抵达电量接近预留值。"
    }

    private var distanceText: Binding<String> {
        Binding(get: { draft ?? (km > 0 ? number(km) : "") }, set: { raw in
            let text = raw.replacingOccurrences(of: ",", with: ".")
            invalidDistance = text.range(of: #"^[0-9]{0,4}(?:\.[0-9]?)?$"#, options: .regularExpression) == nil
            guard !invalidDistance else { return }
            draft = text
            km = Double(text) ?? 0
        })
    }

    private func adjust(_ delta: Double) -> some View {
        Button {
            editing = false
            draft = nil
            invalidDistance = false
            km = min(9999.9, max(0, ((km + delta) * 10).rounded() / 10))
        } label: {
            Text(delta > 0 ? "+10" : "−10").font(.system(.headline, design: .rounded))
                .frame(minWidth: 44, minHeight: 34)
        }
        .routeButton().buttonRepeatBehavior(.enabled)
        .disabled(delta > 0 ? km >= 9999.9 : km <= 0)
        .accessibilityLabel(delta > 0 ? "增加十公里" : "减少十公里")
    }

    private var controls: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                Text("预计单程").font(.headline)
                Spacer(minLength: 0)
                Picker("行程", selection: $round) {
                    Text("单程").tag(false)
                    Text("往返").tag(true)
                }.pickerStyle(.segmented).frame(maxWidth: 152)
            }
            Text("填写计划行驶距离，用来估算抵达电量。往返按两倍里程计算。").font(.caption).foregroundStyle(.secondary).frame(maxWidth:.infinity,alignment:.leading)
            HStack(spacing: 8) {
                adjust(-10)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    TextField("0", text: distanceText)
                        .multilineTextAlignment(.trailing).keyboardType(.decimalPad).focused($editing)
                        .font(.system(size: 32, weight: .medium, design: .rounded)).monospacedDigit()
                        .minimumScaleFactor(0.6).accessibilityLabel("单程距离，公里")
                        .onChange(of: editing) { _, focused in if !focused { draft = nil } }
                    Text("km").font(.subheadline).foregroundStyle(colors.muted)
                }
                .frame(maxWidth: 148, minHeight: 44).padding(.trailing, 6)
                .overlay(alignment: .bottom) { Rectangle().fill(editing ? colors.blue : colors.muted.opacity(0.33)).frame(height: 1) }
                .contentShape(Rectangle()).onTapGesture { editing = true }
                adjust(10)
            }
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Button("清空") { distanceText.wrappedValue = "" }
                    Spacer()
                    Button("完成") { editing = false }
                }
            }
            if invalidDistance {
                Text("单程最多 9999.9 km，可填一位小数。").font(.footnote).foregroundStyle(colors.amber)
            }
            HStack(spacing: 12) {
                Text("抵达预留").font(.subheadline)
                Slider(value: $reserve, in: 0...100, step: 1)
                    .accessibilityLabel("抵达预留百分比")
                Text(number(reserve) + "%").font(.system(.headline, design: .rounded)).monospacedDigit()
                    .frame(minWidth: 50, alignment: .trailing)
            }.frame(minHeight: 38)
            ChargeActions(canSchedule: !demo && plan.needsCharge) {
                editing = false
                openStations()
            }
            .font(.subheadline.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8)
        }
        .sensoryFeedback(.selection, trigger: round)
    }
}

// The dot follows the measured level. The white notch is the departure target.
// Above the target the remaining section is mint. A missing section is amber.
private struct RouteTrack: View, Animatable {
    var level: Double
    var target: Double
    let showLevel: Bool
    let showTarget: Bool
    let colors: RouteColors
    var animatableData: AnimatablePair<Double, Double> {
        get { .init(level, target) }
        set { level = newValue.first; target = newValue.second }
    }

    var body: some View {
        Canvas { context, size in
            let width = max(1, size.width - 14)
            func x(_ point: Double) -> CGFloat { 7 + min(100, max(0, point)) * width / 100 }
            func rail(_ start: Double, _ end: Double, _ tint: Color) {
                guard end > start else { return }
                let rect = CGRect(x: x(start), y: 10, width: x(end) - x(start), height: 9)
                context.fill(Path(roundedRect: rect, cornerRadius: 4.5), with: .color(tint))
            }
            rail(0, 100, Color.primary.opacity(0.14))
            if showLevel {
                rail(0, showTarget ? min(level, target) : level, colors.blue)
                if showTarget {
                    rail(target, level, colors.mint)
                    rail(level, target, colors.amber.opacity(0.75))
                }
            }
            for tick in 0...20 {
                let major = tick % 5 == 0
                let rect = CGRect(x: x(Double(tick * 5)) - 0.5, y: 24, width: 1, height: major ? 7 : 3)
                context.fill(Path(rect), with: .color(Color.primary.opacity(major ? 0.7 : 0.28)))
            }
            if showTarget {
                let marker = CGRect(x: x(target) - 1.5, y: 3, width: 3, height: 20)
                context.fill(Path(roundedRect: marker, cornerRadius: 1.5), with: .color(.primary))
            }
            if showLevel {
                let marker = CGRect(x: x(level) - 6, y: 8.5, width: 12, height: 12)
                context.fill(Path(ellipseIn: marker), with: .color(colors.dark ? .black : .white))
                context.stroke(Path(ellipseIn: marker), with: .color(.primary), lineWidth: 2.5)
            }
        }
    }
}

private extension View {
    func routeSurface() -> some View {
        self.padding(16).frame(maxWidth:.infinity,alignment:.leading)
            .background(Color(uiColor:.secondarySystemGroupedBackground),in:RoundedRectangle(cornerRadius:23,style:.continuous))
    }
    @ViewBuilder func routeButton() -> some View {
        if #available(iOS 26, *) { self.buttonStyle(.glass) }
        else { self.buttonStyle(.bordered) }
    }
}

private struct ChargeActions: View {
    let canSchedule: Bool
    let openStations: () -> Void
    private let id = "local-charge"
    @Environment(\.scenePhase) private var phase
    @State private var date = Date().addingTimeInterval(3600)
    @State private var scheduled: Date?
    @State private var presented = false
    @State private var working = false
    @State private var message = ""

    var body: some View {
        HStack(spacing: 10) {
            Button(action: openStations) {
                Label("充电站", systemImage: "ev.charger.fill")
                    .frame(maxWidth: .infinity, minHeight: 34)
            }.routeButton()
            if canSchedule || scheduled != nil || presented {
                Button {
                    message = ""
                    date = scheduled ?? Date().addingTimeInterval(3600)
                    presented = true
                } label: {
                    Label(scheduled == nil ? "提醒充电" : "已设提醒", systemImage: scheduled == nil ? "bell" : "bell.badge.fill")
                        .frame(maxWidth: .infinity, minHeight: 34)
                }
                .routeButton()
            }
        }
        .sheet(isPresented: $presented) {
            editor.presentationDetents([.height(320), .large]).presentationDragIndicator(.visible)
        }
        .task(id: phase) {
            guard phase == .active else { return }
            let list = await UNUserNotificationCenter.current().pendingNotificationRequests()
            let request = list.first { $0.identifier == id }
            guard !Task.isCancelled && !working else { return }
            scheduled = (request?.trigger as? UNTimeIntervalNotificationTrigger)?.nextTriggerDate()
                ?? (request?.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate()
        }
    }

    private var editor: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("充电提醒").font(.title2.bold())
                    Spacer()
                    Button("关闭") { presented = false }
                }
                if let scheduled {
                    HStack {
                        Text(scheduled.formatted(date: .abbreviated, time: .shortened))
                        Spacer()
                        Button("取消提醒", role: .destructive) {
                            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [id])
                            self.scheduled = nil
                            message = "已取消充电提醒。"
                        }
                    }
                }
                if canSchedule {
                    DatePicker("提醒时间", selection: $date, in: Date()..., displayedComponents: [.date, .hourAndMinute])
                        .datePickerStyle(.compact).environment(\.locale, Locale(identifier: "zh_CN"))
                    Text("仅到时提醒一次，无法自动检查插枪或充电状态。")
                        .font(.footnote).foregroundStyle(.secondary)
                    Button {
                        Task { await schedule() }
                    } label: {
                        Text(scheduled == nil ? "确认提醒" : "替换原提醒").frame(maxWidth: .infinity, minHeight: 34)
                    }.routeButton()
                }
                if !message.isEmpty { Text(message).font(.footnote) }
            }.padding(22)
        }
        .lineLimit(nil).disabled(working).interactiveDismissDisabled(working)
    }

    private func schedule() async {
        guard !working, canSchedule else { return }
        working = true
        defer { working = false }
        let center = UNUserNotificationCenter.current()
        do {
            guard try await center.requestAuthorization(options: [.alert, .sound]) else {
                message = "未获得通知权限，请在「设置 → 通知」中允许本 App 发送通知。"
                return
            }
            let seconds = date.timeIntervalSinceNow
            guard seconds >= 1 else { message = "请选择未来的时间。"; return }
            let content = UNMutableNotificationContent()
            content.title = "充电提醒"
            content.body = "请核对出发电量和充电状态。"
            content.sound = .default
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: seconds, repeats: false)
            try await center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
            scheduled = date
            presented = false
        } catch { message = "充电提醒未能设置，请检查系统通知权限。" }
    }
}
