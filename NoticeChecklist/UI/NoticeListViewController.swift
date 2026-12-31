import NoticeCore
import UIKit

/// 저장한 안내문 목록.
final class NoticeListViewController: UICollectionViewController, UISearchResultsUpdating {
    private var dataSource: UICollectionViewDiffableDataSource<Int, UUID>!
    private var importer: ImportCoordinator? { (tabBarController as? RootViewController)?.importer }

    init() {
        super.init(collectionViewLayout: UICollectionViewFlowLayout())
        var list = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
        list.trailingSwipeActionsConfigurationProvider = { [weak self] indexPath in
            guard let id = self?.dataSource.itemIdentifier(for: indexPath) else { return nil }
            return UISwipeActionsConfiguration(actions: [UIContextualAction(style: .destructive, title: "삭제") { _, _, done in
                self?.delete(id)
                done(true)
            }])
        }
        collectionView.collectionViewLayout = UICollectionViewCompositionalLayout.list(using: list)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        let registration = UICollectionView.CellRegistration<UICollectionViewListCell, UUID> { cell, _, id in
            guard let notice = NoticeStore.shared.notice(id) else { return }
            let calendar = CalendarService.shared.calendar
            var content = UIListContentConfiguration.subtitleCell()
            content.text = notice.title
            content.textProperties.font = .preferredFont(forTextStyle: .headline)
            content.image = UIImage(systemName: notice.isComplete ? "checkmark.seal.fill" : notice.category.symbolName)
            content.imageProperties.tintColor = Theme.accent
            var details = ["\(notice.doneCount)/\(notice.items.count) 완료"]
            if let next = notice.nextItem(after: Date(), calendar: calendar), let date = next.date {
                details.insert("\(KoreanFormat.dDay(date, now: Date(), calendar: calendar)) \(next.title)", at: 0)
            }
            content.secondaryText = details.joined(separator: " · ")
            content.secondaryTextProperties.color = .secondaryLabel
            content.textToSecondaryTextVerticalPadding = 4
            cell.contentConfiguration = content
            cell.accessories = [.disclosureIndicator()]
        }
        dataSource = .init(collectionView: collectionView) { view, indexPath, id in
            view.dequeueConfiguredReusableCell(using: registration, for: indexPath, item: id)
        }

        let search = UISearchController()
        search.searchResultsUpdater = self
        search.searchBar.placeholder = "제목이나 내용"
        navigationItem.searchController = search
        NotificationCenter.default.addObserver(self, selector: #selector(reload), name: .scheduleDidChange, object: nil)
        reload()
    }

    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        let add = UIBarButtonItem(systemItem: .add, menu: importer?.menu)
        add.accessibilityLabel = "안내문 추가"
        navigationItem.rightBarButtonItem = add
        reload()
    }

    func updateSearchResults(for searchController: UISearchController) { reload() }

    @objc private func reload() {
        let query = navigationItem.searchController?.searchBar.text?.trimmingCharacters(in: .whitespaces) ?? ""
        let notices = NoticeStore.shared.notices.filter {
            query.isEmpty || $0.title.localizedStandardContains(query) || $0.rawText.localizedStandardContains(query)
        }
        var snapshot = NSDiffableDataSourceSnapshot<Int, UUID>()
        snapshot.appendSections([0])
        snapshot.appendItems(notices.map(\.id))
        snapshot.reconfigureItems(snapshot.itemIdentifiers.filter(dataSource.snapshot().itemIdentifiers.contains))
        dataSource.apply(snapshot)

        if !notices.isEmpty { contentUnavailableConfiguration = nil }
        else if !query.isEmpty { contentUnavailableConfiguration = UIContentUnavailableConfiguration.search() }
        else { contentUnavailableConfiguration = emptyState() }
    }

    private func emptyState() -> UIContentUnavailableConfiguration {
        var empty = UIContentUnavailableConfiguration.empty()
        empty.image = UIImage(systemName: "doc.viewfinder")
        empty.text = "안내문을 찍어 보세요"
        empty.secondaryText = "날짜, 준비물, 제출 기한만 뽑아 체크리스트로 만들어 드려요."
        empty.button = .borderedProminent()
        empty.button.title = "안내문 찍기"
        empty.buttonProperties.primaryAction = UIAction { [weak self] _ in self?.importer?.scan() }
        empty.secondaryButton = .plain()
        empty.secondaryButton.title = "예시로 살펴보기"
        empty.secondaryButtonProperties.primaryAction = UIAction { [weak self] _ in self?.importer?.importSample() }
        return empty
    }

    private func delete(_ id: UUID) {
        guard let notice = NoticeStore.shared.notice(id) else { return }
        let linked = notice.items.filter { $0.calendarEventID != nil || $0.reminderID != nil }
        let message = linked.isEmpty ? "체크리스트와 스캔 이미지를 지워요." : "체크리스트와 스캔 이미지를 지워요. 캘린더와 미리 알림에 추가한 \(linked.count)개 항목은 그대로 남아요."
        Task {
            if await confirm("‘\(notice.title)’을 삭제할까요?", message, action: "삭제", style: .destructive) { NoticeStore.shared.delete(id) }
        }
    }

    override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard let id = dataSource.itemIdentifier(for: indexPath) else { return }
        navigationController?.pushViewController(NoticeDetailViewController(noticeID: id), animated: true)
    }
}
