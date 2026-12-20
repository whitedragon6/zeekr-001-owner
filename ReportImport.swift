import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

@MainActor struct ReportImport: View {
    @ObservedObject var store: DriveStore
    @Environment(\.dismiss) private var dismiss
    @State private var media: [PhotosPickerItem] = []
    @State private var filePicker = false
    @State private var task: Task<Void, Never>?
    @State private var progress = 0.0
    @State private var records: [ReportRecord] = []
    @State private var undated = Set<Int>()
    @State private var omitted = Set<Int>()
    @State private var duplicates = 0
    @State private var message = ""
    @State private var remove: ReportRecord?

    private enum Source { case media([PhotosPickerItem]), csv(URL) }
    private enum Status: String {
        case add = "待保存", update = "更新部分月报", existing = "已存在", duplicate = "重复"
        case month = "待确认年月", omitted = "已排除", conflict = "日期冲突", protected = "保留完整月报"
    }

    var body: some View {
        NavigationStack {
            GeometryReader { box in
                if store.isDemo {
                    ContentUnavailableView("演示模式只读", systemImage: "lock",
                        description: Text("切换到本机数据后，即可导入或移除用车报告。"))
                } else if box.size.width >= 615 {
                    HStack(alignment: .top, spacing: 24) {
                        ScrollView { sources.padding(14) }
                        ScrollView { preview.padding(14) }
                    }
                } else {
                    ScrollView {
                        VStack(spacing: 18) { sources; preview }.padding(16)
                    }
                }
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("导入用车报告")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { task?.cancel(); dismiss() }.accessibilityIdentifier("report.close")
                }
            }
            .onDisappear { task?.cancel() }
            .onChange(of: media) { _, items in
                guard !items.isEmpty else { return }
                media = []
                start(.media(items))
            }
            .fileImporter(isPresented: $filePicker, allowedContentTypes: [.commaSeparatedText]) { result in
                switch result {
                case .success(let url): start(.csv(url))
                case .failure: message = "文件未能打开，未导入记录。"
                }
            }
            .alert("从 App 移除这条记录？", isPresented: Binding(
                get: { remove != nil }, set: { if !$0 { remove = nil } }), presenting: remove) { row in
                Button("取消", role: .cancel) {}
                Button("移除", role: .destructive) {
                    guard !store.isDemo else { return }
                    do { try store.saveReports([row], removing: true); message = "已移除所选记录。" }
                    catch { message = error.localizedDescription }
                }
            } message: { row in
                Text("\(row.stamp) · \(summary(row))\n本机的这条记录及其明细将被移除，原始文件不受影响。")
            }
        }
    }

    private var sources: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("请只选择你有权使用的本机资料。核对日期、里程和电耗后再确认保存。")
                .font(.subheadline).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 12) {
                Button { filePicker = true } label: { Label("选择 CSV 表格", systemImage: "tablecells") }
                Text("月报填年月、里程和总电耗。单次行程填出发时间、里程和电耗。两种表格分开导入，行程不会叠加到月报。")
                    .font(.footnote).foregroundStyle(.secondary)
                Divider()
                PhotosPicker(selection: $media, maxSelectionCount: 30, selectionBehavior: .ordered,
                             matching: .any(of: [.images, .videos])) {
                    Label("选取截图或录屏", systemImage: "photo.on.rectangle")
                }
                Text("选月报或单次行程详情。录屏请慢慢翻页，每页停留约两秒。仅在本机识别。")
                    .font(.footnote).foregroundStyle(.secondary)
            }.reportSurface().disabled(task != nil || !records.isEmpty)
            if task != nil {
                HStack {
                    ProgressView(value: progress)
                    Button("取消读取") { task?.cancel() }
                }
            }
        }
    }

    private func summary(_ r: ReportRecord) -> String {
        var text = r.distance.formatted() + " km"
        if let kWh = r.energy { text += " · " + kWh.formatted() + " kWh" }
        if let rate = r.dynamic { text += " · " + rate.formatted() + " kWh/100 km" }
        return text
    }

    private func statuses(_ saved: [ReportRecord]) -> [Status] {
        let byDate = Dictionary(saved.map { ($0.stamp, $0) }, uniquingKeysWith: { a,_ in a })
        var seen = Set<ReportRecord>(), dates: [String:Int] = [:]
        var labels = [Status]()
        for (index,row) in records.enumerated() {
            if omitted.contains(index) { labels.append(.omitted); continue }
            if row.stamp.isEmpty { labels.append(.month); continue }
            if !seen.insert(row).inserted { labels.append(.duplicate); continue }
            if let old = byDate[row.stamp] {
                if !old.trip && !old.partial && row.partial { labels.append(.protected); continue }
                guard let next = row.replacing(old) else { labels.append(.conflict); continue }
                if next == old { labels.append(.existing); continue }
            }
            if let prior = dates[row.stamp] {
                labels[prior] = .conflict
                labels.append(.conflict)
            } else {
                dates[row.stamp] = index
                labels.append(byDate[row.stamp] == nil ? .add : .update)
            }
        }
        return labels
    }

    private var preview: some View {
        let saved = store.savedReports.sorted { $0.stamp > $1.stamp }
        let states = statuses(saved)
        let batch = records.indices.filter { states[$0] == .add || states[$0] == .update }.map { records[$0] }
        return LazyVStack(alignment: .leading, spacing: 14) {
            if !message.isEmpty { Text(message).font(.subheadline).foregroundStyle(.secondary) }
            if !records.isEmpty {
                HStack {
                    Text("核对记录").font(.headline)
                    Spacer()
                    Button("放弃这批") { records = []; message = "" }
                }
                if duplicates > 0 { Text("已合并 \(duplicates) 条重复识别结果。").font(.footnote).foregroundStyle(.secondary) }
                if states.contains(.conflict) {
                    Text("同一时间的数据冲突，或新月报缺少更新所需的明细。请核对并排除冲突行，原记录会保留。")
                        .font(.footnote).foregroundStyle(.orange)
                }
                if states.contains(.month) {
                    Text("缺少年月的月报默认跳过。选定月份后按部分月报保存。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Button {
                    do {
                        try store.saveReports(batch)
                        records = []
                        message = "已保存 \(batch.count) 条记录。"
                    } catch { message = error.localizedDescription }
                } label: {
                    Text("确认保存 \(batch.count) 条").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).controlSize(.large)
                .disabled(store.isDemo || batch.isEmpty || states.contains(.conflict))
                .accessibilityIdentifier("report.save")
                ForEach(records.indices, id: \.self) { i in
                    draft(i, states[i])
                }
            } else if task == nil {
                DisclosureGroup("本机已存记录 · \(saved.count)") {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        if saved.isEmpty { Text("还没有带日期的记录。").foregroundStyle(.secondary) }
                        ForEach(saved) { row in
                            Divider()
                            HStack {
                                label(row)
                                Spacer()
                                Button("移除", role: .destructive) { remove = row }
                            }
                        }
                    }.padding(.top, 12)
                }.reportSurface()
            }
        }
    }

    private func label(_ row: ReportRecord) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text((row.stamp.isEmpty ? "年月未标注" : row.stamp) + (row.partial ? " · 部分月报" : ""))
                .font(.subheadline.weight(.medium))
            Text(summary(row)).font(.footnote).monospacedDigit().foregroundStyle(.secondary)
        }
    }

    private func draft(_ index: Int, _ state: Status) -> some View {
        let row = records[index]
        return VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(state.rawValue).font(.subheadline.weight(.medium))
                    .foregroundStyle(state == .conflict ? Color.orange : Color.secondary)
                Spacer()
                if state != .existing && state != .protected {
                    Button(state == .omitted ? "恢复" : "排除") {
                        if !omitted.insert(index).inserted { omitted.remove(index) }
                    }.font(.subheadline)
                }
            }
            label(row)
            if undated.contains(index) && state != .omitted {
                Picker("确认年月", selection: Binding(get: { row.stamp }, set: { stamp in
                    records[index].stamp = stamp
                    records[index].partial = true
                })) {
                    Text("暂不导入").tag("")
                    ForEach(Self.months, id: \.self) { Text($0).tag($0) }
                }.pickerStyle(.menu)
            }
        }.reportSurface()
    }

    private static let months = Array((0..<960).lazy.map { ReportRecord.monthKey(offset: -$0) }.prefix { $0 >= "2021-01" })

    private func start(_ source: Source) {
        guard !store.isDemo, task == nil, records.isEmpty else { return }
        message = ""
        progress = 0
        task = Task { @MainActor in
            defer { task = nil }
            var batch = [ReportRecord](), seen = Set<ReportRecord>(), missed = 0, repeated = 0
            let add: @MainActor ([String]) -> Void = { lines in
                guard let row = ReportRecord.recognize(lines) else { missed += 1; return }
                if seen.insert(row).inserted { batch.append(row) } else { repeated += 1 }
            }
            let advance: @MainActor (Double) -> Void = { progress = $0 }
            do {
                switch source {
                case .media(let items):
                    try await ReportMedia.scan(items, consume: add, progress: advance)
                case .csv(let url):
                    batch = try await Task.detached(priority: .userInitiated) {
                        guard url.isFileURL else { throw ReportRecord.Issue.unsupported }
                        let access = url.startAccessingSecurityScopedResource()
                        defer { if access { url.stopAccessingSecurityScopedResource() } }
                        let handle = try FileHandle(forReadingFrom: url)
                        defer { try? handle.close() }
                        return try ReportRecord.csv(handle.read(upToCount: 8_388_609) ?? Data())
                    }.value
                }
                try Task.checkCancellation()
                guard !batch.isEmpty else { message = "未识别到完整记录，请核对来源后重试。"; return }
                undated = Set(batch.indices.filter { batch[$0].stamp.isEmpty })
                omitted = []
                duplicates = repeated
                records = batch
                if missed > 0 { message = "已跳过 \(missed) 个未匹配到完整记录的画面。" }
            } catch is CancellationError { message = "已取消，未导入记录。" }
            catch let error as ReportRecord.Issue { message = error.localizedDescription }
            catch let error as ReportMedia.Failure { message = error.localizedDescription }
            catch { message = "无法读取所选来源，本批未导入。" }
        }
    }
}

private extension View {
    func reportSurface() -> some View {
        padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20))
    }
}
