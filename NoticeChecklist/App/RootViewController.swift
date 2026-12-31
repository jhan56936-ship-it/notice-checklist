import UIKit

/// 일정 · 안내문 · AI 비서 · 설정 탭.
final class RootViewController: UITabBarController {
    static weak var current: RootViewController?

    private let noticeList = NoticeListViewController()
    private lazy var noticeNavigation = Self.navigation(noticeList, title: "안내문", symbol: "doc.text.viewfinder")
    lazy var importer = ImportCoordinator(presenter: self) { [weak self] notice in
        self?.show(noticeID: notice.id)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        Self.current = self
        viewControllers = [
            Self.navigation(AgendaViewController(), title: "일정", symbol: "calendar"),
            noticeNavigation,
            Self.navigation(AssistantViewController(), title: "AI 비서", symbol: "sparkles"),
            Self.navigation(SettingsViewController(), title: "설정", symbol: "gearshape"),
        ]
        selectedIndex = NoticeStore.shared.notices.isEmpty ? 1 : 0
    }

    func show(noticeID: UUID?) {
        guard let noticeID, NoticeStore.shared.notice(noticeID) != nil else {
            selectedIndex = 0
            return
        }
        selectedIndex = 1
        noticeNavigation.popToRootViewController(animated: false)
        noticeNavigation.pushViewController(NoticeDetailViewController(noticeID: noticeID), animated: true)
    }

    func showSettings() { selectedIndex = 3 }

    private static func navigation(_ root: UIViewController, title: String, symbol: String) -> UINavigationController {
        let navigation = UINavigationController(rootViewController: root)
        navigation.navigationBar.prefersLargeTitles = true
        navigation.tabBarItem = UITabBarItem(title: title, image: UIImage(systemName: symbol), selectedImage: nil)
        root.title = title
        return navigation
    }
}
