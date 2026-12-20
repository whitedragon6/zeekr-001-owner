import SwiftUI

// Fictional readings for the first-launch preview. No vehicle or service connection.
struct VehicleCenter: View {
    @Environment(\.dismiss) private var dismiss
    static let front="255 / 257 kPa"
    static let rear="259 / 261 kPa"
    static let cabin="21.5 °C"

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("前轮",value:Self.front)
                    LabeledContent("后轮",value:Self.rear)
                } header: {Text("胎压演示 · 左 / 右")}
                Section("座舱与补能") {
                    LabeledContent("车内温度",value:Self.cabin)
                    LabeledContent("充电状态",value:"未连接")
                }
                Text("这里展示的是虚构的车辆读数。车主版不能读取实车状态。请在车内或极氪 App 核对。")
                    .font(.footnote).foregroundStyle(.secondary)
            }.navigationTitle("车况演示").navigationBarTitleDisplayMode(.inline)
                .toolbar {ToolbarItem(placement:.confirmationAction){Button("完成"){dismiss()}}}
        }
    }
}
