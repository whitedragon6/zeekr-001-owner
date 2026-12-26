import SwiftUI
import Charts

extension View {
    func duoCard(_ tint:Color = .clear)->some View {
        self.frame(maxWidth:.infinity,alignment:.leading)
            .padding(17)
            .background(tint.opacity(0.12),in:RoundedRectangle(cornerRadius:25))
            .background(.regularMaterial,in:RoundedRectangle(cornerRadius:25))
            .overlay{RoundedRectangle(cornerRadius:25).stroke(.white.opacity(0.23),lineWidth:0.75)}
    }
    @ViewBuilder func duoCapsule()->some View {
        if #available(iOS 26,*) {self.glassEffect(.regular.interactive(),in:Capsule())}
        else {self.background(.regularMaterial,in:Capsule())}
    }
}

struct DuoPartPanel:View {
    let part:DuoPart
    let signals:DuoSignals
    let close:()->Void
    private var nowText:String {
        signals.statusAt?.formatted(.dateTime.month().day().hour().minute()) ?? "暂无上报时间"
    }
    private var pairs:[(String,String)] {
        let positions=["左前","右前","左后","右后"]
        let unknown="待确认"
        switch part {
        case .tyres:
            return positions.indices.map { i in
                (positions[i],signals.tyres[i].map {String(format:"%.0f kPa",$0)} ?? "未提供")
            }
        case .windows:
            return positions.indices.map { i in
                (positions[i],signals.windows[i].map {$0 ? "未关严":"已关闭"} ?? unknown)
            }
        case .lock:
            return [("车门",signals.lockInferred ? "推测已锁" : signals.locked.map {$0 ? "已锁":"未锁"} ?? unknown)]
        case .trunk:
            return [("后备箱",signals.trunkOpen.map {$0 ? "已开启":"已关闭"} ?? unknown)]
        case .charge:
            return [("充电枪",signals.plugged.map {$0 ? "已连接":"未连接"} ?? unknown)]
        case .cabin:
            return [("车内温度",signals.cabin.map {String(format:"%.1f °C",$0)} ?? "未提供")]
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:13){
            HStack {
                Label(part.rawValue,systemImage:part.symbol).font(.headline)
                Spacer()
                Button(action:close){Image(systemName:"xmark.circle.fill").font(.title2)
                    .foregroundStyle(.secondary).frame(width:44,height:44)}
                    .accessibilityLabel("收起部位详情").accessibilityIdentifier("duo.closePart")
            }
            if pairs.count==4 {
                LazyVGrid(columns:[GridItem(.flexible()),GridItem(.flexible())],alignment:.leading,spacing:14){
                    ForEach(pairs,id:\.0){entry in
                        VStack(alignment:.leading,spacing:5){
                            Text(entry.0).font(.footnote).foregroundStyle(.secondary)
                            Text(entry.1).font(.title3.weight(.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
                        }.accessibilityElement(children:.combine)
                    }
                }
            } else {
                ForEach(pairs,id:\.0){entry in
                    LabeledContent(entry.0,value:entry.1).font(.body.weight(.medium))
                }
            }
            if let note=signals.note {Text(note).font(.footnote).foregroundStyle(.secondary)}
            Text(nowText).font(.caption).foregroundStyle(.secondary)
        }.duoCard()
    }
}

struct DuoChargeCard:View {
    let signals:DuoSignals
    let points:[CarReading]
    private var samples:[CarReading] {
        guard let last=points.last else {return []}
        return Array(points.suffix(360).filter{last.at.timeIntervalSince($0.at)<=7200 && $0.at<=last.at})
    }
    private var timeLabel:String {
        guard let m=signals.remainingMinutes else {return "未提供"}
        return m<60 ? "\(m) 分钟":"\(m/60) 小时"+(m%60>0 ? " \(m%60) 分钟":"")
    }
    var body:some View {
        let rows=samples
        VStack(alignment:.leading,spacing:12){
            HStack {
                Label(signals.isCharging ? "充电中":"已接充电枪",systemImage:"bolt.fill")
                    .foregroundStyle(.teal).font(.headline)
                Spacer()
                Text(points.last.map{String(format:"%.0f%%",$0.soc)} ?? "—").font(.title2.bold())
            }
            if signals.isCharging {
                LabeledContent("估算功率",value:signals.powerKW.map{String(format:"%.1f kW",$0)} ?? "未提供")
                LabeledContent("预计剩余",value:timeLabel)
            } else { Text("等待明确的充电上报").font(.subheadline).foregroundStyle(.secondary) }
            if rows.count>1 {
                Chart {
                    ForEach(rows,id:\.at){item in
                        PointMark(x:.value("上报",item.at),y:.value("电量",item.soc))
                            .symbolSize(13).foregroundStyle(Color.teal)
                    }
                }.chartYScale(domain:0...100).chartYAxis(.hidden).chartXAxis(.hidden)
                .frame(height:60)
                HStack{
                    Text("近 2 小时电量")
                    Spacer()
                    if let first=rows.first,let last=rows.last {
                        Text(String(format:"%.0f%% → %.0f%%",first.soc,last.soc)).monospacedDigit()
                    }
                }.font(.footnote).foregroundStyle(.secondary)
            } else {Text("再收到一份上报后显示电量变化").font(.caption).foregroundStyle(.secondary)}
            if let date=signals.statusAt {
                Text("车辆上报 "+date.formatted(date:.omitted,time:.shortened)+" · 功率按电压与电流试算")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }.duoCard(.teal).accessibilityIdentifier("duo.charge")
    }
}

struct DuoRangeCard:View {
    @ObservedObject var store:DriveStore
    @Binding var reserve:Double
    let explain:()->Void
    var body:some View {
        VStack(alignment:.leading,spacing:9) {
            Button(action:explain) {
                HStack {
                    Label("预留后可行驶",systemImage:"bolt.fill").font(.headline)
                    Spacer()
                    Image(systemName:"info.circle").foregroundStyle(.secondary)
                }
            }.buttonStyle(.plain)
            HStack(alignment:.firstTextBaseline,spacing:6) {
                Text(store.estimate(reserve:reserve).map(String.init) ?? "—")
                    .font(.system(size:46,weight:.medium,design:.rounded)).monospacedDigit()
                    .contentTransition(.numericText())
                Text("km").font(.title3)
            }.lineLimit(1).minimumScaleFactor(0.65)
            Text(store.basis).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            HStack(spacing:10){
                Text("到达预留").font(.footnote).fixedSize()
                Slider(value:$reserve,in:0...100,step:1).tint(.teal)
                    .accessibilityLabel("到达预留").accessibilityValue("\(Int(reserve))%")
                    .accessibilityIdentifier("duo.reserve")
                Text("\(Int(reserve))%").monospacedDigit().font(.subheadline.bold()).frame(minWidth:45,alignment:.trailing)
            }
        }.duoCard()
    }
}

struct DuoMonthCard:View {
    @ObservedObject var store:DriveStore
    let now:Date
    let history:()->Void
    private var series:[Double?] {
        var cal=Calendar(identifier:.gregorian)
        cal.timeZone=TimeZone(identifier:"Asia/Shanghai")!
        let today=cal.startOfDay(for:now)
        var sums=[Double?](repeating:nil,count:14)
        let first=cal.date(byAdding:.day,value:-13,to:today)!
        var last:CarReading?
        for item in store.journey.points.reversed() {
            if item.at<first {break}
            defer {last=item}
            guard let next=last,next.at<=now,cal.isDate(item.at,inSameDayAs:next.at),
                  let a=item.odometer,let b=next.odometer else {continue}
            let dt=next.at.timeIntervalSince(item.at)
            guard (1...600).contains(dt),b>=a,b-a<=180*dt/3600 else {continue}
            let n=Int(cal.startOfDay(for:item.at).timeIntervalSince(first)/86400)
            if sums.indices.contains(n){sums[n]=(sums[n] ?? 0)+b-a}
        }
        return sums
    }
    var body:some View {
        let month=store.monthlyDistance(at:now)
        let bars=series
        let peak=max(1,bars.compactMap{$0}.max() ?? 1)
        Button(action:history){
            VStack(alignment:.leading,spacing:11){
                HStack {
                    Label(month.partial && month.km != nil ? "本月已记录":"本月里程",systemImage:"chart.xyaxis.line")
                        .font(.headline)
                    Spacer()
                    Image(systemName:"chevron.right").foregroundStyle(.secondary)
                }
                HStack(alignment:.firstTextBaseline,spacing:5){
                    Text(month.km.map{$0.formatted(.number.precision(.fractionLength(0...1)))} ?? "—")
                        .font(.system(size:31,weight:.medium,design:.rounded)).monospacedDigit()
                    Text("km")
                }
                if bars.compactMap({$0}).count>=2 {
                    HStack(alignment:.bottom,spacing:5){
                        ForEach(bars.indices,id:\.self){ i in
                            RoundedRectangle(cornerRadius:4)
                                .fill(bars[i] == nil ? Color.secondary.opacity(0.2) : Color.teal.opacity(i==13 ? 1:0.75))
                                .frame(height:bars[i].map{max(3,44*$0/peak)} ?? 1)
                        }
                    }.accessibilityHidden(true)
                    Text("近 14 天观测里程 · 空缺日未计入").font(.caption2).foregroundStyle(.secondary)
                } else {Text("查看能耗与历史行程").font(.footnote).foregroundStyle(.secondary)}
            }.duoCard()
        }.buttonStyle(.plain)
    }
}
