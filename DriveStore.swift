import SwiftUI
import UIKit

enum DrivePanel { case compact, leading, trailing }
enum HistorySection: String, CaseIterable {case energy="能耗", rides="行驶", usage="规律", rest="停放"}
enum Deck: String, CaseIterable {
    case home = "座驾", history = "历史", route = "出行", cost = "账本", more = "更多"
    var symbol:String {
        switch self {
        case .home: "car.fill"
        case .history: "chart.xyaxis.line"
        case .route: "location.fill"
        case .cost: "wallet.bifold.fill"
        case .more: "square.grid.2x2.fill"
        }
    }
}
private struct PreviousSource: Codable {
    let synced:SyncedVehicle
    let ignored:Set<String>
    let arrivals:ArrivalArchive?
}

private struct JournalFile: Codable {
    var other:PreviousSource?
    var synced: SyncedVehicle?
    var readings = [CarReading]()
    var ignored = Set<String>()
    var energyMonths: [EnergyMonth]?
    var importedTrips: [ReportRecord]?
    var arrivals: ArrivalArchive?
}

struct VehicleSpec: Equatable {
    let model:String
    let kWh:Double

    init?(_ name:String, _ raw:String) {
        let label=name.trimmingCharacters(in:.whitespacesAndNewlines)
        let value=raw.trimmingCharacters(in:.whitespaces).replacingOccurrences(of:",",with:".")
        guard (1...16).contains(label.count), label.rangeOfCharacter(from:.controlCharacters)==nil,
              value.range(of:#"^[0-9]{1,3}(\.[0-9]{1,2})?$"#,options:.regularExpression) != nil,
              let number=Double(value),(10...250).contains(number) else {return nil}
        model=label
        kWh=number
    }
    static let example=VehicleSpec("001","95")!
    var amount:String {kWh.formatted(.number.locale(Locale(identifier:"en_US_POSIX")).precision(.fractionLength(0...2)))}
}

@MainActor final class DriveStore: ObservableObject {
    private let feed=OwnerFeed()
    @Published private(set) var connected=false
    @Published private(set) var syncing=false
    @Published private(set) var syncError:String?
    @Published private(set) var hasPair=false
    var automatic:Bool {record.synced != nil}
    var synced:SyncedVehicle? {record.synced}
    @Published private(set) var phoneLinked=false
    @Published private(set) var phoneNeedsLogin=false
    @Published private(set) var phoneChoices=[String]()
    @Published private(set) var phoneChecked:Date?
    @Published private(set) var phoneRetryAt:Date?
    @Published private(set) var phoneDurationMS:Int?
    private(set) var phoneUnchanged=false
    private var retryOnReconnect=false
    var phoneSMSAllowedAt:Date {PhoneFeed.smsAllowedAt}
    let phoneAvailable=PhoneFeed.available
    var phoneHistory:Bool {record.synced?.vehicle.hasPrefix("phone-")==true}
    private var phoneLabel:String? {
        if phoneHistory {return record.synced?.vehicle}
        guard let other=record.other, other.synced.vehicle.hasPrefix("phone-") else {return nil}
        return other.synced.vehicle
    }
    private let phoneFeed=PhoneFeed.shared

    var syncHint:String {
        if let syncError,!syncing {return syncError}
        if syncing {return phoneLinked ? "正在向极氪查询车况":"正在同步"}
        if !connected {return automatic ? "已断开，显示最后记录":"连接车辆"}
        guard let car=latest else {return "等待首次上报"}
        if phoneLinked {
            if phoneNeedsLogin {return "登录已失效，请重新登录副账号"}
            if phoneUnchanged {return "已查询，车辆暂无新上报"}
            if stale {return "已收到车况，车辆上报时间较早"}
            return "手机直连 · "+(phoneChecked ?? car.checked).formatted(date:.omitted,time:.standard)
        }
        if Date().timeIntervalSince(car.checked)>1200 {return "Mac 读取较早，请检查采集和云盘"}
        if stale {return "Mac 已读取，车辆暂无新上报"}
        return "已同步 · "+car.at.formatted(date:.omitted,time:.shortened)
    }

    private func storeBatch(_ batch:OwnerBatch, switchSource:Bool=false) throws {
        guard journalLoaded,UIApplication.shared.isProtectedDataAvailable else {throw VehicleLinkError.storage}
        if let previous=record.synced,previous.vehicle==batch.vehicle,previous.issued==batch.issued {return}
        let old=record
        do {
            if switchSource {
                let toPhone=batch.vehicle.hasPrefix("phone-")
                let parked=record.other
                let restore=parked?.synced.vehicle.hasPrefix("phone-")==toPhone
                if (record.synced != nil && phoneHistory != toPhone) || (record.synced == nil && restore) {
                    record.other=record.synced.map {PreviousSource(synced:$0,ignored:record.ignored,arrivals:record.arrivals)}
                    record.synced=restore ? parked?.synced : nil
                    record.ignored=restore ? (parked?.ignored ?? []) : []
                    record.arrivals=restore ? parked?.arrivals : nil
                }
            }
            let starting=record.synced==nil
            record.synced=try SyncedVehicle(batch:batch,previous:record.synced,now:Date())
            if starting {record.ignored=[];record.arrivals=nil}
            try JSONEncoder().encode(record).write(to:cache,options:[.atomic,.completeFileProtection])
        } catch {record=old;throw error}
        if old.synced?.vehicle != batch.vehicle {picked=nil}
        UserDefaults.standard.set(true,forKey:"automaticVehicle")
        updateModel()
        updateWeb()
    }

    private func attach(_ batch:OwnerBatch,spec:VehicleSpec) throws {
        let old=record
        do {
            try prepareJournal()
            try storeBatch(batch,switchSource:true)
        } catch {
            if isDemo {record=old; journalLoaded=false;photo=nil;updateModel();UserDefaults.standard.removeObject(forKey:"automaticVehicle")}
            throw error
        }
        startPersonal()
        saveVehicle(spec)
        connected=true;pendingShot=false;lastError=nil;syncError=nil
    }

    private func syncFailure(_ error:Error) {
        if let issue=error as? PhoneIssue {
            if issue == .auth {phoneNeedsLogin=true;connected=false;PhoneRefresh.cancel()}
            syncError=issue.errorDescription
        } else {
            syncError=(error as? OwnerFeed.Issue)?.errorDescription ?? "本机保存或读取失败，已保留原记录。请解锁后再试。"
        }
    }

    func connect(_ folder:URL,code:String,spec:VehicleSpec) async -> Bool {
        guard !syncing,!phoneLinked else {return false}
        syncing=true;syncError=nil
        defer {syncing=false}
        do {
            guard try await phoneFeed.snapshot()==nil else {throw PhoneIssue.busy}
            let batch=try await feed.pair(folder:folder,code:code)
            do {try attach(batch,spec:spec)}
            catch {try await feed.unpair();throw error}
            hasPair=true;phoneChecked=nil;phoneDurationMS=nil;phoneRetryAt=nil;phoneUnchanged=false
            return true
        } catch {
            hasPair=(try? await feed.isPaired()) ?? hasPair
            syncFailure(error)
            return false
        }
    }

    func sendPhoneSMS(_ number:String) async -> Bool {
        guard !syncing,!hasPair,phoneAvailable else {return false}
        syncing=true;syncError=nil;phoneChoices=[]
        defer {syncing=false}
        do {
            guard try await !feed.isPaired() else {throw OwnerFeed.Issue.paired}
            try await phoneFeed.sms(number)
            return true
        } catch {if !Task.isCancelled {syncFailure(error)};return false}
    }

    func loginPhone(_ code:String,spec:VehicleSpec) async -> Bool {
        guard !syncing,!hasPair else {return false}
        syncing=true;syncError=nil
        defer {syncing=false}
        do {
            phoneChoices=try await phoneFeed.login(code)
            if phoneChoices.count==1 {return try await finishPhone(0,spec:spec)}
        } catch {if !Task.isCancelled {syncFailure(error)}}
        return false
    }

    func selectPhoneVehicle(_ index:Int,spec:VehicleSpec) async -> Bool {
        guard !syncing,!hasPair else {return false}
        syncing=true;syncError=nil
        defer {syncing=false}
        do {return try await finishPhone(index,spec:spec)}
        catch {if !Task.isCancelled {syncFailure(error)};return false}
    }

    private func finishPhone(_ index:Int,spec:VehicleSpec) async throws -> Bool {
        if !isDemo {try prepareJournal()}
        let state=try await phoneFeed.select(index,expected:phoneLabel)
        do {try attach(state.batch(since:nil),spec:spec)}
        catch {try await phoneFeed.confirm(false);throw error}
        try await phoneFeed.confirm(true)
        phoneChoices=[];phoneLinked=true;phoneNeedsLogin=false
        phoneChecked=latest?.checked;phoneDurationMS=state.lastDurationMS;phoneRetryAt=nil;phoneUnchanged=false;retryOnReconnect=false
        PhoneRefresh.schedule()
        return true
    }

    func cancelPhoneLogin() {
        phoneChoices=[]
        Task {await phoneFeed.cancelLogin()}
    }

    func unlinkPhone() async {
        guard !syncing,phoneLinked else {return}
        syncing=true;defer {syncing=false}
        do {
            try await phoneFeed.unlink()
            PhoneRefresh.cancel()
            phoneLinked=false;phoneNeedsLogin=false;phoneChoices=[];connected=false;syncError=nil
            phoneChecked=nil;phoneDurationMS=nil;phoneRetryAt=nil;phoneUnchanged=false;retryOnReconnect=false
        } catch {syncFailure(error)}
    }

    private func mergePhone(_ state:PhoneState) throws {
        guard let sample=state.queue.last,let current=latest,let saved=record.synced,
              state.label==saved.vehicle else {throw PhoneIssue.different}
        phoneDurationMS=state.lastDurationMS
        let point=sample.point
        guard point.checked > (phoneChecked ?? current.checked) else {return}
        if point.at < current.at {throw PhoneIssue.delayed}
        // The last query time is already durable in the keychain. A parked car
        // doesn't need an entire journal rewrite or a new energy calculation.
        let same=point.at==current.at && point.soc==current.soc && point.range==current.range &&
            point.odometer==current.odometer && sample.cabin_c==saved.cabin && sample.tyres_kpa==saved.tyres &&
            sample.signals==saved.signals
        if !same {try storeBatch(state.batch(since:current.at))}
        phoneChecked=point.checked
        phoneUnchanged=point.at==current.at
    }

    func networkRestored() {
        retryOnReconnect=true
        if UIApplication.shared.applicationState == .active && phoneLinked && !phoneNeedsLogin && !syncing {
            Task {await refreshOwner(manual:false)}
        }
    }

    func refreshAfterControl(started:Date) async {
        guard !isDemo,phoneLinked,connected,!phoneNeedsLogin,let id=synced?.vehicle else {return}
        // A foreground check might still be finalising. Wait for it, then
        // reuse its result through the same cooldown and one-flight gate.
        for _ in 0..<45 where syncing {
            do {try await Task.sleep(for:.milliseconds(100))} catch {return}
        }
        guard !syncing,id==synced?.vehicle,phoneLinked,connected,!phoneNeedsLogin,
              UIApplication.shared.applicationState == .active else {return}
        if let checked=phoneChecked,checked<=started {
            let wait=PhoneState.controlDelay(last:checked,now:Date())
            if wait>0 {do {try await Task.sleep(for:.seconds(wait))} catch {return}}
        }
        guard !Task.isCancelled,!syncing,id==synced?.vehicle,phoneLinked,connected,!phoneNeedsLogin,
              UIApplication.shared.applicationState == .active else {return}
        await refreshOwner(manual:true)
    }

    func refreshOwner(manual:Bool=true,networkReturned:Bool=false) async {
        if networkReturned {retryOnReconnect=true}
        guard !syncing, !Task.isCancelled else {return}
        if !manual && phoneNeedsLogin {return}
        syncing=true
        defer {
            syncing=false
            if retryOnReconnect && phoneLinked && connected && !networkReturned && UIApplication.shared.applicationState == .active {
                retryOnReconnect=false
                Task {await refreshOwner(manual:false,networkReturned:true)}
            }
        }
        do {
            if !isDemo && !journalLoaded {try prepareJournal();lastError=nil}
            hasPair=try await feed.isPaired()
            if !hasPair,let state=try await phoneFeed.snapshot() {
                guard state.authorized && !isDemo && phoneHistory && phoneLabel==state.label else {
                    phoneLinked=true;phoneNeedsLogin=false;connected=false
                    retryOnReconnect=false
                    PhoneRefresh.cancel()
                    UserDefaults.standard.removeObject(forKey:PhoneState.receipt)
                    syncError="安装或车辆记录与原会话不匹配，已暂停自动查询。"
                    return
                }
                phoneLinked=true;phoneNeedsLogin=state.needsLogin
                connected = !phoneNeedsLogin
                let reconnected=retryOnReconnect
                retryOnReconnect=false
                try mergePhone(state)
                if state.needsLogin {throw PhoneIssue.auth}
                if let next=try await phoneFeed.fetch(manual:manual,networkReturned:reconnected) {
                    try mergePhone(next)
                }
                phoneRetryAt=nil
            } else {
                phoneLinked=false;phoneNeedsLogin=false
                retryOnReconnect=false
                connected=hasPair && !isDemo && automatic && !phoneHistory
                guard connected else {return}
                try storeBatch(try await feed.fetch())
            }
            syncError=nil
        } catch is CancellationError {return}
        catch {
            guard !Task.isCancelled else {return}
            if phoneLinked,let state=try? await phoneFeed.snapshot() {
                phoneRetryAt = !state.needsLogin && state.retryAfter>Date() ? state.retryAfter : nil
            }
            syncFailure(error)
        }
    }

    func unlinkOwner() async {
        guard !syncing else {return}
        syncing=true
        defer {syncing=false}
        do {
            try await feed.unpair()
            connected=false;hasPair=false;syncError=nil
        } catch {syncFailure(error)}
    }

    func forgetAutomaticHistory() {
        guard !syncing,!hasPair,!connected,!phoneLinked,!phoneHistory,automatic,journalLoaded else {return}
        let old=record
        record.synced=nil
        record.ignored=[];record.arrivals=nil
        do {try persist()} catch {record=old;syncFailure(error);return}
        UserDefaults.standard.removeObject(forKey:"automaticVehicle")
        picked=nil;syncError=nil
        updateModel()
        updateWeb()
    }

    @Published var tab: Deck = .home
    @Published var picked: Date?
    @Published var section: HistorySection = .energy
    @Published private(set) var arrivalLog=ArrivalArchive()
    func saveArrival(_ log: ArrivalArchive) {
        let old=record.arrivals
        record.arrivals=log
        do {try persist();arrivalLog=log}
        catch {record.arrivals=old;bookError="复盘记录未保存。"}
    }
    @Published var consumption = EnergyModel(months:[])
    @Published private(set) var scenes=DrivingScenes(months:[])
    @Published private(set) var importedTrips = [ReportRecord]()
    @Published var toolPage: String?
    var toolTab: Deck = .more
    weak var toolsView: UIView?
    var closeTool: () -> Void = {}
    @Published var lastError: String?
    @Published private(set) var isDemo = !UserDefaults.standard.bool(forKey:"ownerMode")
    @Published private(set) var vehicle=VehicleSpec.example
    var capacity:Double {vehicle.kWh}
    var capacityText:String {vehicle.amount}

    func saveVehicle(_ next:VehicleSpec) {
        guard !isDemo, next != vehicle else {return}
        if let rate=importedRate {importedRate=rate * next.kWh / capacity}
        UserDefaults.standard.set([next.model,next.amount],forKey:"owner.vehicle")
        vehicle=next
        updateWeb()
    }
    @Published var journey = Journey([])
    @Published var bills = [LedgerItem]()
    @Published var photo: UIImage?
    @Published var bookError: String?
    @Published var pendingShot = false
    @Published var manualRate: Double?
    @Published var importedRate: Double?
    var openTool: (String) -> Void = { _ in }
    var updateWeb: () -> Void = {}
    var mutateBill: (LedgerItem?, String?) -> Void = { _,_ in }
    private var record = JournalFile()
    private var journalLoaded = false
    private let directory=URL.applicationSupportDirectory.appending(path:"Owner",directoryHint:.isDirectory)
    private var cache: URL { directory.appending(path:"journal.json") }
    private var portrait: URL { directory.appending(path:"portrait.jpg") }
    var latest: CarReading? { journey.points.last }
    var localReading: CarReading? { isDemo ? nil : latest }
    var rate:Double? {
        if let rate=journey.suggestedRate {return rate}
        if let manualRate {return manualRate}
        if let importedRate {return importedRate}
        if consumption.drivingTests>=3, let dynamic=consumption.driving, (5...150).contains(dynamic) {return capacity/dynamic}
        if let ec=consumption.overall,(5...150).contains(ec) { return capacity/ec }
        return nil
    }
    var basis:String {
        if isDemo {return "模拟行驶区间 · 仅供演示"}
        if journey.eligibleCount==1 {return "仅 1 段实测 · 仅供参考"}
        if journey.eligibleCount>0 {return "个人实测 · \(journey.eligibleCount) 段"}
        if manualRate != nil {return "本机手动校准"}
        if importedRate != nil {return "本机行程统计"}
        if consumption.drivingTests>=3, (5...150).contains(consumption.driving ?? 0) {return "历史月报 · 行驶电耗"}
        return rate == nil ? "等待有效行程" : (consumption.months.count==1 ? "单份月报 · 初估":"历史月报 · 综合电耗")
    }
    func monthlyDistance(at now:Date) -> MonthDistance {
        MonthDistance(points:journey.points,months:consumption.months,now:now)
    }
    var stale:Bool {
        guard let r=latest else {return true}
        let now=Date()
        return !(r.at<=r.checked && r.checked<=now && now.timeIntervalSince(r.at)<=900)
    }
    var currentNote:String {
        if isDemo {return "演示数据"}
        if automatic {return syncHint}
        guard let last=latest else {return "等待配对"}
        return last.at.formatted(.dateTime.month().day().hour().minute())+" · 本机"
    }
    func estimate(reserve:Double)->Int? {
        guard let soc=latest?.soc, let rate else {return nil}
        return Int(floor(max(0,soc-reserve)*rate))
    }

    init() {
        if isDemo {
            let now=Date()
            record.readings=(0..<34).map { i -> CarReading in
                let stamp=now.addingTimeInterval(Double((i-33)*300))
                let n=Double(i)
                return CarReading(at:stamp,checked:stamp,soc:93-(n/2).rounded(),range:465-2.5*n,odometer:8000+n*2.1)
            }
            record.energyMonths=(1...8).map(Self.sampleMonth)
            let fmt=DateFormatter()
            fmt.locale=Locale(identifier:"en_US_POSIX")
            fmt.dateFormat="yyyy-MM-dd"
            bills=[LedgerItem(id:"sample-power",date:fmt.string(from:now),kind:"家充",amount:26,estimated:false,energy:40),
                   LedgerItem(id:"sample-park",date:fmt.string(from:now),kind:"停车",amount:12,estimated:false,energy:nil)]
            updateModel()
            return
        }
        if let values=UserDefaults.standard.stringArray(forKey:"owner.vehicle"),values.count==2,
           let saved=VehicleSpec(values[0],values[1]) {vehicle=saved}
        do { try prepareJournal() }
        catch { lastError="暂时无法读取本机缓存，请解锁后再试。" }
    }
    private func prepareJournal() throws {
        guard UIApplication.shared.isProtectedDataAvailable else {throw VehicleLinkError.storage}
        guard !journalLoaded else {return}
        var folder=directory
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        var attributes=URLResourceValues()
        attributes.isExcludedFromBackup=true
        try folder.setResourceValues(attributes)
        do {
            record=try JSONDecoder().decode(JournalFile.self,from:Data(contentsOf:cache))
        } catch CocoaError.fileReadNoSuchFile {
            record=JournalFile()
        }
        UserDefaults.standard.set(automatic,forKey:"automaticVehicle")
        photo=UIImage(contentsOfFile:portrait.path)
        updateModel()
        journalLoaded=true
    }
    private func updateModel() {
        journey=Journey(record.synced?.readings ?? record.readings, excluding:record.ignored)
        importedTrips=record.importedTrips ?? []

        var review=record.arrivals ?? ArrivalArchive()
        review.update(journey)
        arrivalLog=review
        record.arrivals=review
        let next=EnergyModel(months:record.energyMonths ?? [])
        if next.months != consumption.months {
            consumption=next
            scenes=DrivingScenes(months:next.months)
        }
    }
    private func persist() throws {
        if isDemo {return}
        guard journalLoaded, UIApplication.shared.isProtectedDataAvailable else {throw VehicleLinkError.storage}
        try JSONEncoder().encode(record).write(to:cache, options:[.atomic,.completeFileProtection])
    }
    var savedReports:[ReportRecord] {
        (record.energyMonths ?? []).map(ReportRecord.init) + importedTrips
    }
    func saveReports(_ batch:[ReportRecord], removing:Bool=false) throws {
        guard journalLoaded, !isDemo else {throw ReportRecord.Issue.storage}
        let rows=try ReportRecord.merged(existing:savedReports,batch:batch,removing:removing)
        let previous=record
        record.energyMonths=rows.compactMap(\.month)
        record.importedTrips=rows.filter(\.trip)
        do {try persist()} catch {record=previous; throw ReportRecord.Issue.storage}
        updateModel()
        updateWeb()
    }
    func changePhoto(_ data:Data?) throws {
        guard !isDemo, journalLoaded else {throw VehicleLinkError.storage}
        if let data {
            guard let picture=UIImage(data:data),let rendered=picture.jpegData(compressionQuality:0.89) else {throw VehicleLinkError.invalid}
            try rendered.write(to:portrait,options:[.atomic,.completeFileProtection])
            photo=picture
        } else {
            if FileManager.default.fileExists(atPath:portrait.path){try FileManager.default.removeItem(at:portrait)}
            photo=nil
        }
    }
    func toggle(_ id:String) {
        if record.ignored.contains(id){record.ignored.remove(id)}else{record.ignored.insert(id)}
        updateModel()
        do {try persist()} catch {lastError="未能保存区间选择。"}
    }

    private func startPersonal() {
        guard isDemo && journalLoaded && automatic else {return}
        bills=[]; picked=nil; lastError=nil; section = .energy; tab = .home
        for key in ["trip.km","trip.round","trip.reserve","energy.km","energy.days",
                    "ledger.estimate-price","ledger.month","ledger.filter"] {
            UserDefaults.standard.removeObject(forKey:key)
        }
        UserDefaults.standard.set(true,forKey:"ownerMode")
        isDemo=false
    }

    func recordLocal(_ reading:CarReading) {
        guard !automatic,!isDemo, reading.at <= Date(), (0...100).contains(reading.soc),
              (0...9999).contains(reading.range ?? 0), (0...9_999_999).contains(reading.odometer ?? 0) else {return}
        let old=record
        record.readings.removeAll {$0.at == reading.at}
        record.readings.append(reading)
        saveLocal(old)
    }

    func clearLocalReadings() {
        guard !isDemo,!automatic else {return}
        let old=record
        record.readings=[]; record.ignored=[]; record.arrivals=nil
        saveLocal(old)
        picked=nil
    }

    private func saveLocal(_ old:JournalFile) {
        do {try persist()}
        catch {record=old; bookError="未能保存本机读数，请解锁后重试。";return}
        updateModel()
    }

    private static func sampleMonth(_ n:Int)->EnergyMonth {
        let travel=[[11,17,24,21,16,64,52],[21,13,31,13,33,71,16],[8,26,44,9,16,21,126],[12,13,27,6,27,78,11]]
        let date=String(format:"2026-%02d",n)
        let days=[31,28,31,30,31,30,31,31][n-1]
        let daily=(1...days).map{ i->ReportDay in
            let km=Double(travel[(i/7+n)%4][i%7]+(i*11+n*3)%12)
            let eff=[0.232,0.214,0.207,0.165,0.187,0.199,0.226,0.189][n-1]
            let energy=(km*eff*10).rounded()/10.0
            return ReportDay(day:i,km:km,minutes:(km*1.9).rounded(),moving:energy,stationary:Double(3+(i*17+n*7)%14)/10)
        }
        let km=daily.compactMap{$0.km}.reduce(0,+),drive=daily.compactMap{$0.moving}.reduce(0,+)
        let e=drive+daily.compactMap{$0.stationary}.reduce(0,+)
        let details=MonthDetail(trips:64+n*2,hours:(km*1.9/6).rounded()/10,farthest:85,longest:2.1,moving:drive,charges:5,daily:daily)
        return EnergyMonth(month:date,distance:km,energy:e,dynamic:(drive*1000/km).rounded()/10,partial:false,detail:details)
    }
}
