import EventKitUI
import NoticeCore
import UIKit

/// AI, 캘린더, 알림 연결 상태.
final class SettingsViewController: UITableViewController {
    private enum Row: CaseIterable { case ai, key, model, calendar, target, reminders, notifications, briefing }
    private let sections: [(title: String, footer: String, rows: [Row])] = [
        ("AI", "켜면 안내문 글자와 질문에 필요한 일정이 OpenRouter와 고른 AI 회사로 전송돼요. 사진은 보내지 않아요. 끄면 모든 분석을 기기 안에서만 해요.", [.ai, .key, .model]),
        ("연동", "iPhone에 추가된 iCloud·Google 등의 캘린더를 모두 읽어요. 한쪽에서 바꾸면 체크리스트에도 반영돼요.", [.calendar, .target, .reminders]),
        ("알림", "마감 전날 저녁 8시와 당일 아침 8시에 알려 드려요. 앱을 닫아도 iOS가 허락할 때마다 일정을 다시 확인해요.", [.notifications, .briefing]),
    ]
    private var keyStatus: String?
    private var notificationsOn = false

    init() { super.init(style: .insetGrouped) }
    required init?(coder: NSCoder) { fatalError() }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        refresh()
    }

    private func refresh() {
        tableView.reloadData()
        Task {
            let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
            notificationsOn = status == .authorized
            tableView.reloadData()
        }
    }

    override func numberOfSections(in tableView: UITableView) -> Int { sections.count }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { sections[section].rows.count }
    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? { sections[section].title }
    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? { sections[section].footer }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell()
        var content = UIListContentConfiguration.valueCell()
        let service = CalendarService.shared
        cell.accessoryType = .disclosureIndicator
        switch sections[indexPath.section].rows[indexPath.row] {
        case .ai:
            content.text = "AI로 정리하고 묻기"
            cell.accessoryView = toggle(AppSettings.aiConsent, label: "AI로 정리하고 묻기") { [weak self] in self?.setAI($0) }
        case .key:
            content.text = "OpenRouter API 키"
            content.secondaryText = APIKeyStore.shared.key == nil ? "등록 안 됨" : keyStatus ?? "등록됨"
        case .model:
            content.text = "모델"
            content.secondaryText = AppSettings.model.split(separator: "/").last.map(String.init)
        case .calendar:
            content.text = "캘린더"
            content.secondaryText = service.canReadEvents ? "연결됨" : "연결하기"
        case .target:
            content.text = "일정을 저장할 캘린더"
            content.secondaryText = service.canReadEvents ? service.targetCalendar?.title : "–"
        case .reminders:
            content.text = "미리 알림"
            content.secondaryText = service.canUseReminders ? "연결됨" : "연결하기"
        case .notifications:
            content.text = "기한 알림"
            content.secondaryText = notificationsOn ? "켜짐" : "켜기"
        case .briefing:
            content.text = "아침 8시 하루 요약"
            cell.accessoryView = toggle(AppSettings.briefing, label: "아침 8시 하루 요약") { isOn in
                AppSettings.briefing = isOn
                Task { await ScheduleMonitor.shared.refresh() }
            }
        }
        cell.contentConfiguration = content
        if cell.accessoryView != nil { cell.selectionStyle = .none }
        return cell
    }

    private func toggle(_ isOn: Bool, label: String, action: @escaping (Bool) -> Void) -> UISwitch {
        let control = UISwitch()
        control.isOn = isOn
        control.accessibilityLabel = label
        control.addAction(UIAction { action(($0.sender as! UISwitch).isOn) }, for: .valueChanged)
        return control
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let service = CalendarService.shared
        switch sections[indexPath.section].rows[indexPath.row] {
        case .ai, .briefing: break
        case .key: editKey()
        case .model: navigationController?.pushViewController(ModelPickerViewController(), animated: true)
        case .calendar: connect(service.canReadEvents) { try await service.requestCalendarAccess() }
        case .reminders: connect(service.canUseReminders) { try await service.requestReminderAccess() }
        case .target: chooseCalendar()
        case .notifications:
            guard !notificationsOn else { return openSystemSettings() }
            Task {
                if await ScheduleMonitor.shared.requestNotificationAccess() { refresh() } else { openSystemSettings() }
            }
        }
    }

    // MARK: - AI

    private func setAI(_ isOn: Bool) {
        guard isOn else {
            AppSettings.aiConsent = false
            return refresh()
        }
        Task {
            let agreed = await confirm("외부 AI로 보내도 될까요?", "안내문에서 읽은 글자, 비서에게 한 질문, 답에 필요한 캘린더 일정이 OpenRouter와 고른 AI 회사로 전송돼요. 입력을 모아 학습에 쓰는 회사는 제외하도록 요청해요.", action: "동의하고 켜기")
            AppSettings.aiConsent = agreed
            refresh()
            if agreed, APIKeyStore.shared.key == nil { editKey() }
        }
    }

    private func editKey() {
        let alert = UIAlertController(title: "OpenRouter API 키", message: "openrouter.ai/keys에서 만든 키를 붙여넣어 주세요. 이 기기의 키체인에만 저장해요.", preferredStyle: .alert)
        alert.addTextField { field in
            field.isSecureTextEntry = true
            field.placeholder = "sk-or-…"
        }
        alert.addAction(UIAlertAction(title: "취소", style: .cancel))
        if APIKeyStore.shared.key != nil {
            alert.addAction(UIAlertAction(title: "키 삭제", style: .destructive) { [weak self] _ in
                APIKeyStore.shared.delete()
                self?.keyStatus = nil
                self?.refresh()
            })
        }
        alert.addAction(UIAlertAction(title: "저장", style: .default) { [weak self] _ in
            let key = alert.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !key.isEmpty { self?.saveKey(key) }
        })
        present(alert, animated: true)
    }

    private func saveKey(_ key: String) {
        let stored = APIKeyStore.shared.save(key)
        keyStatus = "확인 중…"
        refresh()
        Task {
            do {
                let info = try await AppSettings.client.keyInfo()
                keyStatus = info.limitRemaining.map { String(format: "정상 · 남은 한도 $%.2f", $0) } ?? "정상"
                if !stored { showAlert("키를 임시로만 기억해요", "이 빌드에서는 키체인을 쓸 수 없어, 앱을 끄면 다시 입력해야 해요.") }
            } catch {
                keyStatus = "확인 필요"
                showAlert("키를 확인하지 못했어요", error.localizedDescription)
            }
            refresh()
        }
    }

    // MARK: - 연동

    private func connect(_ connected: Bool, _ request: @escaping () async throws -> Void) {
        guard !connected else { return openSystemSettings() }
        Task {
            do {
                try await request()
                await ScheduleMonitor.shared.refresh()
            } catch { showAlert("연결하지 못했어요", error.localizedDescription) }
            refresh()
        }
    }

    private func chooseCalendar() {
        guard CalendarService.shared.canReadEvents else { return showAlert("캘린더를 먼저 연결해 주세요") }
        let chooser = EKCalendarChooser(selectionStyle: .single, displayStyle: .writableCalendarsOnly, entityType: .event, eventStore: CalendarService.shared.store)
        chooser.selectedCalendars = Set([CalendarService.shared.targetCalendar].compactMap { $0 })
        chooser.showsDoneButton = true
        chooser.showsCancelButton = true
        chooser.delegate = self
        present(UINavigationController(rootViewController: chooser), animated: true)
    }

    private func openSystemSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
    }
}

extension SettingsViewController: EKCalendarChooserDelegate {
    func calendarChooserDidFinish(_ chooser: EKCalendarChooser) {
        AppSettings.calendarID = chooser.selectedCalendars.first?.calendarIdentifier
        chooser.dismiss(animated: true)
        refresh()
    }

    func calendarChooserDidCancel(_ chooser: EKCalendarChooser) { chooser.dismiss(animated: true) }
}

/// OpenRouter에서 지금 쓸 수 있는 모델 목록.
final class ModelPickerViewController: UITableViewController, UISearchResultsUpdating {
    private var models: [OpenRouterModel] = []
    private var shown: [OpenRouterModel] = []

    init() { super.init(style: .insetGrouped) }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "모델"
        let search = UISearchController()
        search.searchResultsUpdater = self
        search.obscuresBackgroundDuringPresentation = false
        navigationItem.searchController = search
        navigationItem.hidesSearchBarWhenScrolling = false
        load()
    }

    private func load() {
        contentUnavailableConfiguration = UIContentUnavailableConfiguration.loading()
        Task {
            do {
                models = try await AppSettings.client.models()
                contentUnavailableConfiguration = nil
                updateSearchResults(for: navigationItem.searchController!)
            } catch {
                var failed = UIContentUnavailableConfiguration.empty()
                failed.image = UIImage(systemName: "wifi.exclamationmark")
                failed.text = "목록을 불러오지 못했어요"
                failed.secondaryText = error.localizedDescription
                failed.button = .bordered()
                failed.button.title = "다시 시도"
                failed.buttonProperties.primaryAction = UIAction { [weak self] _ in self?.load() }
                contentUnavailableConfiguration = failed
            }
        }
    }

    func updateSearchResults(for searchController: UISearchController) {
        let query = searchController.searchBar.text ?? ""
        shown = models.filter { query.isEmpty || $0.name.localizedStandardContains(query) || $0.id.localizedStandardContains(query) }
        tableView.reloadData()
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { shown.count }
    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? { shown.isEmpty ? nil : "가격은 100만 토큰당 입력/출력 달러예요." }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let model = shown[indexPath.row]
        let cell = UITableViewCell()
        var content = UIListContentConfiguration.subtitleCell()
        content.text = model.name
        if let input = model.inputPrice, let output = model.outputPrice {
            content.secondaryText = input == 0 && output == 0 ? "무료" : String(format: "$%.2f / $%.2f", input, output)
        } else { content.secondaryText = "가격이 요청마다 달라요" }
        content.secondaryTextProperties.color = .secondaryLabel
        cell.contentConfiguration = content
        cell.accessoryType = model.id == AppSettings.model ? .checkmark : .none
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        AppSettings.model = shown[indexPath.row].id
        navigationController?.popViewController(animated: true)
    }
}
