import NoticeCore
import UIKit

/// 안내문 하나의 체크리스트.
final class NoticeDetailViewController: UICollectionViewController {
    private enum Row: Hashable {
        case item(UUID)
        case source
    }

    private let noticeID: UUID
    private var dataSource: UICollectionViewDiffableDataSource<String, Row>!
    private var notice: Notice? { NoticeStore.shared.notice(noticeID) }

    init(noticeID: UUID) {
        self.noticeID = noticeID
        super.init(collectionViewLayout: UICollectionViewFlowLayout())
        var list = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
        list.headerMode = .supplementary
        list.trailingSwipeActionsConfigurationProvider = { [weak self] indexPath in
            guard let self, let item = item(at: indexPath) else { return nil }
            let delete = UIContextualAction(style: .destructive, title: "삭제") { _, _, done in
                self.delete(item)
                done(true)
            }
            let edit = UIContextualAction(style: .normal, title: "수정") { _, _, done in
                self.edit(item)
                done(true)
            }
            return UISwipeActionsConfiguration(actions: [delete, edit])
        }
        collectionView.collectionViewLayout = UICollectionViewCompositionalLayout.list(using: list)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.largeTitleDisplayMode = .never
        let cell = UICollectionView.CellRegistration<UICollectionViewListCell, Row> { [weak self] cell, _, row in self?.configure(cell, row) }
        let header = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: UICollectionView.elementKindSectionHeader) { [weak self] view, _, indexPath in
            guard let section = self?.dataSource.sectionIdentifier(for: indexPath.section) else { return }
            var content = UIListContentConfiguration.groupedHeader()
            let kind = ItemKind(rawValue: section)
            content.text = kind?.title ?? "안내문"
            content.image = UIImage(systemName: kind?.symbolName ?? "doc.text")
            content.imageProperties.tintColor = kind.map(Theme.color) ?? .secondaryLabel
            view.contentConfiguration = content
        }
        dataSource = .init(collectionView: collectionView) { view, indexPath, row in view.dequeueConfiguredReusableCell(using: cell, for: indexPath, item: row) }
        dataSource.supplementaryViewProvider = { view, _, indexPath in view.dequeueConfiguredReusableSupplementary(using: header, for: indexPath) }

        let add = UIBarButtonItem(systemItem: .add, primaryAction: UIAction { [weak self] _ in self?.edit(nil) })
        add.accessibilityLabel = "항목 추가"
        let export = UIBarButtonItem(title: "내보내기", image: UIImage(systemName: "calendar.badge.plus"), menu: UIMenu(children: [
            UIAction(title: "날짜와 기한을 캘린더에 추가", image: UIImage(systemName: "calendar.badge.plus")) { [weak self] _ in self?.export(toCalendar: true) },
            UIAction(title: "남은 항목을 미리 알림에 추가", image: UIImage(systemName: "list.bullet.circle")) { [weak self] _ in self?.export(toCalendar: false) },
            UIAction(title: "체크리스트 공유", image: UIImage(systemName: "square.and.arrow.up")) { [weak self] _ in self?.share() },
        ]))
        navigationItem.rightBarButtonItems = [export, add]
        navigationItem.renameDelegate = self
        NotificationCenter.default.addObserver(self, selector: #selector(reload), name: .scheduleDidChange, object: nil)
        reload()
    }

    @objc private func reload() {
        guard let notice else {
            navigationController?.popViewController(animated: true)
            return
        }
        navigationItem.title = notice.title
        var snapshot = NSDiffableDataSourceSnapshot<String, Row>()
        for kind in ItemKind.allCases {
            let items = notice.items(of: kind)
            guard !items.isEmpty else { continue }
            snapshot.appendSections([kind.rawValue])
            snapshot.appendItems(items.map { .item($0.id) })
        }
        snapshot.appendSections(["source"])
        snapshot.appendItems([.source])
        snapshot.reconfigureItems(snapshot.itemIdentifiers.filter(dataSource.snapshot().itemIdentifiers.contains))
        dataSource.apply(snapshot)
    }

    private func configure(_ cell: UICollectionViewListCell, _ row: Row) {
        guard let notice else { return }
        switch row {
        case .item(let id):
            guard let item = notice.items.first(where: { $0.id == id }) else { return }
            cell.contentConfiguration = RowStyle.item(item, warning: conflictText(item))
            var accessories: [UICellAccessory] = []
            for (linked, symbol, label) in [(item.calendarEventID, "calendar", "캘린더에 있음"), (item.reminderID, "bell", "미리 알림에 있음")] where linked != nil {
                let icon = UIImageView(image: UIImage(systemName: symbol))
                icon.tintColor = .tertiaryLabel
                icon.isAccessibilityElement = true
                icon.accessibilityLabel = label
                accessories.append(.customView(configuration: .init(customView: icon, placement: .trailing())))
            }
            accessories.append(.detail(displayed: .always) { [weak self] in self?.edit(item) })
            cell.accessories = accessories
            cell.accessibilityTraits = item.isDone ? [.button, .selected] : .button
        case .source:
            var content = UIListContentConfiguration.subtitleCell()
            content.text = "원문 보기"
            content.secondaryText = notice.analyzedByAI ? "AI가 정리했어요. 중요한 날짜는 원문과 맞춰 보세요." : "기기 안에서 정리했어요. 중요한 날짜는 원문과 맞춰 보세요."
            content.secondaryTextProperties.color = .secondaryLabel
            cell.contentConfiguration = content
            cell.accessories = [.disclosureIndicator()]
        }
    }

    private func conflictText(_ item: ChecklistItem) -> String? {
        guard !item.isDone, let date = item.date else { return nil }
        let calendar = CalendarService.shared.calendar
        let start = calendar.startOfDay(for: date)
        let agenda = CalendarService.shared.agenda(from: start, to: max(item.endDate ?? date, date).addingTimeInterval(86_400))
        let names = agenda.conflicts(with: item).map(\.title)
        return names.isEmpty ? nil : "같은 시간에 ‘\(names.joined(separator: ", "))’ 일정이 있어요."
    }

    private func item(at indexPath: IndexPath) -> ChecklistItem? {
        guard case .item(let id) = dataSource.itemIdentifier(for: indexPath) else { return nil }
        return notice?.items.first { $0.id == id }
    }

    // MARK: - 동작

    override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard let notice else { return }
        guard let item = item(at: indexPath) else {
            navigationController?.pushViewController(SourceViewController(notice: notice), animated: true)
            return
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        var changed = item
        changed.isDone.toggle()
        save(changed)
    }

    override func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath], point: CGPoint) -> UIContextMenuConfiguration? {
        guard let item = indexPaths.first.flatMap(item(at:)) else { return nil }
        return UIContextMenuConfiguration(actionProvider: { [weak self] _ in
            var actions: [UIMenuElement] = [UIAction(title: "수정", image: UIImage(systemName: "pencil")) { _ in self?.edit(item) }]
            if item.date != nil, item.calendarEventID == nil {
                actions.append(UIAction(title: "캘린더에 추가", image: UIImage(systemName: "calendar.badge.plus")) { _ in self?.link([item], toCalendar: true) })
            }
            if item.reminderID == nil {
                actions.append(UIAction(title: "미리 알림에 추가", image: UIImage(systemName: "bell.badge")) { _ in self?.link([item], toCalendar: false) })
            }
            actions.append(UIAction(title: "삭제", image: UIImage(systemName: "trash"), attributes: .destructive) { _ in self?.delete(item) })
            return UIMenu(children: actions)
        })
    }

    /// 체크리스트를 바꾸고, 연결된 캘린더·미리 알림에도 반영한다.
    private func save(_ item: ChecklistItem) {
        guard var notice else { return }
        if let index = notice.items.firstIndex(where: { $0.id == item.id }) { notice.items[index] = item } else { notice.items.append(item) }
        NoticeStore.shared.update(notice)
        Task {
            do { try await CalendarService.shared.push(item, notice: notice.title) } catch { showAlert("연결된 일정을 바꾸지 못했어요", error.localizedDescription) }
        }
    }

    private func edit(_ item: ChecklistItem?) {
        let editor = ItemEditorViewController(item: item) { [weak self] in self?.save($0) }
        let navigation = UINavigationController(rootViewController: editor)
        navigation.sheetPresentationController?.detents = [.medium(), .large()]
        navigation.sheetPresentationController?.prefersGrabberVisible = true
        present(navigation, animated: true)
    }

    private func delete(_ item: ChecklistItem) {
        Task {
            if item.calendarEventID != nil || item.reminderID != nil {
                guard await confirm("‘\(item.title)’을 삭제할까요?", "캘린더와 미리 알림에 추가한 항목도 함께 지워요.", action: "삭제", style: .destructive) else { return }
                do {
                    if let id = item.calendarEventID { try CalendarService.shared.removeEvent(id) }
                    if let id = item.reminderID { try CalendarService.shared.removeReminder(id) }
                } catch { return showAlert("삭제하지 못했어요", error.localizedDescription) }
            }
            guard var notice else { return }
            notice.items.removeAll { $0.id == item.id }
            NoticeStore.shared.update(notice)
        }
    }

    private func export(toCalendar: Bool) {
        guard let notice else { return }
        let items = notice.items.filter { item in
            guard !item.isDone else { return false }
            return toCalendar ? item.date != nil && item.kind != .supply && item.calendarEventID == nil : item.reminderID == nil
        }
        guard !items.isEmpty else { return showAlert("추가할 항목이 없어요", "이미 추가했거나 모두 끝낸 항목이에요.") }
        link(items, toCalendar: toCalendar)
    }

    private func link(_ items: [ChecklistItem], toCalendar: Bool) {
        guard let title = notice?.title else { return }
        Task {
            var added = 0
            do {
                for item in items {
                    let service = CalendarService.shared
                    if toCalendar {
                        let id = try await service.saveEvent(for: item, notice: title)
                        NoticeStore.shared.update(itemID: item.id) { $0.calendarEventID = id }
                    } else {
                        let id = try await service.saveReminder(for: item, notice: title)
                        NoticeStore.shared.update(itemID: item.id) { $0.reminderID = id }
                    }
                    added += 1
                }
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                showAlert(toCalendar ? "캘린더에 추가했어요" : "미리 알림에 추가했어요", "\(added)개 항목이 연결됐어요. 한쪽에서 바꾸면 다른 쪽도 바뀌어요.")
            } catch {
                showAlert(added > 0 ? "\(added)개만 추가했어요" : "추가하지 못했어요", error.localizedDescription)
            }
        }
    }

    private func share() {
        guard let notice else { return }
        let sheet = UIActivityViewController(activityItems: [notice.shareText(calendar: CalendarService.shared.calendar)], applicationActivities: nil)
        sheet.popoverPresentationController?.barButtonItem = navigationItem.rightBarButtonItems?.first
        present(sheet, animated: true)
    }
}

extension NoticeDetailViewController: UINavigationItemRenameDelegate {
    func navigationItem(_ navigationItem: UINavigationItem, didEndRenamingWith title: String) {
        guard var notice, !title.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        notice.title = title
        NoticeStore.shared.update(notice)
    }
}

/// 스캔 이미지와 인식한 글. 전화번호·주소·링크는 바로 누를 수 있다.
final class SourceViewController: UIViewController {
    private let notice: Notice

    init(notice: Notice) {
        self.notice = notice
        super.init(nibName: nil, bundle: nil)
        title = "원문"
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        let text = UITextView()
        text.isEditable = false
        text.isScrollEnabled = false
        text.dataDetectorTypes = [.phoneNumber, .link, .address, .calendarEvent]
        text.font = .preferredFont(forTextStyle: .body)
        text.adjustsFontForContentSizeCategory = true
        text.text = notice.rawText

        let stack = UIStackView(arrangedSubviews: NoticeStore.shared.images(of: notice).map { image in
            let view = UIImageView(image: image)
            view.contentMode = .scaleAspectFit
            view.layer.cornerRadius = 12
            view.clipsToBounds = true
            view.isAccessibilityElement = true
            view.accessibilityLabel = "안내문 스캔 이미지"
            view.heightAnchor.constraint(equalTo: view.widthAnchor, multiplier: image.size.height / max(image.size.width, 1)).isActive = true
            return view
        } + [text])
        stack.axis = .vertical
        stack.spacing = 16
        let scroll = UIScrollView()
        for view in [scroll, stack] { view.translatesAutoresizingMaskIntoConstraints = false }
        view.addSubview(scroll)
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 16),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -16),
            stack.leadingAnchor.constraint(equalTo: view.readableContentGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: view.readableContentGuide.trailingAnchor),
        ])
    }
}
