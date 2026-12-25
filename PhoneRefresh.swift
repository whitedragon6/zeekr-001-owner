import BackgroundTasks
import Network
import UIKit

enum PhoneRefresh {
    private static let name="io.github.whitedragon6.owner001.refresh"
    static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier:name,using:nil) { task in
            let work=Task {
                do {
                    guard let state=try await PhoneFeed.shared.snapshot(), state.authorized,!state.needsLogin else {
                        task.setTaskCompleted(success:true);return
                    }
                    schedule()
                    try Task.checkCancellation()
                    _ = try await PhoneFeed.shared.fetch(manual:false)
                    task.setTaskCompleted(success:!Task.isCancelled)
                } catch {
                    if case PhoneIssue.auth = error {cancel()}
                    task.setTaskCompleted(success:false)
                }
            }
            task.expirationHandler={work.cancel()}
        }
    }
    static func schedule() {
        let job=BGAppRefreshTaskRequest(identifier:name)
        job.earliestBeginDate=Date().addingTimeInterval(15*60)
        do {try BGTaskScheduler.shared.submit(job);UserDefaults.standard.set(false,forKey:"phone.bg.unavailable")}
        catch {UserDefaults.standard.set(true,forKey:"phone.bg.unavailable")}
    }
    static func cancel() {BGTaskScheduler.shared.cancel(taskRequestWithIdentifier:name)}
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
                guard reconnected, UIApplication.shared.applicationState == .active,let store,
                      store.phoneLinked,!store.phoneNeedsLogin else {return}
                await store.refreshOwner(manual:false,networkReturned:true)
            }
        }
        monitor.start(queue:DispatchQueue(label:"owner.connectivity"))
    }
    deinit {monitor.cancel()}
}
