import SwiftUI
import UIKit
import LocalAuthentication

// The native UI is the only source of a request. Neither vehicle snapshots,
// the embedded tools, nor incoming URLs can select or run a shortcut.
enum CabinSeat: String, CaseIterable, Identifiable {
    case driver = "主驾", passenger = "副驾", left = "二排左", right = "二排右"
    var id: String { rawValue }
}

enum CarAction: Hashable, Identifiable {
    case lock, unlock, flash, horn
    case status, airOn, airOff, wheelOn, wheelOff, sentryOn, sentryOff, chargeStart, chargeStop
    case heat(CabinSeat), ventilate(CabinSeat), heatOff, fanOff

    static var all: [Self] {
        [.status, .lock, .unlock, .flash, .horn, .airOn, .airOff, .wheelOn, .wheelOff] +
        CabinSeat.allCases.flatMap { [Self.heat($0), .ventilate($0)] } +
        [.heatOff, .fanOff, .sentryOn, .sentryOff, .chargeStart, .chargeStop]
    }

    // Each entry names exactly one user-created shortcut, with fixed parameters.
    var spec: (id: String, label: String, official: String, option: String?) {
        switch self {
        case .lock: ("lock", "车辆上锁", "车辆解锁/上锁", "上锁")
        case .unlock: ("unlock", "车辆解锁", "车辆解锁/上锁", "解锁")
        case .flash: ("flash", "闪灯寻车", "车辆闪灯/闪灯鸣笛", "闪灯")
        case .horn: ("horn", "闪灯鸣笛寻车", "车辆闪灯/闪灯鸣笛", "闪灯鸣笛")
        case .status: ("status", "查看车辆状态", "查看车辆状态", nil)
        case .airOn: ("airOn", "打开空调", "打开/关闭空调", "打开")
        case .airOff: ("airOff", "关闭空调", "打开/关闭空调", "关闭")
        case .wheelOn: ("wheelOn", "打开方向盘加热", "打开/关闭方向盘加热", "打开")
        case .wheelOff: ("wheelOff", "关闭方向盘加热", "打开/关闭方向盘加热", "关闭")
        case .sentryOn: ("sentryOn", "打开哨兵模式", "打开/关闭哨兵模式", "打开")
        case .sentryOff: ("sentryOff", "关闭哨兵模式", "打开/关闭哨兵模式", "关闭")
        case .chargeStart: ("chargeStart", "开始充电", "开始/停止充电", "开始")
        case .chargeStop: ("chargeStop", "停止充电", "开始/停止充电", "停止")
        case .heat(let seat): ("heat." + seat.rawValue, "打开" + seat.rawValue + "座椅加热", "打开座椅加热", seat.rawValue)
        case .ventilate(let seat): ("vent." + seat.rawValue, "打开" + seat.rawValue + "座椅通风", "打开座椅通风", seat.rawValue)
        case .heatOff: ("heatOff", "关闭座椅加热", "关闭座椅加热/通风", "加热")
        case .fanOff: ("fanOff", "关闭座椅通风", "关闭座椅加热/通风", "通风")
        }
    }

    var id: String { spec.id }
    var label: String { spec.label }
    var shortcut: String {
        // Existing v1 associations must never be silently pointed at a different shortcut.
        let legacy=UserDefaults.standard.stringArray(forKey:"owner.manualActions.v1") ?? []
        return (legacy.contains(id) ? "001 · " : "极氪车主手记 · ") + label
    }
    var note: String {
        switch self {
        case .lock: "请先确认车内人员安全。完成后请在极氪 App 核实门锁。"
        case .unlock: "将解除车辆门锁。请在车辆附近、确认停妥时使用，随后需通过手机身份验证。"
        case .flash: "仅闪灯，不鸣笛。请确认车辆已停妥。"
        case .horn: "将闪灯并鸣笛，请确认车辆停妥且环境允许。"
        case .chargeStart: "请先确认充电枪已连接、充电条件及费用。"
        case .chargeStop: "可能中断正在进行的充电，并影响出发电量。"
        case .sentryOff: "关闭后，车辆将不再通过哨兵模式监控周边。"
        case .sentryOn: "请留意停车环境和额外耗电。"
        case .heatOff, .fanOff: "此动作不区分座位，关闭范围由车辆决定。"
        case .heat, .wheelOn: "请确认相关座位适合加热。"
        case .status: "仅交给官方动作查看，不会把结果导入「极氪车主手记」。"
        default: "请在停车时使用，并核对车辆和车内人员情况。"
        }
    }

    var parkedOnly:Bool {
        switch self {case .lock,.unlock,.flash,.horn:true;default:false}
    }
    @MainActor func blocked(in store:DriveStore)->Bool {
        guard parkedOnly, !store.isDemo, let snapshot=store.synced,
              let last=snapshot.readings.last,(0...900).contains(Date().timeIntervalSince(last.at)),
              let fields=snapshot.signals else {return false}
        return (fields["speed"] ?? 0)>0 || fields["gearAutoStatus"]==1 || fields["gearAutoStatus"]==3
    }
    var editorURL: URL? {
        var parts=URLComponents()
        parts.scheme="shortcuts"
        parts.host="open-shortcut"
        parts.queryItems=[URLQueryItem(name:"name",value:shortcut)]
        return parts.url
    }
}

// The callback only describes the shortcut. Never use its output as vehicle data.
struct ShortcutRun {
    enum Outcome:String,CaseIterable {case success,cancel,error}
    let id=UUID()
    let action:CarAction
    let started:Date
    let previous:Date?
    let vehicle:String?
    private(set) var outcome:Outcome?
    var request:URL? {
        var url=URLComponents()
        url.scheme="shortcuts"
        url.host="x-callback-url"
        url.path="/run-shortcut"
        url.queryItems=[URLQueryItem(name:"name",value:action.shortcut)] + Outcome.allCases.map {
            URLQueryItem(name:"x-"+$0.rawValue,value:"xingzhi001owner://control-return/"+id.uuidString+"/"+$0.rawValue)
        }
        return url.url
    }
    mutating func accept(_ url:URL,now:Date) -> Bool {
        guard waiting(at:now),
              url.absoluteString.utf8.count<=16000, let parts=URLComponents(url:url,resolvingAgainstBaseURL:false),
              parts.scheme=="xingzhi001owner", parts.host=="control-return", parts.user==nil,parts.password==nil,
              parts.port==nil,parts.fragment==nil,
              let event=Outcome.allCases.first(where:{parts.percentEncodedPath=="/"+id.uuidString+"/"+$0.rawValue})
        else {return false}
        if let fields=parts.queryItems {
            let allowed=event == .success ? "result" : "errorMessage"
            guard event != .cancel, fields.count==1,fields[0].name==allowed else {return false}
        }
        outcome=event
        return true
    }
    func waiting(at date:Date)->Bool {
        outcome==nil && (0...90).contains(date.timeIntervalSince(started))
    }
    var canCheck:Bool {
        switch action {case .lock,.unlock,.chargeStart,.chargeStop,.airOn,.airOff:true;default:false}
    }
    // Leave room for a ten-minute parked poll and the next foreground refresh.
    func inWindow(_ date:Date)->Bool {(0...900).contains(date.timeIntervalSince(started))}
}

// Only actions manually checked on this device can be prepared or confirmed.
struct ControlConsent {
    var known: Set<String>
    private(set) var pending: CarAction?
    private(set) var preparedAt: TimeInterval = 0
    private var lastRequest: TimeInterval?

    init(names: [String]) {
        known=Set(names).intersection(CarAction.all.map(\.id))
    }
    mutating func prepare(_ action: CarAction, at time: TimeInterval, isDemo:Bool) -> Bool {
        pending=nil
        guard !isDemo, known.contains(action.id), !cooling(at:time) else {return false}
        pending=action
        preparedAt=time
        return true
    }
    func cooling(at time:TimeInterval)->Bool {
        guard let lastRequest else {return false}
        return time-lastRequest < 10
    }
    mutating func cancel(){ pending=nil }
    mutating func confirm(_ action: CarAction, at time: TimeInterval, foreground:Bool, isDemo:Bool) -> Bool {
        defer{pending=nil}
        guard !isDemo, foreground, pending==action, known.contains(action.id),
              (0...45).contains(time-preparedAt), !cooling(at:time) else {return false}
        lastRequest=time
        return true
    }
}

// Editing a home position only changes its label and target, never the shortcut consent.
struct HomeActions {
    static let initial:[CarAction] = [.airOn,.airOff,.lock,.unlock,.horn]
    private(set) var actions:[CarAction]
    init(ids:[String]) {
        let restored=ids.compactMap { id in CarAction.all.first{$0.id==id} }
        actions = ids.count==Self.initial.count && Set(restored).count==Self.initial.count ? restored:Self.initial
    }
    mutating func replace(_ index:Int,with action:CarAction) {
        guard actions.indices.contains(index) else {return}
        if let old=actions.firstIndex(of:action) {actions.swapAt(index,old)}
        else {actions[index]=action}
    }
}

private extension CarAction {
    var compactLabel:String {
        switch self {
        case .lock:"上锁"
        case .unlock:"解锁"
        case .flash:"闪灯寻车"
        case .horn:"鸣笛寻车"
        case .status:"查车况"
        case .airOn:"开空调"
        case .airOff:"关空调"
        case .wheelOn:"方向盘加热"
        case .wheelOff:"关方向盘加热"
        case .sentryOn:"开哨兵"
        case .sentryOff:"关哨兵"
        case .chargeStart:"开始充电"
        case .chargeStop:"停止充电"
        case .heat(let seat):seat.rawValue+"加热"
        case .ventilate(let seat):seat.rawValue+"通风"
        case .heatOff:"关座椅加热"
        case .fanOff:"关座椅通风"
        }
    }
    var symbol:String {
        switch self {
        case .lock:"lock.fill"
        case .unlock:"lock.open"
        case .flash:"light.beacon.max"
        case .horn:"speaker.wave.2.fill"
        case .status:"car.side.fill"
        case .airOn:"fan.fill"
        case .airOff:"power"
        case .wheelOn,.wheelOff:"steeringwheel"
        case .heat,.heatOff:"heat.waves"
        case .ventilate,.fanOff:"wind"
        case .sentryOn,.sentryOff:"shield.lefthalf.filled"
        case .chargeStart:"bolt.fill"
        case .chargeStop:"stop.circle"
        }
    }
}

@MainActor final class ControlRelay:ObservableObject {
    private static let key="owner.manualActions.v2"
    @Published private(set) var consent=ControlConsent(names:UserDefaults.standard.stringArray(forKey:key) ?? UserDefaults.standard.stringArray(forKey:"owner.manualActions.v1") ?? [])
    @Published var result: String?
    @Published private(set) var opening=false
    private var now:TimeInterval { ProcessInfo.processInfo.systemUptime }

    @Published private var run:ShortcutRun?
    @Published private var observed:String?
    private var checking:Task<Void,Never>?
    private var checkedID:UUID?
    var hasMessage:Bool {run != nil || result != nil}

    func clearReceipt() {
        checking?.cancel()
        checking=nil;checkedID=nil;observed=nil;run=nil;result=nil
    }
    func receiveReturn(_ url:URL,store:DriveStore) {
        guard !store.isDemo,var current=run,current.vehicle==store.synced?.vehicle,
              current.accept(url,now:Date()) else {return}
        UserDefaults.standard.set(current.started.timeIntervalSince1970+10,forKey:Self.delayKey)
        run=current;result=nil
        foreground(store)
    }
    func foreground(_ store:DriveStore) {
        guard let flight=run,flight.outcome == .success,flight.canCheck,flight.inWindow(Date()),
              !store.isDemo,store.connected,let vehicle=flight.vehicle,store.synced?.vehicle==vehicle,
              UIApplication.shared.applicationState == .active else {return}
        recordObservation(store)
        guard store.phoneLinked,checkedID != flight.id,observed==nil else {return}
        checkedID=flight.id
        checking=Task { [weak self,weak store] in
            guard let self,let store,!Task.isCancelled,self.run?.id==flight.id,
                  store.synced?.vehicle==vehicle,store.connected,store.phoneLinked,!store.isDemo else {return}
            await store.refreshAfterControl(started:flight.started)
            if !Task.isCancelled,self.run?.id==flight.id {self.recordObservation(store)}
        }
    }
    func recordObservation(_ store:DriveStore) {
        let now=Date()
        guard let run,run.outcome == .success,run.canCheck,run.inWindow(now),
              store.connected,!store.isDemo,store.syncError==nil,
              let id=run.vehicle,store.synced?.vehicle==id,let point=store.synced?.readings.last,
              point.at>run.started,point.at>(run.previous ?? .distantPast),
              point.at<=point.checked,point.checked<=now,now.timeIntervalSince(point.at)<=180 else {return}
        let state=DuoSignals(store:store,now:now)
        guard state.statusAt==point.at else {return}
        let status:String
        switch run.action {
        case .lock,.unlock:
            guard !state.lockInferred,let locked=state.locked else {return}
            status=locked ? "已锁":"未锁"
        case .airOn,.airOff:
            guard let stamp=store.synced?.signals?["temperatureUpdateTime"],stamp>run.started.timeIntervalSince1970*1000,
                  stamp<=point.checked.timeIntervalSince1970*1000,let cabin=state.cabin else {return}
            status="舱温 "+cabin.formatted(.number.precision(.fractionLength(0...1)))+" °C，空调开关待核实"
        case .chargeStart,.chargeStop:
            guard let plugged=state.plugged else {return}
            status=state.isCharging ? "正在充电":(plugged ? "已插枪，未充电":"未连接充电枪")
        default:return
        }
        observed=point.at.formatted(date:.omitted,time:.standard)+" 车端上报 · "+status
    }
    func message(in store:DriveStore,now:Date)->String? {
        if let result {return result}
        guard let run else {return nil}
        let name=run.action.compactLabel
        switch run.outcome {
        case .cancel:return name+" · 快捷指令已取消"
        case .error:return name+" · 快捷指令报错，请在极氪核对"
        case nil:
            if let remaining=waitSeconds(now) {return name+" · 已交给快捷指令，等待返回（\(remaining) 秒）"}
            return name+" · 未收到回执，请在极氪核对"
        case .success:
            guard run.canCheck,store.connected,let id=run.vehicle,store.synced?.vehicle==id else {
                return name+" · 快捷指令已返回，车端结果请在极氪核对"
            }
            if let observed {return name+" · "+observed}
            if !run.inWindow(now) {return name+" · 未收到可核对的上报，请在极氪核对"}
            return name+(store.syncError==nil ? " · 快捷指令已返回，等待车辆新上报":" · 同步受阻，车端结果待核对")
        }
    }

    func marked(_ item:CarAction)->Bool {consent.known.contains(item.id)}
    func mark(_ item: CarAction, _ enabled: Bool, store:DriveStore) {
        guard !store.isDemo, !opening else {return}
        if !waiting {clearReceipt()}
        consent.cancel()
        if enabled {consent.known.insert(item.id)}else{consent.known.remove(item.id)}
        UserDefaults.standard.set(consent.known.sorted(),forKey:Self.key)
        if !waiting {result=enabled ? "已关联「"+item.label+"」，尚未运行。" : "已取消关联，系统中的快捷指令保留。"}
    }
    func prepare(_ item:CarAction,store:DriveStore)->Bool {
        guard canDispatch() else {return false}
        if item.blocked(in:store) {
            result="上次车况有车速或在挡信号，请停妥并更新后再试。";return false
        }
        return consent.prepare(item,at:now,isDemo:store.isDemo)
    }
    func cancel(){consent.cancel()}

    private static let delayKey="controls.waitUntil.v1"
    private var waiting:Bool {run?.waiting(at:Date())==true}

    // An anonymous expiry is enough to block re-entry after a process restart.
    // Never persist the selected action, callback URL, shortcut output or vehicle.
    private func canDispatch()->Bool {
        if opening || waiting {return false}
        let remaining=UserDefaults.standard.double(forKey:Self.delayKey)-Date().timeIntervalSince1970
        if consent.cooling(at:now) || (remaining>0 && remaining<=90) {
            if run==nil {result="刚刚请求了车控，请先在极氪核对结果。"}
            return false
        }
        return true
    }
    private func dispatch(_ flight:ShortcutRun,to url:URL) {
        run=flight
        let time=Date().timeIntervalSince1970
        UserDefaults.standard.set(time+90,forKey:Self.delayKey)
        UIApplication.shared.open(url,options:[:]) { [weak self] opened in
            guard let self,self.run?.id==flight.id,self.run?.outcome==nil else {return}
            if !opened {
                UserDefaults.standard.set(time+10,forKey:Self.delayKey)
                self.clearReceipt()
                self.result="未打开快捷指令，请检查系统 App 和指令名称。"
            }
        }
    }
    func waitSeconds(_ date:Date)->Int? {
        guard let run,run.waiting(at:date) else {return nil}
        return max(1,Int(ceil(90-date.timeIntervalSince(run.started))))
    }
    private var authentication:LAContext?
    func stopAuthentication(){authentication?.invalidate();authentication=nil}
    func perform(_ item:CarAction,store:DriveStore) {
        let until=consent.preparedAt+45
        if item.blocked(in:store) {
            cancel();result="上次车况有车速或在挡信号，停妥并更新后再试。";return
        }
        guard canDispatch() else {cancel();return}
        guard consent.confirm(item,at:now,foreground:UIApplication.shared.applicationState == .active,isDemo:store.isDemo)
        else {result="确认已失效，请重新选择操作。";return}
        #if targetEnvironment(simulator)
        result="模拟器演练完成，没有调用快捷指令。"
        #else
        opening=true
        clearReceipt()
        let vehicle=store.synced?.vehicle
        Task {
            defer {opening=false}
            guard !store.isDemo, UIApplication.shared.applicationState == .active else {
                result="已取消，未运行快捷指令。";return
            }
            if item == .unlock {
                let context=LAContext()
                authentication=context
                defer {authentication=nil; context.invalidate()}
                let ok=try? await context.evaluatePolicy(.deviceOwnerAuthentication,
                    localizedReason:"核验身份后，将尝试运行你关联的车辆解锁快捷指令。")
                guard ok==true,authentication===context else {result="未通过身份验证，未请求解锁。";return}
                if UIApplication.shared.applicationState == .inactive {try? await Task.sleep(for:.milliseconds(300))}
                guard authentication===context else {result="解锁已取消。";return}
            }
            guard UIApplication.shared.applicationState == .active, now<=until,marked(item),
                  !store.isDemo,!item.blocked(in:store),store.synced?.vehicle==vehicle else {
                result="确认过期或车辆状态变化，未运行快捷指令。";return
            }
            let flight=ShortcutRun(action:item,started:Date(),previous:store.latest?.at,vehicle:vehicle)
            guard let url=flight.request else {result="无法创建快捷指令请求。";return}
            dispatch(flight,to:url)
        }
        #endif
    }
}

private struct ControlRequest {
    var setup:CarAction?
    var selected:CarAction?
    var demoNotice=false
    @MainActor mutating func begin(_ item:CarAction,relay:ControlRelay,store:DriveStore) {
        guard !store.isDemo else {relay.cancel();demoNotice=true;return}
        if !relay.marked(item) {setup=item}
        else if relay.prepare(item,store:store) {selected=item}
    }
}

private struct ControlPrompt:ViewModifier {
    @ObservedObject var relay:ControlRelay
    @ObservedObject var store:DriveStore
    @Binding var prompt:ControlRequest
    @Environment(\.scenePhase) private var phase

    func body(content:Content)->some View {
        content
            .sheet(item:$prompt.setup){item in ShortcutSetup(item:item,relay:relay,store:store)}
            .alert("演示模式",isPresented:$prompt.demoNotice) {
                Button("知道了",role:.cancel){}
            } message:{
                Text("这里只预览车控按钮，不会运行或关联快捷指令。请连接车辆后再配置。")
            }
            .alert(prompt.selected.map{$0.label+"？"} ?? "确认操作",isPresented:Binding(get:{prompt.selected != nil},set:{if !$0 {prompt.selected=nil}}),presenting:prompt.selected){item in
                Button("取消",role:.cancel){relay.cancel()}
                Button("检查配置"){relay.cancel();prompt.setup=item}
                Button("已停妥，确认运行",role:[CarAction.sentryOff,.chargeStop,.unlock,.horn].contains(item) ? .destructive:nil){relay.perform(item,store:store)}
                    .disabled(store.isDemo || item.blocked(in:store))
            }message:{item in
                Text("将运行「"+item.shortcut+"」。请核对指令内容和极氪 App 当前所选车辆。请先确认已停妥，车端结果以极氪 App 为准。\n"+item.note)
            }
            .onChange(of:store.isDemo){_,_ in
                prompt=ControlRequest();relay.cancel();relay.stopAuthentication();relay.clearReceipt()
            }
            .onChange(of:phase){_,next in
                if next != .active {prompt.selected=nil;relay.cancel()}
                if next == .background {relay.stopAuthentication()}
            }
            .onDisappear {relay.stopAuthentication();if prompt.selected != nil {prompt.selected=nil;relay.cancel()}}
    }
}


private struct ControlReceipt:View {
    @ObservedObject var relay:ControlRelay
    @ObservedObject var store:DriveStore
    var body:some View {
        TimelineView(.periodic(from:.now,by:relay.waitSeconds(Date())==nil ? 10:1)) { tick in
            if let message=relay.message(in:store,now:tick.date) {
                let pending=relay.waitSeconds(tick.date) != nil
                HStack(spacing:8) {
                    Image(systemName:pending ? "hourglass":"info.circle").foregroundStyle(Color.accentColor)
                    Text(message).font(.footnote).frame(maxWidth:.infinity,alignment:.leading)
                    if !pending {
                        Button(action:relay.clearReceipt){Image(systemName:"xmark.circle.fill").frame(width:36,height:36)}
                            .foregroundStyle(.secondary).accessibilityLabel("收起操作提示")
                    }
                }.padding(.leading,5)
            }
        }
    }
}

struct HomeControls:View {
    @ObservedObject var relay:ControlRelay
    @ObservedObject var store:DriveStore
    var floating=false
    let openAll:()->Void
    @State private var prompt=ControlRequest()
    @State private var editing=false
    @State private var home=HomeActions(ids:UserDefaults.standard.stringArray(forKey:"garage.actions") ?? [])
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceTransparency) private var opaque

    private func edit() {
        if store.isDemo {prompt.demoNotice=true} else {editing=true}
    }

    private func floatingLabel(_ label:String,symbol:String,add:Bool=false)->some View {
        VStack(spacing:5) {
            Image(systemName:symbol).font(.system(size:24,weight:.medium)).frame(height:28)
            Text(label).font(.footnote.weight(.medium))
                .lineLimit(label.count<=4 && !typeSize.isAccessibilitySize ? 1:2)
                .multilineTextAlignment(.center).minimumScaleFactor(0.75)
        }
        .frame(minWidth:44,maxWidth:.infinity,minHeight:66)
        .overlay(alignment:.topTrailing) {
            if add {
                Image(systemName:"plus.circle").font(.system(size:11,weight:.semibold))
                    .foregroundStyle(.secondary).padding(.top,2)
            }
        }
        .contentShape(Rectangle())
    }

    @ViewBuilder private var actions:some View {
        ForEach(home.actions){item in
            let ready = !store.isDemo && relay.marked(item)
            Button {prompt.begin(item,relay:relay,store:store)} label:{
                if floating {
                    floatingLabel(item.compactLabel, symbol:item.symbol, add:!ready && !store.isDemo)
                } else {
                    VStack(spacing:7) {
                        Image(systemName:item.symbol).font(.system(size:21,weight:.medium))
                            .foregroundStyle(Color.accentColor).frame(height:23)
                        Text(item.compactLabel).font(.footnote.weight(.medium)).foregroundStyle(.primary)
                            .lineLimit(typeSize.isAccessibilitySize ? 2:1).minimumScaleFactor(0.72)
                    }.padding(.horizontal,3).frame(maxWidth:.infinity,minHeight:64)
                        .background(Color.accentColor.opacity(0.075),in:RoundedRectangle(cornerRadius:17,style:.continuous))
                        .overlay(alignment:.topTrailing) {
                            if !ready && !store.isDemo {
                                Image(systemName:"plus.circle").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                                    .padding(5)
                            }
                        }
                        .contentShape(Rectangle())
                }
            }.buttonStyle(.plain).disabled(relay.opening)
                .accessibilityIdentifier("garage.action."+item.id)
                .accessibilityLabel(item.label)
                .accessibilityValue(store.isDemo ? "仅演示":ready ? "已关联，点击后需确认":"配置快捷指令")
        }
        if floating {
            Menu {
                Button(action:openAll) {Label("全部车控",systemImage:"square.grid.2x2")}
                    .accessibilityIdentifier("garage.controls")
                Button(action:edit) {Label("编辑常用车控",systemImage:"slider.horizontal.3")}
                    .accessibilityIdentifier("garage.edit")
            } label:{
                floatingLabel("更多",symbol:"ellipsis")
            }
            .menuIndicator(.hidden).buttonStyle(.plain)
            .accessibilityLabel("全部车控与编辑").accessibilityIdentifier("garage.more")
        }
    }

    @ViewBuilder private var background:some View {
        let shape=RoundedRectangle(cornerRadius:floating ? 30:24,style:.continuous)
        if !floating {
            shape.fill(.regularMaterial)
        } else if opaque {
            shape.fill(Color(uiColor:.secondarySystemBackground))
        } else if #available(iOS 26,*) {
            Color.clear.glassEffect(.regular,in:shape)
        } else {
            shape.fill(.regularMaterial).overlay(shape.strokeBorder(.white.opacity(0.22)))
        }
    }

    var body:some View {
        VStack(spacing:floating ? 3:7) {
            if !floating {
                HStack(spacing:14) {
                    Text("常用车控").font(.headline)
                    Spacer()
                    Button(action:edit) {
                        Image(systemName:"slider.horizontal.3").frame(width:40,height:40)
                    }.accessibilityLabel("编辑常用车控").accessibilityIdentifier("garage.edit")
                    Button(action:openAll){
                        HStack(spacing:4){Text("全部车控");Image(systemName:"chevron.right").font(.caption.bold())}
                            .font(.subheadline.weight(.medium)).frame(minHeight:40)
                    }.accessibilityLabel("车辆控制").accessibilityIdentifier("garage.controls")
                }.padding(.horizontal,5)
            }
            if floating && typeSize.isAccessibilitySize {
                ScrollView(.horizontal) {
                    HStack(spacing:10) {actions}
                }
            } else {
                let columns=floating ? home.actions.count+1:(typeSize.isAccessibilitySize ? 2:home.actions.count)
                LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:floating ? 2:8),count:columns),spacing:8) {
                    actions
                }
            }
            if store.isDemo {
                Label("演示模式 · 不运行快捷指令",systemImage:"info.circle")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if relay.hasMessage {ControlReceipt(relay:relay,store:store).accessibilityIdentifier("garage.receipt")}
        }
        .padding(.horizontal,floating ? 9:13).padding(.top,floating ? 7:4).padding(.bottom,floating ? 7:12)
        .background {background}
        .onAppear {
            let saved=HomeActions(ids:UserDefaults.standard.stringArray(forKey:"garage.actions") ?? [])
            if home.actions != saved.actions {home=saved}
        }
        .sheet(isPresented:$editing) {
            HomeControlEditor(draft:home) { new in
                guard !store.isDemo else {return}
                home=new
                UserDefaults.standard.set(new.actions.map(\.id),forKey:"garage.actions")
            }
        }
        .modifier(ControlPrompt(relay:relay,store:store,prompt:$prompt))
    }
}

private struct HomeControlEditor:View {
    @State var draft:HomeActions
    let save:(HomeActions)->Void
    @Environment(\.dismiss) private var dismiss
    var body:some View {
        NavigationStack {
            List {
                Section {
                    ForEach(draft.actions.indices,id:\.self){i in
                        Picker(selection:Binding(get:{draft.actions[i]},set:{ draft.replace(i,with:$0) })) {
                            ForEach(CarAction.all){item in Text(item.label).tag(item)}
                        } label:{Text("位置 \(i+1)")}
                            .pickerStyle(.navigationLink).accessibilityIdentifier("garage.slot.\(i)")
                    }
                } header:{Text("从左到右")} footer:{
                    Text("选择已有的动作会交换两个位置。加号表示需要先配置系统快捷指令。配置和编辑不会执行车控。")
                }
                Button("恢复默认排列"){draft=HomeActions(ids:[])}
            }
            .navigationTitle("编辑常用车控").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction){Button("取消"){dismiss()}}
                ToolbarItem(placement:.confirmationAction){
                    Button("保存"){save(draft);dismiss()}.accessibilityIdentifier("garage.save")
                }
            }
        }
    }
}

struct ControlPanel: View {
    @ObservedObject var relay:ControlRelay
    @ObservedObject var store:DriveStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State private var seat:CabinSeat = .driver
    @State private var prompt=ControlRequest()
    @State private var managing=false
    private var accent:Color {scheme == .dark ? Color(red:0.48,green:0.81,blue:1):Color(red:0,green:0.34,blue:0.71)}
    private var configured:Int {relay.consent.known.count}

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                let wide = geo.size.width >= 604
                if wide {
                    HStack(alignment:.top,spacing:16) {
                        ScrollView {VStack(spacing:16){summary; access; climate; seats}.padding(.vertical,10)}
                        ScrollView {VStack(spacing:16){power; protection; configuration}.padding(.vertical,10)}
                    }.padding(.horizontal,18)
                }else{
                    ScrollView {
                        VStack(spacing:14) {summary; access; climate; seats; power; protection; configuration}
                            .padding(.horizontal,16).padding(.vertical,10)
                    }
                }
            }
            .background(Color(uiColor:.systemGroupedBackground).ignoresSafeArea())
            .navigationTitle("车辆控制")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar{
                ToolbarItem(placement:.cancellationAction){
                    Button {dismiss()}label:{Image(systemName:"xmark")}.accessibilityLabel("返回座驾").accessibilityIdentifier("control.close")
                }
                if !store.isDemo {
                    ToolbarItem(placement:.primaryAction){
                        Button{managing=true}label:{Image(systemName:"slider.horizontal.3")}.accessibilityLabel("管理快捷指令")
                    }
                }
            }
            .safeAreaInset(edge:.bottom) {
                if relay.hasMessage {
                    ControlReceipt(relay:relay,store:store).padding(.horizontal,12).padding(.vertical,5)
                        .background(.regularMaterial,in:RoundedRectangle(cornerRadius:20))
                        .padding(.horizontal,15).padding(.bottom,6).accessibilityIdentifier("control.receipt")
                }
            }
            .sheet(isPresented:$managing){ShortcutManager(relay:relay,store:store)}
            .onChange(of:store.isDemo){_,_ in managing=false}
        }
        .tint(accent)
        .modifier(ControlPrompt(relay:relay,store:store,prompt:$prompt))
    }

    private func request(_ item:CarAction) {prompt.begin(item,relay:relay,store:store)}

    private var summary:some View{
        VStack(alignment:.leading,spacing:9){
            HStack {
                Label("极氪汽车",systemImage:"car.side.fill").font(.headline)
                Spacer()
                if store.isDemo {
                    Text("仅演示").font(.caption.weight(.medium))
                }else{
                    Button{managing=true}label:{
                        Label("已关联 \(configured)/\(CarAction.all.count)",systemImage:"link").font(.caption.weight(.medium))
                    }
                }
            }
            Text(store.isDemo ? "演示模式下不能运行或关联快捷指令。":"仅运行你手动关联的系统快捷指令。请先确认已停妥，执行结果以极氪 App 为准。")
                .font(.subheadline).foregroundStyle(.secondary)
        }.frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,5)
    }
    private var access:some View{
        VStack(alignment:.leading,spacing:12) {
            title("车锁与寻车","lock.shield")
            pair(.lock,.unlock,first:"上锁",second:"解锁",icon1:"lock",icon2:"lock.open")
            pair(.flash,.horn,first:"闪灯",second:"闪灯鸣笛")
            Text("本机车型名称不会切换极氪 App 的选车。请确认已停妥和目标车辆，解锁需验证机主身份。")
                .font(.caption).foregroundStyle(.secondary)
        }.controlCard()
    }
    private var climate:some View{
        VStack(alignment:.leading,spacing:13){
            title("空调","fan.fill")
            pair(.airOn,.airOff,first:"打开空调",second:"关闭空调")
            Divider()
            title("方向盘加热","steeringwheel")
            pair(.wheelOn,.wheelOff)
        }.controlCard()
    }
    private var seats:some View{
        VStack(alignment:.leading,spacing:14){
            title("座椅舒适","carseat.left.fill")
            Picker("座位",selection:$seat){
                ForEach(CabinSeat.allCases){s in Text(s.rawValue).tag(s)}
            }.pickerStyle(.segmented)
            pair(.heat(seat),.ventilate(seat),first:"加热",second:"通风",icon1:"heat.waves",icon2:"wind")
            Divider()
            Text("关闭不区分座位").font(.caption.weight(.medium)).foregroundStyle(.secondary)
            pair(.heatOff,.fanOff,first:"关闭加热",second:"关闭通风")
        }.controlCard()
    }
    private var power:some View{
        VStack(alignment:.leading,spacing:14){
            title("充电","bolt.car.fill")
            if let latest=store.latest {
                HStack(alignment:.firstTextBaseline){
                    Text(latest.batteryText).font(.system(size:31,weight:.medium,design:.rounded))
                    Spacer()
                    Text(store.currentNote).font(.caption).foregroundStyle(store.stale ? Color.orange:Color.secondary)
                }
            }
            pair(.chargeStart,.chargeStop,first:"开始充电",second:"停止充电")
            Label(store.isDemo ? "模拟车况 · 仅供预览":"请在极氪 App 核对插枪与充电状态",systemImage:"powerplug")
                .font(.subheadline.weight(.medium))
            Text("仅供参考，操作前请在极氪确认目标车辆、充电条件和费用。").font(.caption).foregroundStyle(.secondary)
        }.controlCard()
    }
    private var protection:some View{
        VStack(alignment:.leading,spacing:12){
            title("哨兵模式","shield.lefthalf.filled")
            pair(.sentryOn,.sentryOff)
            Divider()
            Button {request(.status)}label:{
                HStack{
                    Image(systemName:"car.side.lock")
                    Text("查看车辆状态")
                    Spacer()
                    if !store.isDemo {Image(systemName:relay.marked(.status) ? "arrow.up.right":"plus.circle")}
                }.font(.subheadline.weight(.semibold)).frame(minHeight:40)
            }.accessibilityIdentifier("control.status")
        }.controlCard()
    }
    private var configuration:some View{
        VStack(alignment:.leading,spacing:10){
            Button {if store.isDemo {prompt.demoNotice=true}else{managing=true}} label: {
                HStack{Label("管理快捷指令",systemImage:"slider.horizontal.3");Spacer();Image(systemName:"chevron.right")}
                    .font(.headline).frame(minHeight:36)
            }
            Text(store.isDemo ? "连接车辆后，可逐项关联你自己创建的指令。":"默认未关联。请在系统「快捷指令」里核对同名指令、动作和参数，再逐项关联。")
                .font(.footnote).foregroundStyle(.secondary)
        }.controlCard()
    }
    private func title(_ text:String,_ icon:String)->some View {
        Label {Text(text).font(.headline)} icon:{Image(systemName:icon).foregroundStyle(accent)}
    }
    private func pair(_ a:CarAction,_ b:CarAction,first:String="打开",second:String="关闭",icon1:String?=nil,icon2:String?=nil)->some View {
        HStack(spacing:10){key(a,first,icon1);key(b,second,icon2)}
    }
    private func key(_ item:CarAction,_ name:String,_ icon:String?)->some View{
        let marked = !store.isDemo && relay.marked(item)
        return Button{request(item)} label:{
            HStack(spacing:5){
                if let icon{ Image(systemName:icon) }
                Text(name)
                if !marked && !store.isDemo {Image(systemName:"plus.circle").font(.caption)}
            }.font(.subheadline.weight(.medium)).lineLimit(1).minimumScaleFactor(0.82)
                .frame(maxWidth:.infinity,minHeight:45).controlGlass(marked)
        }
        .buttonStyle(.plain).foregroundStyle(marked ? accent:Color.primary)
        .accessibilityLabel(item.label).accessibilityValue(store.isDemo ? "仅演示":marked ? "已关联，点击后需确认":"配置快捷指令")
        .disabled(relay.opening)
        .accessibilityIdentifier("control."+item.id)
    }
}

private struct ShortcutManager:View {
    @ObservedObject var relay:ControlRelay
    @ObservedObject var store:DriveStore
    @Environment(\.dismiss) private var dismiss
    @State private var selected:CarAction?
    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(CarAction.all){item in
                        Button{selected=item} label:{
                            HStack{
                                Text(item.label).foregroundStyle(.primary)
                                Spacer()
                                if relay.marked(item){Label("已关联",systemImage:"checkmark").font(.caption)}
                                else{Image(systemName:"plus.circle")}
                            }
                        }
                    }
                } header: {Text("极氪汽车 · 按需配置")}
                footer: {Text("本机只记录已关联的动作。「极氪车主手记」无法读取 iPhone 的快捷指令库或确认执行结果。请核对同名指令与极氪当前选车。")}
            }.navigationTitle("管理快捷指令").navigationBarTitleDisplayMode(.inline)
            .toolbar {ToolbarItem(placement:.confirmationAction){Button("完成"){dismiss()}}}
            .sheet(item:$selected){item in ShortcutSetup(item:item,relay:relay,store:store)}
        }
    }
}

private struct ShortcutSetup:View {
    let item:CarAction
    @ObservedObject var relay:ControlRelay
    @ObservedObject var store:DriveStore
    @Environment(\.dismiss) private var dismiss
    @State private var acknowledged=false
    @State private var copied=false
    @State private var failed=false
    private var marked:Bool {relay.marked(item)}
    private func open(_ url: URL?) {
        guard !store.isDemo, let url, url.host=="create-shortcut" || url.host=="open-shortcut",url.scheme=="shortcuts" else{return}
        #if targetEnvironment(simulator)
        failed=true
        #else
        UIApplication.shared.open(url,options:[:]){ok in failed = !ok}
        #endif
    }
    var body:some View {
        NavigationStack {
            List {
                Section {
                    Text(item.label).font(.title2.bold()).accessibilityIdentifier("control.setup.title")
                    Text(item.note).font(.subheadline).foregroundStyle(.secondary)
                }
                Section(marked ? "1　已关联的指令名":"1　命名快捷指令"){
                    Button{
                        guard !store.isDemo else{return}
                        UIPasteboard.general.setItems([["public.utf8-plain-text":item.shortcut]],
                            options:[.localOnly:true,.expirationDate:Date().addingTimeInterval(300)])
                        copied=true
                    }label:{
                        HStack{
                            Text(item.shortcut).font(.body.weight(.medium)).foregroundStyle(.primary).textSelection(.enabled)
                            Spacer()
                            Label(copied ? "已复制":"复制",systemImage:copied ? "checkmark":"doc.on.doc").font(.caption)
                        }
                    }.accessibilityIdentifier("control.setup.copy")
                    if !marked {
                        Button("新建快捷指令"){open(URL(string:"shortcuts://create-shortcut"))}
                    }
                }
                Section(marked ? "2　核对官方动作":"2　添加极氪汽车的动作"){
                    LabeledContent("动作",value:item.spec.official)
                    if let option=item.spec.option {LabeledContent("固定参数",value:option)}
                    Text(marked ? "请确认同名指令先显示可取消的提醒，再执行上方动作。更换车辆或修改指令后，请重新核对。" : "先添加“显示提醒”，写明操作并保留取消按钮。再搜索“极氪汽车”，选上面的动作和参数，按复制的名称保存。")
                        .font(.subheadline).foregroundStyle(.secondary)
                    Button("打开同名指令检查"){open(item.editorURL)}
                    if failed {Text("请在 iPhone 上手动打开“快捷指令”编辑器。").foregroundStyle(.orange)}
                }
                Section {
                    Toggle("已自行创建并核对名称、车辆和动作，保留了可取消的提醒",isOn:$acknowledged)
                        .accessibilityIdentifier("control.setup.acknowledge")
                    Button("保存关联，不运行"){
                        guard acknowledged else{return}
                        relay.mark(item,true,store:store)
                        dismiss()
                    }.disabled(!acknowledged).accessibilityIdentifier("control.setup.save")
                    if marked {
                        Button("取消本机关联",role:.destructive){relay.mark(item,false,store:store);dismiss()}
                    }
                } header:{Text("3　回到「极氪车主手记」")} footer:{
                    Text("每条指令只保留一项官方车控动作。如果没有对应动作，请勿关联。不要用同名的其他指令。")
                }
            }.navigationTitle("配置快捷指令").navigationBarTitleDisplayMode(.inline)
            .toolbar {ToolbarItem(placement:.cancellationAction){
                Button("取消"){dismiss()}.accessibilityIdentifier("control.setup.close")
            }}
        }
    }
}

private extension View {
    func controlCard()->some View {
        padding(16).frame(maxWidth:.infinity,alignment:.leading)
            .background(Color(uiColor:.secondarySystemGroupedBackground),in:RoundedRectangle(cornerRadius:24,style:.continuous))
    }
    @ViewBuilder func controlGlass(_ marked:Bool)->some View {
        if #available(iOS 26,*) {
            glassEffect(.regular.tint(marked ? Color.blue.opacity(0.18):Color.clear).interactive(),in:Capsule())
        }else{background(.thinMaterial,in:Capsule())}
    }
}
