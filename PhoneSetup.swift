import SwiftUI

struct PhoneSetup: View {
    @ObservedObject var store: DriveStore
    let spec: VehicleSpec?
    let saved: (Bool) -> Void
    @AppStorage("phone.bg.unavailable") private var backgroundUnavailable=false
    @State private var mobile = ""
    @State private var verification = ""
    @State private var expiresAt: Date?
    @State private var expired = false
    @State private var loginTask: Task<Void, Never>?
    private var sent: Bool { expiresAt != nil }
    @State private var confirmSMS = false
    @State private var disconnect = false

    private var validNumber: Bool {
        mobile.range(of: #"^1[0-9]{10}$"#, options: .regularExpression) != nil
    }
    private var validCode: Bool {
        verification.range(of: #"^[0-9]{4,8}$"#, options: .regularExpression) != nil
    }

    private var paused:Bool {store.phoneLinked && !store.connected && !store.phoneNeedsLogin}
    var body: some View {
        if store.phoneLinked {
            Section {
                Label(store.phoneNeedsLogin ? "请重新登录原副账号" : store.connected ? "手机直连" : "直连已暂停", systemImage: "iphone")
                    .font(.headline)
                SyncTimes(store: store)
            } header: { Text("同步状态") } footer: {
                if store.connected && !store.phoneNeedsLogin {
                    Text(backgroundUnavailable ? "系统未接受后台刷新，请检查后台 App 刷新设置。打开 App 时仍会检查。" : "后台刷新由 iOS 安排，可能漏记。可在快捷指令的个人自动化中添加「手机刷新车况」，按需补采。")
                }
            }
        }
        if !store.phoneAvailable {
            Section { Text("此版本未包含手机直连组件。请使用支持直连的版本。") }
        } else if !store.phoneLinked || store.phoneNeedsLogin {
            if loginTask != nil {
                Section {
                    ProgressView("正在连接极氪服务")
                    Button("取消本次登录", role: .cancel) { reset() }
                } footer: { Text("已发出的短信无法撤回。取消后不会自动重试。") }
            } else if store.phoneChoices.isEmpty {
                account.task(id: expiresAt) { await expireLogin() }
            } else {
                vehicles.task(id: expiresAt) { await expireLogin() }
            }
        }
        if store.phoneLinked {
            Section {
                Button(paused ? "清除旧会话并重新登录":"断开手机直连", role: .destructive) { disconnect = true }.disabled(store.syncing)
            } footer: {
                Text(paused ? "当前安装无法核对旧会话。确认清除后回到登录页，不会自动发短信。已保存的历史不会删除。":"移除这台手机上的登录会话，保留已同步的记录。")
            }
            .confirmationDialog(paused ? "清除本机的旧登录会话？":"断开这台手机的直连？", isPresented: $disconnect, titleVisibility: .visible) {
                Button(paused ? "清除旧会话":"断开直连", role: .destructive) {
                    reset()
                    Task { await store.unlinkPhone() }
                }
            }
        }
    }

    private var account: some View {
        Section {
            Text("请使用获授权的极氪分享副账号。若 Mac 正在使用同一账号，请先暂停采集。非官方接入可能导致同号掉线或受限。")
                .font(.subheadline)
            if sent {
                LabeledContent("已申请短信", value: "尾号 " + mobile.suffix(4)).privacySensitive()
                Text("请在申请后 5 分钟内完成验证和选车。").font(.footnote).foregroundStyle(.secondary)
                SecureField("短信验证码", text: $verification)
                    .textContentType(.oneTimeCode).keyboardType(.numberPad)
                    .privacySensitive()
                Button("登录并读取车况") {
                    guard let spec, validCode else {return}
                    let first = store.isDemo, code = verification
                    verification = ""
                    loginTask = Task {
                        defer { loginTask = nil }
                        guard !Task.isCancelled else { return }
                        if await store.loginPhone(code, spec: spec) { saved(first) }
                    }
                }.disabled(spec == nil || !validCode)
                Button("更换号码") { reset() }
            } else {
                if expired {
                    Text("本次验证已过期，请重新申请短信。").font(.footnote).foregroundStyle(.orange)
                }
                SecureField("中国大陆手机号", text: $mobile)
                    .keyboardType(.numberPad).textContentType(.telephoneNumber)
                    .privacySensitive()
            }
            TimelineView(.periodic(from: .now, by: 1)) { tick in
                let seconds = max(0, Int(ceil(store.phoneSMSAllowedAt.timeIntervalSince(tick.date))))
                Button(seconds > 0 ? "\(seconds) 秒后可重新申请" : sent ? "重新申请一次短信" : "获取短信验证码") {
                    confirmSMS = true
                }
                .monospacedDigit().disabled(!validNumber || spec == nil || seconds > 0)
            }
            if spec == nil {
                Text("请先填写车型和标称电池容量。").font(.footnote).foregroundStyle(.secondary)
            }
        } header: { Text("极氪分享副账号") } footer: {
            Text("手机直接读取极氪云端车况。会话仅保存在本机钥匙串，重启后首次解锁即可在锁屏时刷新。账号本身可能有车控权限，请勿使用主账号。短信仅在你确认后申请一次，不会自动重发。")
        }
        .disabled(store.syncing)
        .confirmationDialog("向尾号 \(mobile.suffix(4)) 的副账号申请一次验证码？",
                            isPresented: $confirmSMS, titleVisibility: .visible) {
            Button("确认申请短信") {
                guard validNumber, !store.syncing, Date() >= store.phoneSMSAllowedAt else {return}
                expiresAt = nil
                expired = false
                verification = ""
                let number = mobile
                loginTask = Task {
                    defer { loginTask = nil }
                    guard !Task.isCancelled else {return}
                    if await store.sendPhoneSMS(number), !Task.isCancelled {
                        expiresAt = Date().addingTimeInterval(300)
                    }
                }
            }
        }
    }

    private var vehicles: some View {
        Section {
            ForEach(Array(store.phoneChoices.enumerated()), id: \.offset) { index, suffix in
                Button("车架号末六位  " + suffix) {
                    guard let spec else {return}
                    let first = store.isDemo
                    loginTask = Task {
                        defer { loginTask = nil }
                        guard !Task.isCancelled else { return }
                        if await store.selectPhoneVehicle(index, spec: spec) { saved(first) }
                    }
                }.privacySensitive().disabled(spec == nil)
            }
            if store.syncError != nil {
                Text("请核对授权后再点选同一辆车重试，或取消选择后重新登录。").font(.footnote)
            }
            Button("取消选择") { reset() }
        } header: { Text("选择要读取的车辆") } footer: {
            Text("请与极氪 App 中的车辆核对。已有记录时，请选择原来的车辆。")
        }
        .disabled(store.syncing)
    }

    private func expireLogin() async {
        guard let deadline = expiresAt else { return }
        do { try await Task.sleep(for: .seconds(max(0, deadline.timeIntervalSinceNow))) }
        catch { return }
        guard !Task.isCancelled, expiresAt == deadline, loginTask == nil else {return}
        verification = ""
        expired = true
        expiresAt = nil
        store.cancelPhoneLogin()
    }

    private func reset() {
        loginTask?.cancel()
        mobile = ""
        verification = ""
        expiresAt = nil
        expired = false
        store.cancelPhoneLogin()
    }
}
