import SwiftUI

struct SyncTimes:View {
    @ObservedObject var store:DriveStore
    private func stamp(_ date:Date)->String {
        date.formatted(.dateTime.month(.defaultDigits).day().hour().minute().second())
    }
    var body:some View {
        if let car=store.latest,let batch=store.synced {
            LabeledContent("车辆上报",value:stamp(car.at))
            if store.phoneHistory {
                LabeledContent("手机上次查询成功",value:stamp(store.phoneChecked ?? car.checked))
                if let duration=store.phoneDurationMS {
                    LabeledContent("上次直连耗时",value:duration<1000 ? "\(duration) ms":String(format:"%.1f 秒",Double(duration)/1000))
                }
                if let last=PhoneRefresh.lastCompleted {LabeledContent("后台上次检查",value:stamp(last))}
            } else {
                LabeledContent("Mac 读取",value:stamp(car.checked))
                LabeledContent("手机收到",value:stamp(batch.received))
            }
        }
        if let error = store.syncError {
            Label(error, systemImage:"exclamationmark.circle").font(.footnote).foregroundStyle(.orange)
        } else {
            Text(store.syncHint).font(.footnote).foregroundStyle(.secondary)
        }
        if store.phoneLinked && store.connected && !store.phoneNeedsLogin && store.phoneAvailable {
            if !store.syncing, let retry = store.phoneRetryAt, retry > .now {
                TimelineView(.periodic(from:.now,by:1)) { tick in
                    if retry > tick.date {
                        let seconds = Int(ceil(retry.timeIntervalSince(tick.date)))
                        Label("\(seconds) 秒后可重试",systemImage:"clock").monospacedDigit().foregroundStyle(.secondary)
                    } else {refresh}
                }
            } else {refresh}
        }
    }
    private var refresh:some View {
        Button("刷新车况"){Task{await store.refreshOwner()}}.disabled(store.syncing)
    }
}

struct VehicleCenter: View {
    @ObservedObject var store:DriveStore
    @Environment(\.dismiss) private var dismiss
    static let front="255 / 257 kPa"
    static let rear="259 / 261 kPa"
    static let cabin="21.5 °C"
    private func pressures(_ index:Int)->String {
        guard let tyres=store.synced?.tyres, tyres.count==4 else {return "未提供"}
        return "\(Int(tyres[index].rounded())) / \(Int(tyres[index+1].rounded())) kPa"
    }

    var body: some View {
        NavigationStack {
            List {
                if !store.isDemo {Section("上次快照"){SyncTimes(store:store)}}
                Section {
                    LabeledContent("前轮",value:store.isDemo ? Self.front:pressures(0))
                    LabeledContent("后轮",value:store.isDemo ? Self.rear:pressures(2))
                } header: {Text("胎压 · 左 / 右")}
                Section("座舱") {
                    LabeledContent("车内温度",value:store.isDemo ? Self.cabin:
                        (store.synced?.cabin.map{String(format:"%.1f °C",$0)} ?? "未提供"))
                }
                Text(store.isDemo ? "本页使用演示数据，连接车辆后显示最近一次上报。" : "仅展示该次快照附带的读数，舱温测量时间可能更早。请以车辆和极氪 App 为准。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .refreshable {if !store.isDemo {await store.refreshOwner()}}
            .navigationTitle(store.isDemo ? "车况演示":"车况中心").navigationBarTitleDisplayMode(.inline)
            .toolbar {ToolbarItem(placement:.confirmationAction){Button("完成"){dismiss()}}}
        }
    }
}
