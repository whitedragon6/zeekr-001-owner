import Foundation
import CryptoKit
import Security

enum PhoneIssue:String, LocalizedError, Codable {
    case auth, temporary, limited, invalid, empty, network, rejected, runtime, storage, busy, sms, different, delayed
    var errorDescription:String? {
        switch self {
        case .auth: return "直连登录已失效。已暂停自动请求，请用原副账号重新登录。"
        case .limited: return "服务正在限频，暂停请求至允许重试。"
        case .invalid: return "请检查手机号、验证码和车辆授权。"
        case .empty: return "未找到已授权车辆，请在极氪 App 核对副账号。"
        case .network: return "连接超时或网络不可用，已保留原记录。"
        case .rejected: return "验证未通过，请检查验证码及账号。未自动重发短信。"
        case .runtime: return "直连组件暂时不可用，请检查安装包。原记录仍保留。"
        case .storage: return "无法读写这台手机的钥匙串。请解锁后重试。"
        case .busy: return "正在读取，请稍后再试。"
        case .sms: return "请稍等 60 秒后再申请短信。"
        case .different: return "与原直连车辆不一致，未替换记录。请核对副账号和车辆。"
        case .delayed: return "服务返回了更早的上报，已保留较新的记录。"
        case .temporary: return "暂时没有取得有效车况，请稍后再试。"
        }
    }
}

struct PhoneSample: Codable, Sendable {
    let at, checked: Int64
    let battery_pct:Double
    let range_km, odometer_km: Double?
    let tyres_kpa:[Double]?
    let cabin_c:Double?
    var signals:[String:Double]? = nil

    var point:CarReading {
        CarReading(at: Date(timeIntervalSince1970:Double(at)/1000),
                   checked:Date(timeIntervalSince1970:Double(checked)/1000),
                   soc:battery_pct,range:range_km,odometer:odometer_km)
    }

    func validate(now:Date) throws {
        guard at>=1_000_000_000_000, at<=checked, checked<=Int64(now.timeIntervalSince1970*1000)+1000,
              (0...100).contains(battery_pct), (0...3000).contains(range_km ?? 0),
              (0...9_999_999).contains(odometer_km ?? 0), (-50...85).contains(cabin_c ?? 0),
              tyres_kpa.map({ $0.count==4 && $0.allSatisfy{(100...500).contains($0)} }) ?? true
        else {throw PhoneIssue.temporary}
    }
}

// The protected journal stays closed while locked. Only a bounded set of valid
// observations can wait for the next foreground merge in the device keychain.
struct PhoneState: Codable, Sendable {
    let vin:String
    var binding=UUID()
    // A keychain item may survive uninstall. Never reuse it without this install's receipt.
    static let receipt="owner.phone.confirmed"
    var authorized:Bool {
        PhoneFeed.available && UserDefaults.standard.bool(forKey:"ownerMode") &&
        UserDefaults.standard.string(forKey:Self.receipt)==binding.uuidString
    }
    var session:[String:String]
    var queue=[PhoneSample]()
    var needsLogin=false
    var failures=0
    var retryAfter=Date.distantPast
    var lastFailure:PhoneIssue?
    var lastDurationMS:Int?
    var label:String {
        "phone-" + Data(SHA256.hash(data:Data(("OwnerJournal/1/"+vin).utf8))).base64EncodedString()
    }
    mutating func accept(_ sample:PhoneSample, now:Date) throws {
        try sample.validate(now:now)
        var observation=sample
        if let last=queue.last {
            guard sample.checked>=last.checked, sample.at>=last.at else {throw PhoneIssue.delayed}
            if last.at==sample.at {
                let range=sample.range_km ?? last.range_km
                let odometer=sample.odometer_km ?? last.odometer_km
                guard sample.battery_pct==last.battery_pct, last.range_km == nil || last.range_km==range,
                      last.odometer_km == nil || last.odometer_km==odometer else {throw PhoneIssue.temporary}
                observation=PhoneSample(at:sample.at,checked:sample.checked,battery_pct:sample.battery_pct,
                    range_km:range,odometer_km:odometer,tyres_kpa:sample.tyres_kpa ?? last.tyres_kpa,
                    cabin_c:sample.cabin_c ?? last.cabin_c,signals:sample.signals ?? last.signals)
                if let old=last.signals,let new=sample.signals,
                   old.isEmpty || old.contains(where:{ key,value in new[key].map{$0 != value} ?? false }) {
                    // Conflicting fields at a single timestamp cannot confirm door or charger state.
                    observation.signals=[:]
                }
                queue.removeLast()
            } else {
                // Only the latest display details belong in the bounded queue.
                queue[queue.count-1].signals=nil
            }
        }
        queue.append(observation)
        if queue.count>48 {queue.removeFirst(queue.count-48)}
        failures=0;retryAfter = .distantPast;lastFailure=nil;needsLogin=false
    }
    mutating func fail(_ issue:PhoneIssue, now:Date,serverDelay:Int?=nil) {
        failures=min(6,failures+1)
        lastFailure=issue
        if issue == .auth {needsLogin=true}
        let delay:Double = issue == .limited ? 900 : min(300,Double(15 << (failures-1)))
        let serverWait=Double(min(86400,max(0,serverDelay ?? 0)))
        retryAfter=now.addingTimeInterval(max(delay,serverWait))
    }
    static let manualSpacing:TimeInterval=8
    static func controlDelay(last:Date,now:Date)->TimeInterval {
        // A fresh pre-command sample cannot confirm the command. Defer one read
        // until the normal manual rate window opens, without resending the action.
        min(manualSpacing,max(0,manualSpacing-now.timeIntervalSince(last)))
    }
    func ready(at now:Date,manual:Bool,networkReturned:Bool=false)->Bool {
        if needsLogin {return false}
        if lastFailure == .network && networkReturned {return true}
        if lastFailure != nil {return now>=retryAfter}
        guard let newest=queue.last else {return true}
        return now.timeIntervalSince(newest.point.checked) >= (manual ? Self.manualSpacing : 25)
    }
}

private enum PhoneVault {
    static var query:[String:Any] {
        [kSecClass as String:kSecClassGenericPassword,
         kSecAttrService as String:"owner.phone.session.v1", kSecAttrAccount as String:"active",
         kSecAttrSynchronizable as String:false]
    }
    static func load() throws -> PhoneState? {
        var q=query
        q[kSecReturnData as String]=true
        q[kSecMatchLimit as String]=kSecMatchLimitOne
        var out:CFTypeRef?
        let rc=SecItemCopyMatching(q as CFDictionary,&out)
        if rc == errSecItemNotFound {return nil}
        guard rc==errSecSuccess,let data=out as? Data,
              let state=try? PropertyListDecoder().decode(PhoneState.self,from:data) else {throw PhoneIssue.storage}
        return state
    }
    static func put(_ state:PhoneState?) throws {
        guard let state else {
            let rc=SecItemDelete(query as CFDictionary)
            guard rc==errSecSuccess || rc==errSecItemNotFound else {throw PhoneIssue.storage}
            return
        }
        let value=[kSecValueData as String:try PropertyListEncoder().encode(state)]
        var rc=SecItemUpdate(query as CFDictionary,value as CFDictionary)
        if rc==errSecItemNotFound {
            var q=query.merging(value){_,new in new}
            q[kSecAttrAccessible as String]=kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            rc=SecItemAdd(q as CFDictionary,nil)
        }
        guard rc==errSecSuccess else {throw PhoneIssue.storage}
    }
}

struct PhoneReply:Decodable, Sendable {
    let status:String
    var pending:[String:String]?
    var session:[String:String]?
    var vins:[String]?
    var reading:PhoneSample?
    var retryAfter:Int?
    func check() throws {
        if status != "ok" { throw PhoneIssue(rawValue:status) ?? .temporary }
    }
}

private enum PhoneRuntime {
    static let worker=DispatchQueue(label:"owner.phone.client",qos:.userInitiated)
    static func call(_ object:[String:Any]) async throws -> PhoneReply {
        let data=try JSONSerialization.data(withJSONObject:object)
        let exchange=PhoneExchange()
        let response:Data? = await withTaskCancellationHandler {
            await withCheckedContinuation { c in
                worker.async { autoreleasepool { c.resume(returning:exchange.performRequest(data)) } }
            }
        } onCancel:{exchange.cancel()}
        guard let response, let reply=try? JSONDecoder().decode(PhoneReply.self,from:response)
        else { throw PhoneIssue.runtime }
        return reply
    }
}

actor PhoneFeed {
    static let shared=PhoneFeed()
    nonisolated static var available:Bool {
        Bundle.main.url(forResource:"phone_client",withExtension:"py",subdirectory:"app") != nil
    }
    private var working=false
    private var activeRead:Task<PhoneState, Error>?
    private var readers=Set<UUID>()
    private var pending:[String:String]?
    private var choice:([String:String],[String])?
    private var loginExpiry=Date.distantPast
    private var loginID=UUID()
    private var expiryTask:Task<Void,Never>?
    private var prior:PhoneState?
    private var provisional:Bool {newBinding != nil}
    private var newBinding:UUID?
    private static let smsStamp="phone.lastSMS"
    private static let limitedStamp="phone.pause"
    nonisolated static var smsAllowedAt:Date {
        let defaults=UserDefaults.standard
        return Date(timeIntervalSince1970:max(defaults.double(forKey:Self.smsStamp)+60,defaults.double(forKey:Self.limitedStamp)))
    }
    private func ensureAvailable() throws {
        guard !working && !provisional && activeRead==nil else {throw PhoneIssue.busy}
        if UserDefaults.standard.double(forKey:Self.limitedStamp)>Date().timeIntervalSince1970 {throw PhoneIssue.limited}
    }
    func cancelLogin() {
        expiryTask?.cancel();expiryTask=nil
        loginID=UUID();pending=nil;choice=nil;loginExpiry = .distantPast
    }
    private func request(_ obj:[String:Any]) async throws -> PhoneReply {
        try Task.checkCancellation()
        let result=try await PhoneRuntime.call(obj)
        let delay=min(86400,max(0,result.retryAfter ?? 0))
        if result.status=="limited" || (result.status=="temporary" && delay>0) {
            let wait=result.status=="limited" ? max(900,delay):delay
            UserDefaults.standard.set(Date().timeIntervalSince1970+Double(wait),forKey:Self.limitedStamp)
        }
        return result
    }
    func sms(_ number:String) async throws {
        guard number.range(of:#"^1[0-9]{10}$"#,options:.regularExpression) != nil else {throw PhoneIssue.invalid}
        try ensureAvailable()
        let now=Date().timeIntervalSince1970
        guard now-UserDefaults.standard.double(forKey:Self.smsStamp)>=60 else {throw PhoneIssue.sms}
        try Task.checkCancellation()
        cancelLogin()
        let id=loginID
        UserDefaults.standard.set(now,forKey:Self.smsStamp)
        working=true;defer {working=false}
        let result=try await request(["op":"sms","number":number])
        try Task.checkCancellation()
        try result.check()
        guard loginID==id,let next=result.pending else {throw PhoneIssue.invalid}
        pending=next;loginExpiry=Date().addingTimeInterval(300)
        expiryTask=Task {
            do {try await Task.sleep(for:.seconds(300))} catch {return}
            if loginID==id {cancelLogin()}
        }
    }
    func login(_ code:String) async throws -> [String] {
        try ensureAvailable()
        guard let pending,loginExpiry>Date(),code.range(of:#"^[0-9]{4,8}$"#,options:.regularExpression) != nil
        else {throw PhoneIssue.invalid}
        working=true;defer{working=false}
        let id=loginID
        let result=try await request(["op":"login","pending":pending,"code":code])
        try Task.checkCancellation()
        try result.check()
        guard id==loginID,let tokens=result.session,let vins=result.vins,!vins.isEmpty else {throw PhoneIssue.empty}
        self.pending=nil
        choice=(tokens,vins)
        return vins.map {String($0.suffix(6))}
    }
    func select(_ index:Int,expected:String?) async throws -> PhoneState {
        try ensureAvailable()
        guard let (tokens,vins)=choice,loginExpiry>Date(),vins.indices.contains(index) else {throw PhoneIssue.invalid}
        let old=try PhoneVault.load()
        var next=PhoneState(vin:vins[index],session:tokens)
        guard (expected==nil || expected==next.label),old==nil || old?.vin==next.vin else {throw PhoneIssue.different}
        let id=loginID
        working=true;defer {working=false}
        let started=ProcessInfo.processInfo.systemUptime
        let reply=try await request(["op":"read","session":tokens,"vin":next.vin])
        next.lastDurationMS=Int(max(0,ProcessInfo.processInfo.systemUptime-started)*1000)
        try Task.checkCancellation()
        guard id==loginID else {throw CancellationError()}
        if let session=reply.session {choice=(session,vins);next.session=session}
        try reply.check()
        guard let sample=reply.reading else {throw PhoneIssue.temporary}
        next.queue=old?.queue ?? []
        try next.accept(sample,now:Date())
        try PhoneVault.put(next)
        prior=old;newBinding=next.binding
        return next
    }
    func confirm(_ success:Bool) throws {
        guard let id=newBinding else {return}
        defer {prior=nil;newBinding=nil;cancelLogin()}
        if success {
            UserDefaults.standard.set(id.uuidString,forKey:PhoneState.receipt)
        } else {try PhoneVault.put(prior)}
    }
    func unlink() throws {
        guard !working && !provisional && activeRead==nil else {throw PhoneIssue.busy}
        try PhoneVault.put(nil)
        UserDefaults.standard.removeObject(forKey:PhoneState.receipt)
        cancelLogin()
    }
    func snapshot() throws -> PhoneState? {try PhoneVault.load()}

    func fetch(manual:Bool,networkReturned:Bool=false) async throws -> PhoneState? {
        // A just-expired background request may still be saving a rotated session.
        if let previous=activeRead,previous.isCancelled {_ = await previous.result}
        try Task.checkCancellation()
        guard let state=try PhoneVault.load() else {return nil}
        guard state.authorized else {throw PhoneIssue.different}
        if state.needsLogin {throw PhoneIssue.auth}
        if let activeRead {return try await join(activeRead)}
        guard state.ready(at:Date(),manual:manual,networkReturned:networkReturned) else {
            if let issue=state.lastFailure {throw issue}
            return state
        }
        try ensureAvailable()
        let task=Task {try await read(state)}
        activeRead=task
        return try await join(task)
    }

    // Foreground, personal automation and BGAppRefresh share one request.
    // Cancelling one caller must not abort a read that another caller still needs.
    private func join(_ task:Task<PhoneState,Error>) async throws -> PhoneState {
        let reader=UUID()
        readers.insert(reader)
        return try await withTaskCancellationHandler {
            let result=await task.result
            try Task.checkCancellation()
            let state=try result.get()
            guard state.authorized else {throw PhoneIssue.different}
            return state
        } onCancel:{
            Task {await self.cancelReader(reader)}
        }
    }

    private func cancelReader(_ reader:UUID) {
        if readers.remove(reader) != nil && readers.isEmpty {activeRead?.cancel()}
    }

    private func read(_ initial:PhoneState) async throws -> PhoneState {
        defer {activeRead=nil;readers.removeAll()}
        try Task.checkCancellation()
        var state=initial
        let started=ProcessInfo.processInfo.systemUptime
        var serverDelay:Int?
        do {
            let reply=try await request(["op":"read","vin":state.vin,"session":state.session])
            serverDelay=reply.retryAfter
            if let session=reply.session {state.session=session}
            try reply.check()
            guard let sample=reply.reading else {throw PhoneIssue.temporary}
            try state.accept(sample,now:Date())
            state.lastDurationMS=Int(max(0,ProcessInfo.processInfo.systemUptime-started)*1000)
        } catch {
            if !Task.isCancelled || serverDelay != nil || (error as? PhoneIssue) == .limited || (error as? PhoneIssue) == .auth {
                state.fail(error as? PhoneIssue ?? .temporary,now:Date(),serverDelay:serverDelay)
            }
            try PhoneVault.put(state)
            throw error
        }
        try PhoneVault.put(state)
        return state
    }
}

extension PhoneState {
    func batch(since start:Date?) throws -> OwnerBatch {
        guard let latest=queue.last else {throw PhoneIssue.temporary}
        let points=queue.map(\.point).filter{$0.at >= (start ?? .distantPast)}
        guard !points.isEmpty else {throw PhoneIssue.delayed}
        return OwnerBatch(vehicle:label,issued:latest.point.checked,readings:points,tyres:latest.tyres_kpa,cabin:latest.cabin_c,signals:latest.signals)
    }
}
