import UIKit
import SwiftUI
import Combine
import WebKit
import UserNotifications
import PhotosUI
import Vision
import ImageIO
import UniformTypeIdentifiers

@main
final class AppDelegate: UIResponder, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        PhoneRefresh.register()
        return true
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
        willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }
}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        let screen = VehicleController()
        window.rootViewController = screen
        if let url = connectionOptions.urlContexts.first?.url { screen.openPage(url) }
        self.window = window
        window.makeKeyAndVisible()
    }

    func sceneDidEnterBackground(_ scene: UIScene) {
        if let screen=window?.rootViewController as? VehicleController, screen.canRefreshInBackground {
            PhoneRefresh.schedule()
        }
    }

    func sceneDidBecomeActive(_ scene: UIScene) {
        (window?.rootViewController as? VehicleController)?.deliverCapture()
    }

    func scene(_ scene: UIScene, openURLContexts contexts: Set<UIOpenURLContext>) {
        guard let url = contexts.first?.url else { return }
        (window?.rootViewController as? VehicleController)?.openPage(url)
    }
}

private final class Bridge: NSObject, WKScriptMessageHandler {
    weak var owner: VehicleController?
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        owner?.receive(message)
    }
}

private final class VehicleController: UIViewController, WKNavigationDelegate, WKUIDelegate, PHPickerViewControllerDelegate {
    private let index = Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "Web")
    private var web: WKWebView!

    private let store = DriveStore()
    private let relay = ControlRelay()
    private var reachability:PhoneReachability?
    var canRefreshInBackground:Bool {store.phoneLinked && store.connected && !store.phoneNeedsLogin}
    private var cockpit: UIHostingController<Cockpit>!
    private var pendingPage: String?
    private var ready = false
    private var ownerMode: AnyCancellable?

    func openPage(_ url: URL) {
        if url.scheme=="xingzhi001owner",url.host=="control-return" {
            relay.receiveReturn(url,store:store)
            return
        }
        guard !store.isDemo, let page = ShortcutRoute.page(url) else { return }
        let routes: [String:Deck] = ["home":.home, "charge":.route, "cost":.cost, "range":.history]
        if let tab=routes[page] {
            store.tab=tab
            pendingPage=nil
            if ready { showDashboard() }
        } else {
            pendingPage = page
            displayPendingPage()
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard !store.isDemo, webView === web else { return }
        ready = isIndex(webView.url)
        forwardSnapshot()
        displayPendingPage()
        deliverCapture()
    }

    @objc private func captureUpdated(_ notification: Notification) { deliverCapture() }

    func deliverCapture() {
        guard !store.isDemo, ready, isIndex(web.url) else { return }
        let incoming=store.automatic ? nil : CaptureInbox.pending()
        store.pendingShot=incoming != nil
        reply("iosPending", incoming ?? [:])
    }

    private func displayPendingPage() {
        guard !store.isDemo, ready, let page = pendingPage, isIndex(web.url), presentedViewController == nil else { return }
        pendingPage = nil
        view.endEditing(true)
        store.toolTab=store.tab
        store.toolPage=page
        web.callAsyncJavaScript("""
            if (!document.querySelector('dialog[open]')) {
                window.iosFeed(snapshot)
                window.go(dest === 'reading' ? 'home' : dest)
                if (dest === 'reading' && !snapshot.automatic) window.openEdit()
            }
            """, arguments: ["dest": page, "snapshot": snapshot], in: nil, in: .page, completionHandler: nil)
    }

    private var snapshot: [String:Any] {
        var body: [String:Any] = ["automatic":store.automatic, "capacity":store.capacity, "basis":store.basis, "measured":store.journey.eligibleCount>0,
                                  "reserve":UserDefaults.standard.object(forKey:"trip.reserve") as? Double ?? 15.0]
        // Web already owns the manual reference and samples. Only share independent estimates.
        if store.journey.eligibleCount>0 || (store.manualRate == nil && store.importedRate == nil),
           let rate=store.rate { body["rate"]=rate }
        if let car=store.localReading {
            let fmt=ISO8601DateFormatter()
            fmt.formatOptions=[.withInternetDateTime,.withFractionalSeconds]
            body["at"]=fmt.string(from:car.at)
            body["soc"]=car.soc
            body["range"]=car.range as Any? ?? NSNull()
            body["odometer"]=car.odometer as Any? ?? NSNull()
        }
        return body
    }

    private func forwardSnapshot() {
        guard !store.isDemo, ready else { return }
        if store.automatic && store.pendingShot { store.pendingShot=false }
        reply("iosFeed",snapshot)
    }

    @objc private func showDashboard() {
        guard !store.isDemo, ready else { return }
        view.endEditing(true)
        web.evaluateJavaScript("if (document.querySelector('dialog[open]')) document.querySelector('dialog[open]').close()")
        store.toolPage=nil
    }

    private func mutate(_ add:LedgerItem?, remove:String?) {
        guard !store.isDemo, ready, isIndex(web.url) else {store.bookError="账本加载中，请稍后再试。";return}
        var change:[String:Any]=[:]
        if let add, let encoded=try? JSONEncoder().encode(add),let obj=try? JSONSerialization.jsonObject(with:encoded) {
            change["add"]=obj
        } else if let remove {change["remove"]=remove} else {return}
        web.callAsyncJavaScript("return window.iosLedgerChange(change)", arguments:["change":change],in:nil,in:.page){[weak self] result in
            if (try? result.get()) as? Bool != true {self?.store.bookError="未能保存本次变更，请核对账本或存储空间。"}
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        reachability=PhoneReachability(store)
        NotificationCenter.default.addObserver(self, selector: #selector(captureUpdated(_:)),
            name: CaptureInbox.updated, object: nil)
        view.backgroundColor = .systemGroupedBackground
        overrideUserInterfaceStyle = .unspecified
        store.openTool = { [weak self] page in
            guard let self, !self.store.isDemo else { return }
            self.pendingPage=page
            self.displayPendingPage()
        }
        store.updateWeb = { [weak self] in self?.forwardSnapshot() }
        store.mutateBill = { [weak self] add,remove in self?.mutate(add,remove:remove) }
        let screen=UIHostingController(rootView:Cockpit(store:store,relay:relay))
        cockpit=screen
        screen.safeAreaRegions = .all
        addChild(screen)
        screen.view.translatesAutoresizingMaskIntoConstraints=false
        screen.view.backgroundColor = .clear
        view.addSubview(screen.view)
        NSLayoutConstraint.activate([screen.view.topAnchor.constraint(equalTo:view.topAnchor),screen.view.bottomAnchor.constraint(equalTo:view.bottomAnchor),screen.view.leadingAnchor.constraint(equalTo:view.leadingAnchor),screen.view.trailingAnchor.constraint(equalTo:view.trailingAnchor)])
        screen.didMove(toParent:self)
        store.closeTool = { [weak self] in self?.showDashboard() }
        ownerMode = store.$isDemo.first(where: { !$0 }).receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.loadTools() }
    }

    private func loadTools() {
        guard !store.isDemo else { return }
        guard let index else { showFailure(); return }
        let rules = """
        [{"trigger":{"url-filter":".*"},"action":{"type":"block"}},
         {"trigger":{"url-filter":"^file:"},"action":{"type":"ignore-previous-rules"}},
         {"trigger":{"url-filter":"^data:"},"action":{"type":"ignore-previous-rules"}},
         {"trigger":{"url-filter":"^blob:"},"action":{"type":"ignore-previous-rules"}}]
        """
        WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "OfflineOnly",
            encodedContentRuleList: rules) { [weak self] list, _ in
            guard let self, !self.store.isDemo else { return }
            guard let list else { showFailure(); return }
            let config = WKWebViewConfiguration()
            config.websiteDataStore = .default()
            config.userContentController.add(list)
            config.userContentController.addUserScript(WKUserScript(
                source: "window.batteryKWh = \(store.capacity); window.automaticVehicle = \(store.automatic);",
                injectionTime: .atDocumentStart, forMainFrameOnly: true))
            let bridge = Bridge()
            bridge.owner = self
            for name in ["pickVehicle", "scheduleReminder", "shareFile", "openChargingMap", "clearLocalAlert", "captureDone","legacyState"] {
                config.userContentController.add(bridge, name: name)
            }
            let browser = WKWebView(frame: .zero, configuration: config)
            web = browser
            store.toolsView=browser
            browser.overrideUserInterfaceStyle = .unspecified
            browser.navigationDelegate = self
            browser.uiDelegate = self
            browser.translatesAutoresizingMaskIntoConstraints = false
            browser.scrollView.contentInsetAdjustmentBehavior = .never
            browser.frame = view.bounds
            browser.loadFileURL(index, allowingReadAccessTo: index.deletingLastPathComponent())
        }
    }

    private func showFailure() {
        let label = UILabel(frame: view.bounds.insetBy(dx: 24, dy: 12))
        label.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        label.numberOfLines = 0
        label.textAlignment = .center
        label.text = "无法打开本地页面。请检查 Web 文件夹和离线访问规则。"
        view.addSubview(label)
    }

    private func isIndex(_ url: URL?) -> Bool {
        guard let url, let index, url.isFileURL, (url.host ?? "") == (index.host ?? "") else { return false }
        return url.standardizedFileURL.path == index.standardizedFileURL.path
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        decisionHandler(action.targetFrame?.isMainFrame == true && isIndex(action.request.url) ? .allow : .cancel)
    }

    private func ask(_ message: String, accept: String, canCancel: Bool = true, reply: @escaping (Bool) -> Void) {
        guard presentedViewController == nil else { reply(false); return }
        let alert = UIAlertController(title: "极氪车主手记", message: message, preferredStyle: .alert)
        if canCancel { alert.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in reply(false) }) }
        alert.addAction(UIAlertAction(title: accept, style: .default) { _ in reply(true) })
        present(alert, animated: true)
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        ask(message, accept: "知道了", canCancel: false) { _ in completionHandler() }
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        ask(message, accept: "确认", reply: completionHandler)
    }

    private func reply(_ callback: String, _ value: Any) {
        guard !store.isDemo, ready, isIndex(web.url) else { return }
        web.callAsyncJavaScript("window[callback]?.(value)", arguments: ["callback": callback, "value": value],
                                in: nil, in: .page, completionHandler: nil)
    }

    func receive(_ message: WKScriptMessage) {
        guard !store.isDemo, message.webView === web, message.frameInfo.isMainFrame,
              isIndex(message.frameInfo.request.url), isIndex(web.url),
              let body = message.body as? [String: Any] else { return }
        switch message.name {
        case "legacyState":
            // The Web form sends reserve only on explicit save, restore or erase.
            if let value=body["reserve"] as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID(),
               (0...100).contains(value.doubleValue) {
                UserDefaults.standard.set(value.doubleValue,forKey:"trip.reserve")
            }
            if !store.automatic, body["eraseReadings"] as? Bool == true { store.clearLocalReadings() }
            if let bills=body["bills"],let data=try? JSONSerialization.data(withJSONObject:bills),
               let items=try? JSONDecoder().decode([LedgerItem].self,from:data) {store.bills=items}
            if body["real"] as? Bool == true,let rate=body["rate"] as? Double,(0.5...15).contains(rate) {
                store.manualRate=rate
                store.importedRate=nil
            } else {
                // A message queued before a profile edit can carry the old km-per-percent.
                store.manualRate=nil
                store.importedRate=(body["referenceCost"] as? Double).flatMap {
                    (5...150).contains($0) ? store.capacity / $0 : nil
                }
            }
            let fmt=ISO8601DateFormatter()
            fmt.formatOptions=[.withInternetDateTime,.withFractionalSeconds]
            if !store.automatic, let source=body["source"] as? [String:Any], let at=source["at"] as? String,let date=fmt.date(from:at),
               date<=Date(),let soc=source["soc"] as? Double,(0...100).contains(soc) {
                let reading=CarReading(at:date,checked:date,soc:soc,range:source["range"] as? Double,odometer:source["odometer"] as? Double)
                if store.localReading != reading { store.recordLocal(reading) }
            }
            forwardSnapshot()
        case "captureDone":
            guard !store.automatic, let id = body["id"] as? String, UUID(uuidString: id) != nil else { return }
            CaptureInbox.consume(id: id)
            deliverCapture()
        case "pickVehicle":
            guard !store.automatic else { return }
            ask("从系统相册选一张截图，仅在本机识别文字。", accept: "选择截图") { [weak self] yes in
                guard let self, !self.store.automatic else { return }
                guard yes else { reply("iosVehicleText", ""); return }
                var config = PHPickerConfiguration()
                config.filter = .images
                config.selectionLimit = 1
                let picker = PHPickerViewController(configuration: config)
                picker.delegate = self
                present(picker, animated: true)
            }
        case "clearLocalAlert":
            guard let kind = body["kind"] as? String, ["停车","充电"].contains(kind) else {return}
            let id = kind == "停车" ? "local-parking" : "local-charge"
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers:[id])
            reply("iosClearResult", true)
        case "scheduleReminder": schedule(body)
        case "shareFile": share(body)
        case "openChargingMap":
            ask("用高德搜索「充电站」？仅传这个搜索词。高德可能另行请求定位，请在停车后操作。", accept: "打开高德") { [weak self] yes in
                guard yes, let self, !self.store.isDemo else { return }
                var search=URLComponents()
                search.scheme="iosamap"
                search.host="poi"
                search.queryItems=[URLQueryItem(name:"sourceApplication",value:"Xingzhi001Owner"),
                                   URLQueryItem(name:"name",value:"充电站"),URLQueryItem(name:"dev",value:"1")]
                guard let url=search.url else {return}
                UIApplication.shared.open(url) { ok in
                    if !ok { self.ask("无法打开高德地图 App。",accept:"知道了",canCancel:false){_ in} }
                }
            }
        default: break
        }
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        guard !store.automatic else { return }
        guard let provider = results.first?.itemProvider else { reply("iosVehicleText", ""); return }
        provider.loadFileRepresentation(forTypeIdentifier: UTType.image.identifier) { [weak self] url, _ in
            let text = autoreleasepool { url.flatMap { try? Self.recognize($0) } ?? "" }
            DispatchQueue.main.async {
                guard let self, !self.store.automatic else { return }
                self.reply("iosVehicleText", text)
            }
        }
    }

    nonisolated private static func recognize(_ url: URL) throws -> String {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 3600]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return "" }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.usesLanguageCorrection = false
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }

    private func schedule(_ body: [String: Any]) {
        let center = UNUserNotificationCenter.current()
        guard let num = body["time"] as? NSNumber, CFGetTypeID(num) != CFBooleanGetTypeID(),
              let kind = body["kind"] as? String, ["停车", "充电"].contains(kind),
              (0...253402300799999).contains(num.doubleValue) else { reply("iosReminderResult", false); return }
        let date = Date(timeIntervalSince1970: num.doubleValue / 1000)
        guard date > Date() else { reply("iosReminderResult", false); return }
        let when = date.formatted(date: .abbreviated, time: .shortened)
        ask("在\(when)设置一次\(kind)提醒？将替换同类提醒。按设定时间触发，无法判断车辆状态。", accept: "设置提醒") { [weak self] yes in
            guard let self else { return }
            guard yes else { reply("iosReminderResult", false); return }
            Task { @MainActor in
                do {
                    guard try await center.requestAuthorization(options: [.alert, .sound]), date.timeIntervalSinceNow >= 1 else {
                        self.reply("iosReminderResult", false); return
                    }
                    let content = UNMutableNotificationContent()
                    content.title = "\(kind)提醒"
                    content.body = kind == "停车" ? "请检查停车情况和剩余时间。" : "请查看车辆电量与充电状态。"
                    content.sound = .default
                    let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, date.timeIntervalSinceNow), repeats: false)
                    try await center.add(UNNotificationRequest(identifier: kind == "停车" ? "local-parking" : "local-charge", content: content, trigger: trigger))
                    self.reply("iosReminderResult", true)
                } catch { self.reply("iosReminderResult", false) }
            }
        }
    }

    private func share(_ body: [String: Any]) {
        guard presentedViewController == nil, let name = body["name"] as? String, let text = body["text"] as? String,
              !text.isEmpty, text.utf8.count <= 8 * 1024 * 1024,
              let suffix = ["json", "ics"].first(where: { name.hasSuffix("." + $0) }) else {
            reply("iosShareResult", false); return
        }
        if store.automatic && suffix == "json" {
            guard let backup = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String:Any],
                  let data = backup["data"] as? [String:Any],
                  ["soc", "range", "odometer", "updatedAt", "reported"].allSatisfy({ data[$0] is NSNull }) else {
                reply("iosShareResult", false); return
            }
        }
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let file = dir.appendingPathComponent(suffix == "json" ? "极氪车主手记-备份.json" : "极氪车主手记-提醒.ics")
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: false)
            try Data(text.utf8).write(to: file, options: [.atomic, .completeFileProtection])
        } catch {
            try? fm.removeItem(at: dir)
            reply("iosShareResult", false); return
        }
        let sheet = UIActivityViewController(activityItems: [file], applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = view
        sheet.popoverPresentationController?.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
        sheet.completionWithItemsHandler = { [weak self] _, done, _, _ in
            try? fm.removeItem(at: dir)
            self?.reply("iosShareResult", done)
        }
        present(sheet, animated: true)
    }
}

// URLs only navigate. They cannot pass form data, speak, share, connect or schedule.
enum ShortcutRoute {
    static func page(_ url: URL) -> String? {
        for page in ["brief","charge","cost","parking","range","home","board"] {
            if url.absoluteString == "xingzhi001owner://open/" + page { return page }
        }
        return nil
    }
}
