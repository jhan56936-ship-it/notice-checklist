import EventKitUI
import NoticeCore
import UIKit

/// 안내문 날짜와 휴대폰 캘린더 일정을 한 달력에서 본다.
final class AgendaViewController: UICollectionViewController {
    private enum Section: Int { case calendar, permission, overdue, day, upcoming }
    private enum Row: Hashable {
        case calendar, permission, empty
        case entry(AgendaEntry, Int)
    }

    private let calendar = CalendarService.shared.calendar
    private let calendarView = UICalendarView()
    private lazy var selection = UICalendarSelectionSingleDate(delegate: self)
    private var selectedDay = Date()
    private var agenda = Agenda(notices: [], events: [], calendar: CalendarService.shared.calendar)
    private var dataSource: UICollectionViewDiffableDataSource<Section, Row>!

    init() {
        super.init(collectionViewLayout: UICollectionViewFlowLayout())
        var list = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
        list.headerMode = .supplementary
        collectionView.collectionViewLayout = UICollectionViewCompositionalLayout.list(using: list)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        calendarView.calendar = calendar
        calendarView.locale = Locale(identifier: "ko_KR")
        calendarView.delegate = self
        calendarView.selectionBehavior = selection
        selection.selectedDate = calendar.dateComponents([.era, .year, .month, .day], from: selectedDay)

        let calendarCell = UICollectionView.CellRegistration<UICollectionViewListCell, Row> { [calendarView] cell, _, _ in
            guard calendarView.superview !== cell.contentView else { return }
            calendarView.translatesAutoresizingMaskIntoConstraints = false
            cell.contentView.addSubview(calendarView)
            let bottom = calendarView.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -8)
            bottom.priority = .defaultHigh
            NSLayoutConstraint.activate([
                calendarView.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: 4), bottom,
                calendarView.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor, constant: 8),
                calendarView.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -8),
            ])
        }
        let rowCell = UICollectionView.CellRegistration<UICollectionViewListCell, Row> { [weak self] cell, _, row in self?.configure(cell, row) }
        let header = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: UICollectionView.elementKindSectionHeader) { [weak self] view, _, indexPath in
            guard let self, let section = dataSource.sectionIdentifier(for: indexPath.section) else { return }
            var content = UIListContentConfiguration.groupedHeader()
            switch section {
            case .calendar, .permission: content.text = nil
            case .overdue: content.text = "지난 기한"
            case .day: content.text = KoreanFormat.day(selectedDay, calendar: calendar)
            case .upcoming: content.text = "다가오는 기한"
            }
            view.contentConfiguration = content
        }
        dataSource = .init(collectionView: collectionView) { view, indexPath, row in
            view.dequeueConfiguredReusableCell(using: row == .calendar ? calendarCell : rowCell, for: indexPath, item: row)
        }
        dataSource.supplementaryViewProvider = { view, _, indexPath in view.dequeueConfiguredReusableSupplementary(using: header, for: indexPath) }

        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "오늘", primaryAction: UIAction { [weak self] _ in self?.goToToday() })
        NotificationCenter.default.addObserver(self, selector: #selector(reload), name: .scheduleDidChange, object: nil)
        reload()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        reload()
    }

    private func goToToday() {
        selectedDay = Date()
        let components = calendar.dateComponents([.era, .year, .month, .day], from: selectedDay)
        selection.setSelected(components, animated: true)
        calendarView.setVisibleDateComponents(components, animated: true)
        reload()
    }

    @objc private func reload() {
        let old = agenda
        // 보이는 달의 앞뒤 한 달까지 읽어 달을 넘길 때 바로 표시한다.
        let month = calendar.date(from: calendarView.visibleDateComponents) ?? Date()
        let start = min(calendar.date(byAdding: .month, value: -1, to: month)!, calendar.startOfDay(for: selectedDay))
        let end = max(calendar.date(byAdding: .month, value: 2, to: month)!, selectedDay.addingTimeInterval(86_400 * 2))
        agenda = CalendarService.shared.agenda(from: start, to: end)

        var snapshot = NSDiffableDataSourceSnapshot<Section, Row>()
        snapshot.appendSections([.calendar])
        snapshot.appendItems([.calendar])
        if !CalendarService.shared.canReadEvents {
            snapshot.appendSections([.permission])
            snapshot.appendItems([.permission])
        }
        let deadlines = agenda.openDeadlines(now: Date())
        func append(_ section: Section, _ entries: [AgendaEntry]) {
            guard !entries.isEmpty else { return }
            snapshot.appendSections([section])
            snapshot.appendItems(entries.map { .entry($0, section.rawValue) })
        }
        append(.overdue, deadlines.overdue)
        let today = agenda.entries(on: selectedDay)
        if today.isEmpty {
            snapshot.appendSections([.day])
            snapshot.appendItems([.empty])
        } else { append(.day, today) }
        append(.upcoming, deadlines.upcoming)
        snapshot.reloadSections([.day])
        dataSource.apply(snapshot, animatingDifferences: false)

        let days = Set((old.notices + agenda.notices).flatMap(\.items).compactMap(\.date) + (old.events + agenda.events).map(\.start))
        calendarView.reloadDecorations(forDateComponents: days.map { calendar.dateComponents([.era, .year, .month, .day], from: $0) }, animated: false)
    }

    private func configure(_ cell: UICollectionViewListCell, _ row: Row) {
        cell.accessories = []
        switch row {
        case .calendar: break
        case .permission:
            var content = UIListContentConfiguration.subtitleCell()
            content.text = "휴대폰 캘린더 연결하기"
            content.secondaryText = "iCloud·Google 등 휴대폰에 추가된 모든 일정을 함께 보여 드려요."
            content.image = UIImage(systemName: "calendar.badge.plus")
            cell.contentConfiguration = content
            cell.accessories = [.disclosureIndicator()]
        case .empty:
            var content = UIListContentConfiguration.cell()
            content.text = "일정이 없어요"
            content.textProperties.color = .secondaryLabel
            cell.contentConfiguration = content
        case .entry(.item(let item, _, let title), _):
            let clash = agenda.conflicts(with: item).map(\.title)
            cell.contentConfiguration = RowStyle.item(item, subtitle: title == item.title ? nil : title,
                                                      warning: clash.isEmpty || item.isDone ? nil : "‘\(clash.joined(separator: ", "))’ 일정과 겹쳐요.")
            cell.accessories = [.disclosureIndicator()]
        case .entry(.external(let event), _):
            var content = UIListContentConfiguration.subtitleCell()
            content.text = event.title
            let time = event.isAllDay ? "종일" : "\(KoreanFormat.time(event.start, calendar: calendar)) – \(KoreanFormat.time(event.end, calendar: calendar))"
            content.secondaryText = [time, event.location, event.calendarName].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
            content.secondaryTextProperties.color = .secondaryLabel
            content.image = UIImage(systemName: "calendar")
            content.imageProperties.tintColor = .systemGray
            cell.contentConfiguration = content
            cell.accessories = [.disclosureIndicator()]
        }
    }

    override func collectionView(_ collectionView: UICollectionView, shouldHighlightItemAt indexPath: IndexPath) -> Bool {
        switch dataSource.itemIdentifier(for: indexPath) {
        case .calendar, .empty, nil: false
        default: true
        }
    }

    override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        switch dataSource.itemIdentifier(for: indexPath) {
        case .permission:
            Task {
                do {
                    try await CalendarService.shared.requestCalendarAccess()
                    await ScheduleMonitor.shared.refresh()
                } catch { showAlert("캘린더를 연결하지 못했어요", error.localizedDescription) }
            }
        case .entry(.item(_, let noticeID, _), _):
            navigationController?.pushViewController(NoticeDetailViewController(noticeID: noticeID), animated: true)
        case .entry(.external(let event), _):
            guard let source = CalendarService.shared.store.event(withIdentifier: event.id) else { return }
            let viewer = EKEventViewController()
            viewer.event = source
            viewer.allowsEditing = true
            viewer.delegate = self
            present(UINavigationController(rootViewController: viewer), animated: true)
        default: break
        }
    }
}

extension AgendaViewController: UICalendarViewDelegate, UICalendarSelectionSingleDateDelegate, EKEventViewDelegate {
    func calendarView(_ calendarView: UICalendarView, decorationFor components: DateComponents) -> UICalendarView.Decoration? {
        guard let date = calendar.date(from: components) else { return nil }
        let entries = agenda.entries(on: date)
        guard !entries.isEmpty else { return nil }
        let kinds = entries.compactMap { entry -> ItemKind? in
            if case .item(let item, _, _) = entry { item.kind } else { nil }
        }
        let color = kinds.contains(.deadline) ? Theme.color(.deadline) : kinds.contains(.event) ? Theme.color(.event) : .systemGray
        return .default(color: color, size: .large)
    }

    func calendarView(_ calendarView: UICalendarView, didChangeVisibleDateComponentsFrom previous: DateComponents) { reload() }

    func dateSelection(_ selection: UICalendarSelectionSingleDate, didSelectDate components: DateComponents?) {
        guard let date = components.flatMap(calendar.date(from:)) else { return }
        selectedDay = date
        reload()
    }

    func dateSelection(_ selection: UICalendarSelectionSingleDate, canSelectDate components: DateComponents?) -> Bool { components != nil }

    func eventViewController(_ controller: EKEventViewController, didCompleteWith action: EKEventViewAction) {
        controller.dismiss(animated: true)
        reload()
    }
}
