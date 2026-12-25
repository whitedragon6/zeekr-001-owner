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
                LabeledContent("手机直连读取",value:stamp(car.checked))
            } else {
                LabeledContent("Mac 读取",value:stamp(car.checked))
                LabeledContent("手机收到",value:stamp(batch.received))
            }
        }
        Text(store.syncHint).font(.footnote).foregroundStyle(.secondary)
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
        return String(format:"%.0f / %.0f kPa",tyres[index],tyres[index+1])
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
