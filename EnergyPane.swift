import SwiftUI
import Charts

struct EnergyPane: View {
    let model: EnergyModel
    let scenes: DrivingScenes
    let panel: DrivePanel
    @Binding var month: String
    @Binding var km: Double
    @Binding var days: Int

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduced
    @FocusState private var editing: Bool
    @State private var draft: String?
    @State private var inputError = false

    private var blue: Color {
        scheme == .dark ? Color(red: 0.5, green: 0.84, blue: 1) : Color(red: 0, green: 0.34, blue: 0.73)
    }
    private var dot: Color {
        scheme == .dark ? Color(red: 1, green: 0.78, blue: 0.45) : Color(red: 0.68, green: 0.31, blue: 0.03)
    }
    private var selected: EnergyMonth? { model.months.first { $0.month == month } ?? model.months.last }
    private var separatesDays: Bool {
        model.driving != nil && model.extraPerDay != nil && model.months.contains { !$0.partial && !$0.month.isEmpty }
    }
    private var motion: Animation? { reduced ? nil : .snappy(duration: 0.22) }

    private func text(_ value: Double?, _ digits: Int = 1) -> String {
        guard let value, value.isFinite else { return "—" }
        return value.formatted(.number.grouping(.never).precision(.fractionLength(0...digits)))
    }

    private func monthName(_ id: String) -> String {
        guard !id.isEmpty else { return "月份未标注" }
        return String(id.prefix(4)) + "年" + String(Int(id.suffix(2)) ?? 0) + "月"
    }

    private func duration(_ row: EnergyMonth) -> Int? {
        guard !row.partial, let year = Int(row.month.prefix(4)), let m = Int(row.month.suffix(2)) else { return nil }
        let cal = Calendar(identifier: .gregorian)
        guard let date = cal.date(from: DateComponents(year: year, month: m, day: 1)) else { return nil }
        return cal.range(of: .day, in: .month, for: date)?.count
    }

    private func overall(_ row: EnergyMonth) -> Double? {
        row.distance > 0 ? 100 * row.energy / row.distance : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if panel != .trailing {
                if let row = selected {
                    monthly(row).energySurface()
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("月度电耗", systemImage: "chart.bar.fill").font(.headline)
                        Text("添加有月份的行程统计后，即可比较各月电耗。").font(.subheadline).foregroundStyle(.secondary)
                    }.energySurface()
                }
            }
            if panel != .leading {
                forecast.energySurface()
                if model.months.count > 1 { evidence.energySurface() }
            }
        }
        .font(.system(.body, design: .rounded)).monospacedDigit()
        .foregroundStyle(Color.primary).tint(blue)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func metric(_ title: String, _ value: Double?, _ unit: String, accent: Color = .primary, digits: Int = 1) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(text(value, digits)).font(.system(size: 22, weight: .semibold, design: .rounded)).foregroundStyle(accent)
                    .contentTransition(.numericText(value: value ?? 0))
                if !unit.isEmpty { Text(unit).font(.caption).foregroundStyle(.secondary) }
            }
            .lineLimit(1).minimumScaleFactor(0.64)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func monthly(_ row: EnergyMonth) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            if model.months.count == 1 {
                Label(row.month.isEmpty ? "历史快照 · 月份未标注" : monthName(row.month) + "电耗", systemImage: "bolt.circle")
                    .font(.headline).lineLimit(1).minimumScaleFactor(0.82)
            } else {
                HStack {
                    Label("月度电耗", systemImage: "chart.bar.fill").font(.headline)
                    Spacer(minLength: 4)
                    Menu {
                        ForEach(model.months.reversed()) { item in
                            Button {
                                month = item.month
                            } label: {
                                let title = monthName(item.month) + (item.partial ? " · 未满月" : "")
                                if row.id == item.id { Label(title, systemImage: "checkmark") }
                                else { Text(title) }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(monthName(row.month))
                            Image(systemName: "chevron.down").font(.caption2.weight(.bold))
                        }.font(.subheadline.weight(.medium)).frame(minHeight: 36)
                    }
                    .accessibilityLabel("选择月份").accessibilityValue(monthName(row.month))
                }.lineLimit(1).minimumScaleFactor(0.8)
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                metric("综合", overall(row), "", accent: blue)
                metric("动态", row.dynamic, "", accent: dot)
                Text("kWh/100 km").font(.caption).foregroundStyle(.secondary).fixedSize()
            }
            if model.months.count > 1 { chart(row) }
            else { Divider() }
            HStack {
                metric("总电耗", row.energy, "kWh")
                metric("行驶里程", row.distance, "km")
            }
            if row.partial {
                Label("未满月 · 仅含已记录时段", systemImage: "calendar.badge.clock")
                    .font(.caption).foregroundStyle(dot)
            }
            if let detail = row.detail {
                monthDetails(row, detail)
                MonthlyDays(month:row)
            } else if let dynamic = row.dynamic, row.distance > 0 {
                let delta = row.energy - dynamic * row.distance / 100
                Text("总电耗与动态电耗折算值相差 \(text(abs(delta))) kWh。仅凭这份记录不能判断停车耗电。")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text("综合电耗按总电耗和里程折算，缺少有效数据的指标留空。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private func monthDetails(_ row: EnergyMonth, _ detail: MonthDetail) -> some View {
        HStack {
            metric("动态总耗电", detail.moving, "kWh", accent: dot, digits: 2)
            metric("电耗差额", row.energy - detail.moving, "kWh", digits: 2)
        }
        if row.distance > 0, let dynamic = row.dynamic {
            let calculated = detail.moving * 100 / row.distance
            if detail.unsplitEnergy>0 {
                Label("其中 \(text(detail.unsplitKM)) km 只记录总电耗 \(text(detail.unsplitEnergy)) kWh。这部分计入总量，未参与动态与静态拟合。", systemImage:"info.circle")
                    .font(.caption).foregroundStyle(dot)
            } else if abs(calculated - dynamic) > 0.15 + 1e-9 {
                Label("两种口径有差异。动态总耗电折算为 \(text(calculated, 2))，月报动态值为 \(text(dynamic, 2)) kWh/100 km。", systemImage: "info.circle")
                    .font(.caption).foregroundStyle(dot).fixedSize(horizontal: false, vertical: true)
            }
        }
        Text("总电耗扣除动态总耗电后的差额，不能全部归为停车耗电。")
            .font(.caption).foregroundStyle(.secondary)
        Divider()
        HStack {
            metric("出行次数", Double(detail.trips), "次")
            metric("用车时长", detail.hours, "h", digits: 2)
        }
        HStack {
            metric("单次最远", detail.farthest, "km")
            metric("单次最长", detail.longest, "h", digits: 2)
        }
        Label("充电 \(detail.charges) 次", systemImage: "ev.charger")
            .font(.subheadline.weight(.medium)).foregroundStyle(blue)
    }

    private func chart(_ current: EnergyMonth) -> some View {
        let peak = model.months.reduce(0.0) { max($0, overall($1) ?? 0, $1.dynamic ?? 0) }
        let top: Double = max(5, ceil((peak + 0.1) / 5) * 5)
        return VStack(spacing: 6) {
            Chart(model.months) { item in
                let selected = item.id == current.id
                BarMark(x: .value("月份", item.month), y: .value("综合", overall(item) ?? 0), width: .ratio(0.62))
                    .cornerRadius(4)
                    .foregroundStyle(blue.opacity(selected ? 0.95 : 0.33))
                    .accessibilityLabel(monthName(item.month) + "综合电耗")
                    .accessibilityValue(text(overall(item)))
                if let dynamic = item.dynamic {
                    PointMark(x: .value("月份", item.month), y: .value("动态", dynamic))
                        .symbolSize(selected ? 58 : 22).foregroundStyle(dot)
                        .accessibilityLabel(monthName(item.month) + "动态电耗")
                        .accessibilityValue(text(dynamic))
                }
            }
            .chartYScale(domain: 0...top)
            .chartXAxis(.hidden)
            .chartYAxis {
                AxisMarks(position: .leading, values: [0, top / 2, top]) { value in
                    AxisGridLine().foregroundStyle(.primary.opacity(0.12))
                    AxisValueLabel { Text(text(value.as(Double.self))).foregroundStyle(.secondary) }
                }
            }
            .chartXSelection(value: Binding<String?>(get: { current.id }, set: { selection in
                if let selection { month = selection }
            }))
            .frame(height: panel == .compact ? 138 : 170)
            HStack {
                Text(model.months.first?.month ?? "")
                Spacer()
                if model.months.count > 1 {
                    Text("轻点或滑动选月")
                    Spacer()
                    Text(model.months.last?.month ?? "")
                }
            }.font(.caption2).foregroundStyle(.secondary)
        }
    }

    private var distance: Binding<String> {
        Binding(get: { draft ?? (km > 0 ? text(km, 2) : "") }, set: { value in
            let s = value.replacingOccurrences(of: ",", with: ".")
            inputError = s.range(of: #"^[0-9]{0,6}(?:\.[0-9]{0,2})?$"#, options: .regularExpression) == nil
            guard !inputError else { return }
            draft = s
            km = Double(s) ?? 0
        })
    }

    private var forecast: some View {
        let valid = !inputError && km > 0 && km.isFinite && (1...31).contains(days)
        let single = model.months.count == 1 ? selected : nil
        let per100 = model.overall ?? single.flatMap { overall($0) }
        let dynamic = model.driving ?? single?.dynamic
        let budget = valid ? per100.map { $0 * km / 100 } : nil
        let daily = valid && days==1 && separatesDays ? scenes.prediction(km) : nil
        let estimate = daily.map { $0 + (model.extraPerDay ?? 0) } ?? (separatesDays && valid ? model.predict(km: km, days: Double(days)) : budget)
        return VStack(alignment: .leading, spacing: 13) {
            Label(separatesDays ? "个人电耗预测" : "综合用电预算", systemImage: "bolt.fill").font(.headline)
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(text(estimate)).font(.system(size: 39, weight: .semibold, design: .rounded))
                    .foregroundStyle(blue).contentTransition(.numericText(value: estimate ?? 0))
                Text("kWh").font(.subheadline).foregroundStyle(.secondary)
                Spacer(minLength: 4)
                if let estimate {
                    Text(text(estimate * 100 / km) + " kWh/100 km").font(.caption.weight(.medium))
                }
            }.lineLimit(1).minimumScaleFactor(0.6).animation(motion, value: estimate)
            if valid, let dynamic {
                HStack {
                    Text(daily == nil ? "按动态电耗折算":"全天里程模型")
                    Spacer()
                    Text(text(daily ?? (dynamic * km / 100),2) + " kWh").fontWeight(.semibold).foregroundStyle(dot)
                }.font(.subheadline)
            }
            if separatesDays, valid, let overhead=model.extraPerDay {
                LabeledContent("另计 \(days) 天用电差额",value:"\(text(overhead*Double(days),2)) kWh")
                    .font(.subheadline)
                Text(model.recentBaseline ? "按最近一份完整详报估算日均差额。季节变化和长时间驻车开空调可能使实际用电偏高。" : "日均差额来自完整月报，不能代表单趟行车耗电。")
                    .font(.caption).foregroundStyle(.secondary)
            } else if estimate == nil {
                Text(inputError ? "请输入有效里程，最多保留两位小数。" : km <= 0 ? "输入预估里程后试算。" : "可用于预测的行程数据不足。")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Divider()
            HStack {
                Text("预估里程")
                TextField("输入里程", text: distance).keyboardType(.decimalPad).focused($editing)
                    .multilineTextAlignment(.trailing).foregroundStyle(blue)
                    .accessibilityLabel("预估里程，公里")
                    .onChange(of: editing) { _, active in if !active { draft = nil; inputError = false } }
                Text("km").foregroundStyle(.secondary)
            }.frame(minHeight: 40)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Button("清空") { distance.wrappedValue = "" }
                    Spacer()
                    Button("完成") { editing = false }
                }
            }
            if separatesDays {
                Stepper(value: $days, in: 1...31) { Text("覆盖 \(days) 天") }
            }
            if let row = selected, row.distance > 0 {
                let count = duration(row)
                let title = row.month.isEmpty ? "使用快照里程" : "使用 \(monthName(row.month))里程"
                Button {
                    editing = false
                    draft = nil
                    inputError = false
                    km = row.distance
                    if separatesDays, let count { days = count }
                } label: {
                    Label(title + (separatesDays && count != nil ? "与天数" : ""), systemImage: "arrow.down.left")
                        .font(.footnote.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity, minHeight: 30)
                }.energyButton()
                if separatesDays && count == nil {
                    Text("所选月份未满月，只填入里程。覆盖天数请手动核对。").font(.caption).foregroundStyle(.secondary)
                }
            }
            if !separatesDays && !model.months.isEmpty {
                Text(dynamic == nil ? "用总电耗除以行驶里程，按相同使用条件估算综合用电量。"
                     : "动态电耗用于估算行驶用电。综合预算按历史总电耗与里程的比例折算，适合用车习惯相近时估算总用电。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let single, single.partial {
                Text("只有一份未满月记录，暂不能推算每日用电或验证预测误差。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var evidence: some View {
        let detailed = model.months.filter { !$0.month.isEmpty && $0.detail != nil }
        return VStack(alignment: .leading, spacing: 12) {
            if detailed.count > 1 {
                let trips = detailed.reduce(0) { $0 + ($1.detail?.trips ?? 0) }
                let charges = detailed.reduce(0) { $0 + ($1.detail?.charges ?? 0) }
                let distance = detailed.reduce(0.0) { $0 + $1.distance }
                Label("详报合计 · \(detailed.count) 个月", systemImage: "calendar").font(.headline)
                HStack {
                    metric("出行", Double(trips), "次")
                    metric("充电", Double(charges), "次")
                }
                Text("行驶 \(text(distance)) km" + (detailed.contains(where: { $0.partial }) ? " · 含未满月记录" : ""))
                    .font(.subheadline).foregroundStyle(.secondary)
                Divider()
            }
            Label("估算依据", systemImage: "function").font(.headline)
            Text("\(model.months.count) 个月 · \(text(model.km)) km · \(text(model.kWh)) kWh")
                .font(.subheadline).foregroundStyle(.secondary)
            if separatesDays {
                HStack {
                    metric("动态 · kWh/100 km", model.driving, "", accent: blue)
                    metric("日均差额 · kWh", model.extraPerDay, "")
                }
                Text("按有动态电耗的对应里程加权。只记录总电耗的日期不参与拆分拟合。")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text("按综合电耗 \(text(model.overall)) kWh/100 km 估算。缺少完整的差额数据，天数暂不影响结果。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Divider()
            if scenes.ready {
                Text("全天里程 · 末 3 个月验证").font(.subheadline.weight(.semibold))
                Text("平均每天相差 \(text(scenes.held.mae,2)) kWh").font(.headline).foregroundStyle(blue)
                Text("按 \(scenes.held.n) 个有记录的行驶日回测。同一批日子按历史平均电耗估计，误差为 \(text(scenes.held.before,2)) kWh/天。多天预算仍按长期平均电耗计算。")
                    .font(.caption).foregroundStyle(.secondary)
                Divider()
            } else if let check=model.validation {
                Text("动态用电 · 末 3 个月验证").font(.subheadline.weight(.semibold))
                Text("平均每天相差 \(text(check.mae,2)) kWh").font(.headline).foregroundStyle(blue)
                Text("以前 \(check.trainingDays) 个有效行驶日为样本，按随后 \(check.count) 天的实际里程估算。绝对误差之和占实际动态电耗的 \(text(check.wape,2))%。未测量单程或剩余续航的误差。")
                    .font(.caption).foregroundStyle(.secondary)
                Divider()
            }
            Text("总用电 · \(model.testedMonths) 个月滚动回测").font(.subheadline.weight(.semibold))
            if let mae = model.mae, model.testedMonths > 0 {
                Text("平均绝对误差 \(text(mae, 2)) kWh/100 km").font(.subheadline)
                if let base=model.simpleMAE {
                    Text("历史均值法 \(text(base,2)) kWh/100 km").font(.caption).foregroundStyle(.secondary)
                }
                Text("每次只用此前的完整月预测下一个完整月，再对各月的百公里误差取绝对值求平均。")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text("完整月份不足，暂时无法检验预测误差。").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

private extension View {
    func energySurface() -> some View {
        padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 23, style: .continuous))
    }

    @ViewBuilder func energyButton() -> some View {
        if #available(iOS 26, *) { self.buttonStyle(.glass) }
        else { self.buttonStyle(.bordered) }
    }
}
