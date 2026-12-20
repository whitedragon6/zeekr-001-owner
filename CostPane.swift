import SwiftUI

struct LedgerItem: Codable, Identifiable {
    let id: String
    let date: String
    let kind: String
    let amount: Double
    let estimated: Bool
    let energy: Double?

    fileprivate static let categories = ["家充", "公充", "停车", "保险", "保养", "过路费", "其他"]
    fileprivate static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    fileprivate static func paid(date: Date, kind: String, amount: String, energy: String) -> LedgerItem? {
        guard categories.contains(kind), date <= Date(),
              amount.range(of: #"^[0-9]{1,7}(\.[0-9]{1,2})?$"#, options: .regularExpression) != nil,
              let value = Double(amount), value <= 9_999_999.99 else { return nil }
        var kWh: Double?
        if kind == "家充" || kind == "公充" {
            guard energy.range(of: #"^[0-9]{1,4}(\.[0-9]{1,3})?$"#, options: .regularExpression) != nil,
                  let quantity = Double(energy), (0.001...1000).contains(quantity) else { return nil }
            kWh = quantity
        }
        return LedgerItem(id: UUID().uuidString, date: formatter.string(from: date), kind: kind,
                          amount: value, estimated: false, energy: kWh)
    }

    fileprivate var cents: Int { Int((amount * 100).rounded()) }
}

private func yuan(_ cents: Int) -> String {
    "¥" + (Double(cents) / 100).formatted(.number.precision(.fractionLength(2)))
}

private struct SpendGroup: Identifiable {
    let id: String
    let amount: Int
    let start: CGFloat
    let end: CGFloat
    let color: Color
}

struct CostPane: View {
    let panel: DrivePanel
    let bills: [LedgerItem]
    let add: (LedgerItem) -> Void
    let remove: (String) -> Void
    let openDetails: () -> Void
    var desk = false
    var reports:[EnergyMonth]
    private var report:EnergyMonth? { reports.last { $0.month == month && $0.distance > 0 } }
    @AppStorage("ledger.estimate-price") private var unitPrice:Double=1

    @AppStorage("ledger.month") private var selection = ""
    @AppStorage("ledger.filter") private var filter = ""
    @Environment(\.colorScheme) private var scheme
    @State private var adding = false
    @State private var category = "家充"
    @State private var removing: LedgerItem?
    @State private var expanded: String?

    private var accent: Color { scheme == .dark ? Color(red: 0.6, green: 214/255, blue: 1) : Color(red: 0, green: 0.32, blue: 0.55) }
    private var quiet: Color { Color.primary.opacity(scheme == .dark ? 0.65 : 0.72) }
    private var current: String { String(LedgerItem.formatter.string(from: Date()).prefix(7)) }
    private var month: String { selection.isEmpty ? current : selection }
    private let icons = ["house.fill", "ev.charger", "parkingsign", "shield", "wrench.and.screwdriver", "road.lanes", "ellipsis"]
    private func symbol(_ kind: String) -> String { icons[LedgerItem.categories.firstIndex(of: kind) ?? 6] }

    private func groups(_ rows: [LedgerItem], total: Int) -> [SpendGroup] {
        let colors: [Color] = [accent, .indigo, .orange, .purple, .pink, .cyan, .gray]
        let grouped = Dictionary(grouping: rows, by: \.kind)
        var offset = 0
        return LedgerItem.categories.enumerated().compactMap { i, name in
            guard let items = grouped[name] else { return nil }
            let amount = items.reduce(0) { $0 + $1.cents }
            let start = CGFloat(offset) / CGFloat(max(1, total))
            offset += amount
            return SpendGroup(id: name, amount: amount, start: start,
                              end: CGFloat(offset) / CGFloat(max(1, total)), color: colors[i])
        }
    }

    var body: some View {
        let rows = bills.filter { $0.date.hasPrefix(month + "-") }.sorted { $0.date > $1.date }
        let total = rows.reduce(0) { $0 + $1.cents }
        let parts = groups(rows, total: total)
        let active = parts.first { filter == month + $0.id }?.id
        VStack(alignment: .leading, spacing: desk ? 10 : 20) {
            if panel != .trailing {
                HStack(spacing: 4) {
                    monthSelector
                    Spacer(minLength: 0)
                    if panel == .compact { recordButton }
                    else if month != current { Button("本月") { select(current) }.foregroundStyle(accent) }
                }
                if desk {
                    HStack(alignment: .top, spacing: 24) {
                        summary(rows, total, parts)
                        if !parts.isEmpty { breakdown(parts, active) }
                    }
                } else {
                    summary(rows, total, parts)
                        .padding(19)
                        .background(LinearGradient(colors:[accent.opacity(0.16),Color(uiColor:.secondarySystemGroupedBackground)],startPoint:.topLeading,endPoint:.bottomTrailing),in:RoundedRectangle(cornerRadius:24))
                    if !parts.isEmpty { breakdown(parts, active) }
                    if panel == .leading,let report { electricity(report) }
                }
            }
            if panel != .leading {
                VStack(alignment:.leading,spacing:19){entries(rows.filter { active == nil || $0.kind == active }, active)}
                    .padding(16).background(Color(uiColor:.secondarySystemGroupedBackground),in:RoundedRectangle(cornerRadius:24))
                if panel == .compact,let report {electricity(report)}
            }
        }
        .font(.system(.body, design: .rounded)).monospacedDigit()
        .foregroundStyle(Color.primary).tint(accent)
        .frame(maxWidth: .infinity, alignment: .leading)
        .sheet(isPresented: $adding) {
            NewPaidBill(kind: category, month: month) { item in
                select(String(item.date.prefix(7)))
                add(item)
            }.tint(accent)
        }
        .alert("删除这笔账单？", isPresented: Binding(get: { removing != nil },
            set: { if !$0 { removing = nil } }), presenting: removing) { item in
            Button("删除", role: .destructive) { remove(item.id) }
            Button("取消", role: .cancel) {}
        } message: { item in
            Text("\(item.date)　\(item.kind)　\(yuan(item.cents))")
        }
    }

    private func select(_ value: String) {
        selection = value
        filter = ""
        expanded = nil
    }

    private func electricity(_ report:EnergyMonth)->some View {
        VStack(alignment:.leading,spacing:14){
            Label("所选月报 · 电费试算",systemImage:"bolt.fill").font(.headline)
            HStack(alignment:.firstTextBaseline){
                Text(String(format:"¥%.2f",report.energy*unitPrice)).font(.system(size:30,weight:.semibold,design:.rounded))
                Spacer()
                Text(String(format:"¥%.2f/km",report.energy*unitPrice/report.distance)).foregroundStyle(accent)
            }.monospacedDigit().lineLimit(1).minimumScaleFactor(0.72)
            LabeledContent("假设电价",value:String(format:"¥%.2f / kWh",unitPrice)).font(.subheadline)
            Slider(value:$unitPrice,in:0.05...3.0,step:0.05).accessibilityLabel("试算电价")
            Text(String(format:"按历史耗电 %.1f kWh 折算，不含充电损耗，不记入实付。",report.energy)).font(.caption).foregroundStyle(quiet)
        }.padding(17).background(Color(uiColor:.secondarySystemGroupedBackground),in:RoundedRectangle(cornerRadius:24))
    }

    private func step(_ offset: Int) {
        if let first = LedgerItem.formatter.date(from: month + "-01"),
           let date = Calendar(identifier: .gregorian).date(byAdding: .month, value: offset, to: first) {
            select(String(LedgerItem.formatter.string(from: date).prefix(7)))
        }
    }

    private var monthSelector: some View {
        let months = Set(bills.map { String($0.date.prefix(7)) } + [current, month]).sorted(by: >)
        return HStack(spacing: 0) {
            Button { step(-1) } label: { Image(systemName: "chevron.left").frame(width: 44, height: 44) }
                .accessibilityLabel("上个月")
            Menu {
                ForEach(months, id: \.self) { value in
                    Button { select(value) } label: {
                        if value == month { Label(value, systemImage: "checkmark") }
                        else { Text(value) }
                    }
                }
            } label: {
                Text(month.replacingOccurrences(of: "-", with: " · ")).font(.headline)
                    .frame(minHeight: 44).lineLimit(1).minimumScaleFactor(0.75)
            }.accessibilityLabel("选择月份，\(month)")
            Button { step(1) } label: { Image(systemName: "chevron.right").frame(width: 44, height: 44) }
                .disabled(month >= current).opacity(month >= current ? 0.28 : 1).accessibilityLabel("下个月")
        }
        .buttonStyle(.plain)
        .padding(.leading, -12)
    }

    private func begin(_ kind: String) {
        category = kind
        adding = true
    }

    @ViewBuilder private var recordButton: some View {
        let button = Button { begin("家充") } label: {
            Label("记一笔", systemImage: "plus").font(.subheadline.weight(.semibold)).fixedSize()
        }.tint(accent)
        if #available(iOS 26, *) { button.buttonStyle(.glass).controlSize(.regular) }
        else { button.buttonStyle(.bordered).buttonBorderShape(.capsule) }
    }

    private func summary(_ rows: [LedgerItem], _ total: Int, _ parts: [SpendGroup]) -> some View {
        let estimated = rows.filter(\.estimated)
        let estimate = estimated.reduce(0) { $0 + $1.cents }
        let energy = rows.compactMap(\.energy).reduce(0,+)
        return HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                Text(estimated.isEmpty ? "当月实付" : "当月合计 · 含估算").foregroundStyle(quiet).font(.subheadline)
                Text(rows.isEmpty ? "—" : yuan(total))
                    .font(.system(size: desk ? 31 : 38, weight: .semibold, design: .rounded))
                    .lineLimit(1).minimumScaleFactor(0.48).contentTransition(.numericText())
                Group {
                    if rows.isEmpty { Text("还没有记账") }
                    else if !estimated.isEmpty { Text("实付 \(yuan(total - estimate)) · 估算 \(yuan(estimate))") }
                    else if energy > 0 { Text("共充入 " + energy.formatted(.number.precision(.fractionLength(0...3))) + " kWh") }
                    else { Text("\(parts.count) 类支出") }
                }.foregroundStyle(quiet).font(.footnote)
            }
            Spacer(minLength: 0)
            ZStack {
                if rows.isEmpty {
                    Image(systemName: "wallet.bifold.fill")
                        .font(.system(size: desk ? 42 : 54, weight: .light)).symbolRenderingMode(.hierarchical)
                        .foregroundStyle(accent.gradient).rotationEffect(.degrees(-9))
                } else {
                    Circle().stroke(Color.primary.opacity(0.12), lineWidth: 9)
                    ForEach(parts) { part in
                        let gap = min((part.end - part.start) / 5, parts.count == 1 ? 0 : 0.006)
                        Circle().trim(from: part.start + gap, to: part.end - gap)
                            .stroke(part.color, lineWidth: 9).rotationEffect(.degrees(-90))
                    }
                    Text("\(rows.count) 笔").font(.footnote.bold()).lineLimit(1).minimumScaleFactor(0.7)
                }
            }.frame(width: desk ? 68 : 82, height: desk ? 68 : 82).padding(5).accessibilityHidden(true)
        }.frame(maxWidth: .infinity)
    }

    private func breakdown(_ parts: [SpendGroup], _ active: String?) -> some View {
        let priced = parts.contains { $0.amount > 0 }
        return VStack(spacing: 0) {
            ForEach(parts) { part in
                let selected = part.id == active
                Button {
                    filter = selected ? "" : month + part.id
                    expanded = nil
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: symbol(part.id)).font(.subheadline.weight(.medium)).foregroundStyle(part.color).frame(width: 22)
                        Text(part.id).font(.subheadline.weight(.medium))
                        if selected { Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(accent) }
                        Spacer(minLength: 0)
                        if priced { Text(Double(part.end-part.start).formatted(.percent.precision(.fractionLength(0)))).font(.footnote).foregroundStyle(quiet) }
                        Text(yuan(part.amount)).font(.subheadline.weight(.medium))
                    }
                    .lineLimit(1).minimumScaleFactor(0.7).padding(.horizontal, 7)
                    .frame(minHeight: 44).contentShape(Rectangle())
                    .background(accent.opacity(selected ? 0.12 : 0), in: RoundedRectangle(cornerRadius: 11))
                }
                .buttonStyle(.plain).accessibilityHint("筛选该类别的明细").accessibilityAddTraits(selected ? .isSelected : [])
            }
        }.frame(maxWidth: .infinity)
    }

    @ViewBuilder private func entries(_ rows: [LedgerItem], _ active: String?) -> some View {
        HStack(spacing: 8) {
            if let active {
                Button { filter = "" } label: { Label(active, systemImage: "xmark.circle.fill").font(.headline) }
                    .foregroundStyle(accent).accessibilityLabel("清除\(active)筛选")
            } else { Text("账单明细").font(.headline) }
            Spacer(minLength: 0)
            if panel == .trailing { recordButton }
        }.frame(minHeight: 44)
        if rows.isEmpty {
            HStack(spacing: 8) {
                ForEach(["家充", "公充", "停车", "其他"], id: \.self) { kind in
                    Button { begin(kind) } label: {
                        VStack(spacing: 7) {
                            Image(systemName: symbol(kind)).font(.system(size: 19, weight: .medium))
                                .foregroundStyle(accent).frame(width: 42, height: 42)
                                .background(accent.opacity(0.11), in: Circle())
                            Text(kind).font(.footnote)
                        }.frame(maxWidth: .infinity).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel("记录\(kind)")
                }
            }
        } else {
            LazyVStack(spacing: 0) {
                ForEach(rows) { bill in
                    let selected = expanded == bill.id
                    Button { expanded = selected ? nil : bill.id } label: {
                        HStack(spacing: 10) {
                            Image(systemName: symbol(bill.kind)).frame(width: 28).foregroundStyle(accent)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(bill.kind).font(.body.weight(.medium))
                                Text(String(bill.date.suffix(5)) + (bill.energy.map {
                                    "  ·  " + $0.formatted(.number.precision(.fractionLength(0...3))) + " kWh"
                                } ?? "")).font(.footnote).foregroundStyle(quiet)
                            }
                            Spacer(minLength: 0)
                            VStack(alignment: .trailing, spacing: 3) {
                                Text(yuan(bill.cents)).fontWeight(.semibold).lineLimit(1).minimumScaleFactor(0.65)
                                if bill.estimated { Text("估算").font(.caption).foregroundStyle(quiet) }
                            }
                            Image(systemName: selected ? "chevron.up" : "chevron.down").font(.caption).foregroundStyle(quiet)
                        }.padding(.vertical, 11).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    if selected {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(bill.date + (bill.estimated ? " · 估算" : " · 实付"))
                                if let kwh = bill.energy, kwh > 0 {
                                    Text("每度 " + yuan(Int((bill.amount * 100 / kwh).rounded())))
                                }
                            }.foregroundStyle(quiet).font(.footnote)
                            Spacer()
                            Button("删除", role: .destructive) { removing = bill }
                                .font(.subheadline).frame(minHeight: 44)
                        }.padding(.leading, 38)
                    }
                    Divider().overlay(Color.primary.opacity(0.1))
                }
            }
        }
        Button(action: openDetails) {
            HStack {
                Text("完整账本与年报")
                Spacer()
                Image(systemName: "chevron.right").font(.caption)
            }.font(.subheadline.weight(.medium)).frame(minHeight: 44).foregroundStyle(accent).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

private struct NewPaidBill: View {
    let save: (LedgerItem) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var date: Date
    @State private var kind: String
    @State private var amount = ""
    @State private var energy = ""
    @FocusState private var focus: Field?
    private enum Field { case amount, energy }

    init(kind: String, month: String, save: @escaping (LedgerItem) -> Void) {
        self.save = save
        _kind = State(initialValue: kind)
        let today = Date()
        _date = State(initialValue: LedgerItem.formatter.string(from: today).hasPrefix(month) ? today :
                      LedgerItem.formatter.date(from: month + "-01") ?? today)
    }

    var body: some View {
        let charging = kind == "家充" || kind == "公充"
        let entry = LedgerItem.paid(date: date, kind: kind, amount: amount, energy: energy)
        NavigationStack {
            Form {
                Picker("类别", selection: $kind) {
                    ForEach(LedgerItem.categories, id: \.self) { Text($0).tag($0) }
                }
                Section {
                    LabeledContent("实付金额（元）") {
                        TextField("0.00", text: $amount).keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing).focused($focus, equals: .amount)
                    }
                    if charging {
                        LabeledContent("充入电量（kWh）") {
                            TextField("必填", text: $energy).keyboardType(.decimalPad)
                                .multilineTextAlignment(.trailing).focused($focus, equals: .energy)
                        }
                    }
                } footer: {
                    if !amount.isEmpty && entry == nil {
                        Text(charging ? "金额最多两位小数，充入电量须为 0.001 至 1000 度。" : "请填写有效金额，最多两位小数。")
                    }
                }
                DatePicker("日期", selection: $date, in: ...Date(), displayedComponents: .date)
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("记一笔").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { if let entry { save(entry); dismiss() } }.disabled(entry == nil)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    if charging && focus == .amount { Button("下一项") { focus = .energy } }
                    Button("完成") { focus = nil }
                }
            }
        }
    }
}
