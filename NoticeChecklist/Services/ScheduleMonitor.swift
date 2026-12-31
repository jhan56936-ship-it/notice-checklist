import BackgroundTasks
import EventKit
import NoticeCore
import UserNotifications

/// 앱이 켜져 있을 때는 바뀔 때마다, 꺼져 있을 때는 iOS가 깨워 줄 때마다 일정을 다시 확인하고 알림을 새로 예약한다.
@MainActor
final class ScheduleMonitor {
    static let shared = ScheduleMonitor()
    nonisolated static let taskID = "com.noticechecklist.app.refresh"

    private var observers: [NSObjectProtocol] = []
    private var pending: Task<Void, Never>?

    private init() {
        observers.append(NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: nil, queue: .main) { _ in
            Task { @MainActor in
                CalendarService.shared.pullLinkedChanges()
                NotificationCenter.default.post(name: .scheduleDidChange, object: nil)
            }
        })
        observers.append(NotificationCenter.default.addObserver(forName: .scheduleDidChange, object: nil, queue: .main) { _ in
            Task { @MainActor in ScheduleMonitor.shared.rescheduleSoon() }
        })
    }

    func refresh() async {
        CalendarService.shared.pullLinkedChanges()
        await reschedule()
        NotificationCenter.default.post(name: .scheduleDidChange, object: nil)
    }

    /// 연달아 바뀌면 마지막 한 번만 다시 예약한다.
    private func rescheduleSoon() {
        pending?.cancel()
        pending = Task {
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { await reschedule() }
        }
    }

    func requestNotificationAccess() async -> Bool {
        let granted = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        if granted { await reschedule() }
        return granted
    }

    private func reschedule() async {
        let center = UNUserNotificationCenter.current()
        guard await center.notificationSettings().authorizationStatus == .authorized else { return }
        let calendar = CalendarService.shared.calendar
        let now = Date()
        let start = calendar.startOfDay(for: now)
        let agenda = CalendarService.shared.agenda(from: start, to: calendar.date(byAdding: .day, value: 8, to: start)!)
        let plan = NotificationPlanner().plan(agenda: agenda, now: now, includeBriefing: AppSettings.briefing)

        center.removeAllPendingNotificationRequests()
        for planned in plan {
            let content = UNMutableNotificationContent()
            content.title = planned.title
            content.body = planned.body
            content.sound = .default
            if let id = planned.noticeID { content.userInfo = ["noticeID": id.uuidString] }
            let components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: planned.fireDate)
            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            try? await center.add(UNNotificationRequest(identifier: planned.id, content: content, trigger: trigger))
        }
    }

    // MARK: - 백그라운드

    nonisolated static func registerBackgroundTask() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: taskID, using: .main) { task in
            scheduleBackgroundTask()
            let work = Task { @MainActor in
                await shared.refresh()
                task.setTaskCompleted(success: !Task.isCancelled)
            }
            task.expirationHandler = { work.cancel() }
        }
    }

    nonisolated static func scheduleBackgroundTask() {
        let request = BGAppRefreshTaskRequest(identifier: taskID)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 4 * 3600)
        try? BGTaskScheduler.shared.submit(request)
    }
}
