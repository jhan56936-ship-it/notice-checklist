import UIKit

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        window.tintColor = Theme.accent
        window.rootViewController = RootViewController()
        window.makeKeyAndVisible()
        self.window = window
        open(options.urlContexts)
    }

    func scene(_ scene: UIScene, openURLContexts contexts: Set<UIOpenURLContext>) {
        open(contexts)
    }

    func sceneWillEnterForeground(_ scene: UIScene) {
        Task { await ScheduleMonitor.shared.refresh() }
    }

    func sceneDidEnterBackground(_ scene: UIScene) {
        ScheduleMonitor.scheduleBackgroundTask()
    }

    /// 다른 앱의 공유 시트에서 사진·PDF를 이 앱으로 연 경우.
    private func open(_ contexts: Set<UIOpenURLContext>) {
        let urls = contexts.map(\.url)
        guard !urls.isEmpty else { return }
        RootViewController.current?.importer.importFiles(urls)
    }
}
