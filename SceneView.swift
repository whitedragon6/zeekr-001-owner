import SwiftUI

struct SceneView: View {
    @ObservedObject var store:DriveStore
    let apply:(Double)->Void
    @Environment(\.dismiss) private var dismiss
    @State private var km:Double
    @State private var band=1
    @State private var draft:String?
    @FocusState private var editing:Bool
    init(store:DriveStore,distance:Double,apply:@escaping (Double)->Void) {
        self.store=store
        self.apply=apply
        _km=State(initialValue:distance>0 ? distance:30)
    }
    private var profile:DrivingScenes {store.scenes}
    private var group:Int {DrivingScenes.group(km)}
    private var motion:Double? {
        if store.isDemo {return profile.prediction(km)}
        guard km>0,let rate=store.rate,rate>0 else {return nil}
        return km/rate*store.capacity/100
    }
    private var weatherColor:Color {[.blue,.teal,.orange][band]}
    private func number(_ value:Double?,_ n:Int=2)->String {
        guard let value, value.isFinite else {return "—"}
        return value.formatted(.number.grouping(.never).precision(.fractionLength(0...n)))
    }

    var body:some View {
        NavigationStack {
            GeometryReader { geo in
                if geo.size.width>=610 {
                    HStack(alignment:.top,spacing:0) {
                        ScrollView { column { planner; if store.isDemo {temperatureCard} } }
                        ScrollView { column { if store.isDemo {contrast; evidence} else {localBasis} } }
                    }
                } else {
                    ScrollView { column { planner; if store.isDemo {temperatureCard}; if store.isDemo {contrast; evidence} else {localBasis} } }
                }
            }
            .background(LinearGradient(colors:[weatherColor.opacity(0.12),.clear],startPoint:.topLeading,endPoint:.center)
                .background(Color(uiColor:.systemGroupedBackground)).ignoresSafeArea())
            .toolbar(.hidden,for:.navigationBar)
            .safeAreaInset(edge:.top,spacing:0) {
                HStack(spacing:12) {
                    Text("场景试算").font(.title2.bold())
                    Spacer()
                    Button {dismiss()} label:{
                        Image(systemName:"xmark").font(.body.weight(.semibold)).frame(width:44,height:44)
                            .sceneGlass()
                    }.foregroundStyle(.primary).accessibilityLabel("关闭").accessibilityIdentifier("scenes.close")
                }.padding(.horizontal,18).padding(.vertical,5).background(.ultraThinMaterial)
            }
            .toolbar {
                ToolbarItemGroup(placement:.keyboard) {
                    Spacer()
                    Button("完成"){editing=false}
                }
            }
        }
    }

    private func column<Content:View>(@ViewBuilder _ body:()->Content)->some View {
        LazyVStack(spacing:14,content:body).padding(14)
            .font(.system(.body,design:.rounded)).monospacedDigit()
    }

    private var localBasis:some View {
        VStack(alignment:.leading,spacing:10) {
            Label("估算依据",systemImage:"function").font(.headline)
            Text(store.basis)
            Text("本机按每下降 1% 可行驶的公里数折算。普通月报和单次行程缺少逐日动静态拆分，无法还原演示里的温区曲线。")
                .font(.footnote).foregroundStyle(.secondary)
        }.sceneCard()
    }

    private var planner:some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Label("全天行驶用电",systemImage:"bolt.fill").font(.headline)
                Spacer()
                Text(store.isDemo ? "演示数据":"用电估算").font(.caption.weight(.medium)).foregroundStyle(.secondary)
            }
            HStack(alignment:.firstTextBaseline,spacing:5){
                Text(number(motion)).font(.system(size:42,weight:.semibold,design:.rounded))
                    .foregroundStyle(Color.accentColor).contentTransition(.numericText())
                Text("kWh").foregroundStyle(.secondary)
                Spacer()
                if let motion {Text("约 "+number(motion*100/store.capacity,1)+"% 电量").font(.subheadline)}
            }.lineLimit(1).minimumScaleFactor(0.64)
            HStack {
                Text("全天总里程")
                Spacer()
                TextField("公里",text:Binding(get:{draft ?? (km>0 ? number(km,1):"")},set:{ s in
                    let t=s.replacingOccurrences(of:",",with:".")
                    guard t.range(of:#"^[0-9]{0,4}(\.[0-9]?)?$"#,options:.regularExpression) != nil else {return}
                    draft=t;km=Double(t) ?? 0
                })).focused($editing).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                    .foregroundStyle(Color.accentColor).frame(maxWidth:90)
                    .accessibilityLabel("全天总里程")
                    .onChange(of:editing){_,focus in if !focus {draft=nil}}
                Text("km").foregroundStyle(.secondary)
            }
            HStack(spacing:6) {
                ForEach([10,30,80,200],id:\.self) { n in
                    Button {km=Double(n);editing=false;draft=nil} label:{
                        Text("\(n)").font(.subheadline.weight(.semibold))
                            .frame(maxWidth:.infinity,minHeight:39)
                            .background(km==Double(n) ? Color.accentColor:Color.accentColor.opacity(0.1),in:Capsule())
                            .foregroundStyle(km==Double(n) ? Color.white:Color.accentColor)
                    }.accessibilityLabel("\(n) 公里").accessibilityIdentifier("scenes.km.\(n)")
                }
            }
            if let motion {
                LabeledContent("折合百公里",value:number(motion*100/km)+" kWh").font(.subheadline)
                Text(store.isDemo ? "按一天内所有行程估计。电量按标称 \(store.capacityText) kWh 折算，不含静态用电。":"按 \(store.capacityText) kWh 标称容量折算。综合电耗或实测区间可能包含停放用电。")
                    .font(.caption).foregroundStyle(.secondary)
                if store.isDemo {
                Button {apply(km);dismiss()} label:{
                    Label("带入一日用电预算",systemImage:"arrow.right.circle.fill")
                        .frame(maxWidth:.infinity,minHeight:28)
                }.buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                    .accessibilityIdentifier("scenes.apply")
                }
            } else if !store.isDemo {
                Text(km>0 ? "先导入月报或填写近期参考电耗。":"请输入全天总里程。").font(.footnote)
            } else {
                Text(!profile.ready ? "有效逐日数据不足或回测未改善，暂沿用历史预算。" : "请输入 0.1 至 "+number(profile.maxKM,1)+" km 之间的里程。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }.sceneCard()
    }

    private var temperatureCard:some View {
        VStack(alignment:.leading,spacing:12){
            HStack {
                Image(systemName:["snowflake","cloud.sun.fill","sun.max.fill"][band])
                    .foregroundStyle(weatherColor).font(.title2)
                Text("上海历史气温").font(.headline)
                Spacer()
            }
            Picker("对照温区",selection:$band) {
                ForEach(0..<3,id:\.self){i in Text(DrivingScenes.bands[i]).tag(i)}
            }.pickerStyle(.segmented)
            Text(DrivingScenes.limits[band]+" · 手动对照")
                .font(.caption).foregroundStyle(.secondary)
            Text("温区只切换历史对照。离沪自驾时可按目的地日均温选择。")
                .font(.footnote).foregroundStyle(.secondary)
            credits
        }.sceneCard()
    }

    private var credits:some View {
        VStack(alignment:.leading,spacing:3) {
            Text("上海市中心 ERA5 日均温 · 2025.11–2026.11").foregroundStyle(.secondary)
            HStack {
                Link("Open-Meteo",destination:URL(string:"https://open-meteo.com/en/docs/historical-weather-api")!)
                Text("· C3S · 按日聚合").foregroundStyle(.secondary)
                Link("CC BY 4.0",destination:URL(string:"https://creativecommons.org/licenses/by/4.0/")!)
            }
        }.font(.caption2)
    }

    @ViewBuilder private var contrast:some View {
        let selected=profile.byTemperature[band]
        let cell=selected.b[group]
        VStack(alignment:.leading,spacing:13) {
            Label("同里程日对照",systemImage:"chart.bar.fill").font(.headline)
            if km>0,km<=profile.maxKM {
                Text("全天 "+DrivingScenes.distances[group]+" km  ·  kWh/100 km")
                    .font(.caption).foregroundStyle(.secondary)
                let maximum=profile.byTemperature.compactMap{$0.b[group].rate}.max() ?? 1
                ForEach(0..<3,id:\.self) { i in
                    let b=profile.byTemperature[i].b[group]
                    Button {band=i} label:{
                        HStack(spacing:9){
                            Text(DrivingScenes.bands[i]).font(.subheadline)
                            GeometryReader { g in
                                Capsule().fill(Color.secondary.opacity(0.10))
                                    .overlay(alignment:.leading) {
                                        if let rate=b.rate,maximum>0 {
                                            Capsule().fill(i==band ? weatherColor : Color.secondary.opacity(0.32))
                                                .frame(width:g.size.width*rate/maximum)
                                        }
                                    }
                            }.frame(height:9)
                            Text(number(b.rate)).font(.subheadline.weight(.semibold)).frame(width:55,alignment:.trailing)
                            Text("\(b.count) 天").font(.caption).foregroundStyle(.secondary).frame(width:45,alignment:.trailing)
                        }.frame(minHeight:32).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityIdentifier("scenes.band.\(i)")
                }
                if let rate=cell.rate {
                    LabeledContent("同温区折算",value:number(km*rate/100)+" kWh").font(.subheadline.weight(.semibold))
                } else { Text("同档不足 8 天或 60 km，暂不折算。").font(.caption).foregroundStyle(.secondary) }
            } else {Text("选择有历史样本的里程查看对照。").font(.footnote)}
            Divider()
            LabeledContent("静态用电中位数",value:number(profile.typicalParked(band),1)+" kWh/天")
                .font(.subheadline).lineLimit(1).minimumScaleFactor(0.8)
            Text("该温区共 \(selected.all.count) 个行驶日、\(profile.stationary[band].count) 个有静态值的日期。静态值单独看，不能全部归因于空调，也不额外叠加进预算。")
                .font(.caption).foregroundStyle(.secondary)
            if group==3 {
                Text("长途日可能跨城。上海日均温不能代表沿途气温，长距离也不能证明全程高速。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.sceneCard()
    }

    private var evidence:some View {
        VStack(alignment:.leading,spacing:12){
            Label("模型表现",systemImage:"waveform.path.ecg").font(.headline)
            Text("\(profile.curve.all.count) 个有效行驶日，\(profile.matched) 天匹配上海气温。")
                .font(.subheadline)
            if profile.ready {
                Text("按日里程分档，在档位交界处平滑过渡。以下比较每天动态用电的平均绝对误差，单位为度。").font(.caption).foregroundStyle(.secondary)
                ForEach(0..<2,id:\.self){i in
                    let test=i==0 ? profile.held:profile.rolling
                    LabeledContent(i==0 ? "末三个月 · \(test.n) 天":"逐月回测 · \(test.n) 天",value:number(test.before)+" → "+number(test.mae))
                        .font(.subheadline).lineLimit(1).minimumScaleFactor(0.8)
                }
                Text("以已知日里程回测，不能视为单次抵达电量精度。气温仅作历史对照。").font(.caption).foregroundStyle(.secondary)
            } else {Text("尚不足以启用全天模型。").foregroundStyle(.secondary)}
        }.sceneCard()
    }

}

private extension View {
    @ViewBuilder func sceneGlass()->some View {
        if #available(iOS 26,*) {self.glassEffect(.regular.interactive(),in:Circle())}
        else {background(.thinMaterial,in:Circle())}
    }
    func sceneCard()->some View {
        padding(16).frame(maxWidth:.infinity,alignment:.leading)
            .background(Color(uiColor:.secondarySystemGroupedBackground),in:RoundedRectangle(cornerRadius:22,style:.continuous))
    }
}
