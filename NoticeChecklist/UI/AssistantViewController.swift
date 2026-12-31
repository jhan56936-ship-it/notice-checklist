import NoticeCore
import UIKit

/// 실제 캘린더와 체크리스트를 확인해 답하는 대화 화면.
final class AssistantViewController: UIViewController {
    private struct Message: Hashable {
        enum Role { case user, assistant, status, failure }
        let id = UUID()
        var role: Role
        var text: String
    }

    private static let suggestions = ["이번 주에 뭐 챙겨야 해?", "내일 일정 알려줘", "겹치는 일정 있어?", "아직 안 낸 서류 있어?"]

    private var messages: [Message] = []
    private var task: Task<Void, Never>?
    private lazy var assistant = ScheduleAssistant(client: AppSettings.client, toolbox: AssistantTools { [weak self] title, message in
        await self?.confirm(title, message, action: "확인") ?? false
    })

    private lazy var collectionView = UICollectionView(frame: .zero, collectionViewLayout: UICollectionViewCompositionalLayout { _, _ in
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(60))
        let section = NSCollectionLayoutSection(group: .vertical(layoutSize: size, subitems: [.init(layoutSize: size)]))
        section.interGroupSpacing = 10
        section.contentInsets = .init(top: 12, leading: 16, bottom: 12, trailing: 16)
        return section
    })
    private var dataSource: UICollectionViewDiffableDataSource<Int, Message>!
    private let field = UITextField()
    private let sendButton = UIButton(configuration: .filled())
    private let inputBar = UIStackView()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        let cell = UICollectionView.CellRegistration<BubbleCell, Message> { cell, _, message in
            switch message.role {
            case .user: cell.show(message.text, background: Theme.accent, color: .systemBackground, trailing: true)
            case .assistant: cell.show(message.text, background: .secondarySystemBackground, color: .label, trailing: false)
            case .status: cell.show(message.text, background: .clear, color: .secondaryLabel, trailing: false)
            case .failure: cell.show(message.text, background: .systemOrange.withAlphaComponent(0.15), color: .label, trailing: false)
            }
        }
        dataSource = .init(collectionView: collectionView) { view, indexPath, message in view.dequeueConfiguredReusableCell(using: cell, for: indexPath, item: message) }
        collectionView.keyboardDismissMode = .interactive
        collectionView.allowsSelection = false

        field.placeholder = "일정을 물어보세요"
        field.font = .preferredFont(forTextStyle: .body)
        field.adjustsFontForContentSizeCategory = true
        field.borderStyle = .roundedRect
        field.returnKeyType = .send
        field.addAction(UIAction { [weak self] _ in self?.sendTyped() }, for: .editingDidEndOnExit)
        sendButton.configuration?.image = UIImage(systemName: "arrow.up")
        sendButton.configuration?.cornerStyle = .capsule
        sendButton.accessibilityLabel = "보내기"
        sendButton.setContentHuggingPriority(.required, for: .horizontal)
        sendButton.addAction(UIAction { [weak self] _ in self?.sendTyped() }, for: .touchUpInside)
        inputBar.addArrangedSubview(field)
        inputBar.addArrangedSubview(sendButton)
        inputBar.spacing = 8

        for subview in [collectionView, inputBar] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(subview)
        }
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: inputBar.topAnchor, constant: -8),
            inputBar.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor),
            inputBar.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor),
            inputBar.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor, constant: -8),
            inputBar.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
        ])
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "새 대화", image: UIImage(systemName: "square.and.pencil"), primaryAction: UIAction { [weak self] _ in self?.startOver() })
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        refresh()
    }

    private func refresh() {
        let ready = AppSettings.isAIReady
        inputBar.isHidden = !ready
        let busy = task != nil
        sendButton.isEnabled = !busy
        navigationItem.rightBarButtonItem?.isEnabled = !messages.isEmpty
        var snapshot = NSDiffableDataSourceSnapshot<Int, Message>()
        snapshot.appendSections([0])
        snapshot.appendItems(messages)
        dataSource.apply(snapshot, animatingDifferences: false) { [weak self] in
            guard let self, let last = messages.indices.last else { return }
            collectionView.scrollToItem(at: IndexPath(item: last, section: 0), at: .bottom, animated: true)
        }

        guard messages.isEmpty else { return contentUnavailableConfiguration = nil }
        var empty = UIContentUnavailableConfiguration.empty()
        empty.image = UIImage(systemName: "sparkles")
        if ready {
            empty.text = "무엇을 확인할까요?"
            empty.secondaryText = "캘린더와 안내문을 직접 확인해 답해요."
            empty.button = .bordered()
            empty.button.title = "질문 고르기"
            empty.buttonProperties.menu = UIMenu(children: Self.suggestions.map { text in UIAction(title: text) { [weak self] _ in self?.send(text) } })
        } else {
            empty.text = "AI 비서를 켜 주세요"
            empty.secondaryText = "OpenRouter 키를 등록하면 일정과 준비물을 말로 물어볼 수 있어요."
            empty.button = .borderedProminent()
            empty.button.title = "설정으로 가기"
            empty.buttonProperties.primaryAction = UIAction { [weak self] _ in (self?.tabBarController as? RootViewController)?.showSettings() }
        }
        contentUnavailableConfiguration = empty
    }

    private func startOver() {
        task?.cancel()
        task = nil
        messages = []
        Task { await assistant.reset() }
        refresh()
    }

    private func sendTyped() {
        let text = field.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !text.isEmpty, task == nil else { return }
        field.text = nil
        send(text)
    }

    private func send(_ text: String) {
        guard task == nil else { return }
        messages.append(Message(role: .user, text: text))
        messages.append(Message(role: .status, text: "생각하는 중…"))
        task = Task { [weak self, assistant] in
            var result: Message
            do {
                let answer = try await assistant.send(text, model: AppSettings.model) { progress in
                    await MainActor.run { self?.showProgress(progress) }
                }
                result = Message(role: .assistant, text: answer)
            } catch { result = Message(role: .failure, text: error.localizedDescription) }
            guard !Task.isCancelled, let self else { return }
            messages.removeAll { $0.role == .status }
            messages.append(result)
            task = nil
            refresh()
            UIAccessibility.post(notification: .announcement, argument: result.text)
        }
        refresh()
    }

    private func showProgress(_ text: String) {
        guard task != nil, messages.last?.role == .status else { return }
        messages[messages.count - 1] = Message(role: .status, text: text)
        refresh()
    }
}

private final class BubbleCell: UICollectionViewCell {
    private let bubble = UIView()
    private let label = UILabel()
    private lazy var leading = bubble.leadingAnchor.constraint(equalTo: contentView.leadingAnchor)
    private lazy var trailing = bubble.trailingAnchor.constraint(equalTo: contentView.trailingAnchor)

    override init(frame: CGRect) {
        super.init(frame: frame)
        label.numberOfLines = 0
        label.font = .preferredFont(forTextStyle: .body)
        label.adjustsFontForContentSizeCategory = true
        bubble.layer.cornerRadius = 18
        bubble.layer.cornerCurve = .continuous
        for view in [bubble, label] { view.translatesAutoresizingMaskIntoConstraints = false }
        contentView.addSubview(bubble)
        bubble.addSubview(label)
        NSLayoutConstraint.activate([
            bubble.topAnchor.constraint(equalTo: contentView.topAnchor),
            bubble.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            bubble.widthAnchor.constraint(lessThanOrEqualTo: contentView.widthAnchor, multiplier: 0.86),
            label.topAnchor.constraint(equalTo: bubble.topAnchor, constant: 10),
            label.bottomAnchor.constraint(equalTo: bubble.bottomAnchor, constant: -10),
            label.leadingAnchor.constraint(equalTo: bubble.leadingAnchor, constant: 14),
            label.trailingAnchor.constraint(equalTo: bubble.trailingAnchor, constant: -14),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func show(_ text: String, background: UIColor, color: UIColor, trailing isTrailing: Bool) {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        let parsed = (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
        label.text = String(parsed.characters)
        label.textColor = color
        bubble.backgroundColor = background
        NSLayoutConstraint.deactivate([leading, trailing])
        (isTrailing ? trailing : leading).isActive = true
    }
}
