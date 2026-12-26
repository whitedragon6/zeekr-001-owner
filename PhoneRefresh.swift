import BackgroundTasks
import Network
import UIKit

enum PhoneRefresh {
    private static let name="io.github.whitedragon6.owner001.refresh"
    static let changed=Notification.Name("owner.phone.reading")
    private static let checkedKey="phone.bg.checked"
    static var lastCompleted:Date? {UserDefaults.standard.object(forKey:checkedKey) as? Date}
    static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier:name,using:nil) { task in
            let work=Task {
                do {
                    guard let state=try await PhoneFeed.shared.snapshot(), state.authorized,!state.needsLogin else {
                        task.setTaskCompleted(success:true);return
                    }
                    submit()
                    try Task.checkCancellation()
                    let latest=try await PhoneFeed.shared.fetch(manual:false)
                    if !Task.isCancelled,let latest,latest.authorized {
                        UserDefaults.standard.set(Date(),forKey:checkedKey)
                        NotificationCenter.default.post(name:changed,object:nil)
                    }
                    task.setTaskCompleted(success:!Task.isCancelled)
                } catch {
                    if case PhoneIssue.auth = error {cancel()}
                    task.setTaskCompleted(success:false)
                }
            }
            task.expirationHandler={work.cancel()}
        }
    }
    static func schedule(){
        BGTaskScheduler.shared.getPendingTaskRequests { pending in
            // Replacing an earlier request on every app switch postpones it.
            if pending.contains(where:{$0.identifier==name}) {return}
            Task {
                guard let s=try? await PhoneFeed.shared.snapshot(),s.authorized,!s.needsLogin else {return}
                submit()
            }
        }
    }
    private static func submit() {
        let job=BGAppRefreshTaskRequest(identifier:name)
        job.earliestBeginDate=Date().addingTimeInterval(15*60)
        do {try BGTaskScheduler.shared.submit(job);UserDefaults.standard.set(false,forKey:"phone.bg.unavailable")}
        catch {UserDefaults.standard.set(true,forKey:"phone.bg.unavailable")}
    }
    static func cancel() {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier:name)
        UserDefaults.standard.removeObject(forKey:checkedKey)
        UserDefaults.standard.removeObject(forKey:"phone.bg.unavailable")
    }
}

@MainActor final class PhoneReachability {
    private let monitor=NWPathMonitor()
    private var offline=false
    init(_ store:DriveStore) {
        monitor.pathUpdateHandler = { [weak store,weak self] path in
            let down=path.status != .satisfied
            Task { @MainActor in
                guard let self else {return}
                let reconnected=self.offline && !down
                self.offline=down
                if reconnected {store?.networkRestored()}
            }
        }
        monitor.start(queue:DispatchQueue(label:"owner.connectivity"))
    }
    deinit {monitor.cancel()}
}
