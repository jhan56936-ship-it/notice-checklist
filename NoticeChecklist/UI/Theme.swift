import NoticeCore
import UIKit

enum Theme {
    /// 칠판색.
    static let accent = UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0.36, green: 0.80, blue: 0.62, alpha: 1) : UIColor(red: 0.09, green: 0.44, blue: 0.33, alpha: 1) }

    static func color(_ kind: ItemKind) -> UIColor {
        switch kind {
        case .deadline: .systemRed
        case .event: .systemBlue
        case .supply: .systemOrange
        }
    }
}

extension UIViewController {
    func showAlert(_ title: String, _ message: String? = nil) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "확인", style: .default))
        topPresented.present(alert, animated: true)
    }

    func confirm(_ title: String, _ message: String, action: String = "추가", style: UIAlertAction.Style = .default) async -> Bool {
        await withCheckedContinuation { continuation in
            let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "취소", style: .cancel) { _ in continuation.resume(returning: false) })
            alert.addAction(UIAlertAction(title: action, style: style) { _ in continuation.resume(returning: true) })
            topPresented.present(alert, animated: true)
        }
    }

    private var topPresented: UIViewController {
        var top = self
        while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
        return top
    }
}

/// 항목·일정 한 줄의 공통 모양.
@MainActor
enum RowStyle {
    static func item(_ item: ChecklistItem, subtitle: String? = nil, warning: String? = nil, now: Date = Date()) -> UIListContentConfiguration {
        let calendar = CalendarService.shared.calendar
        var content = UIListContentConfiguration.subtitleCell()
        content.attributedText = NSAttributedString(string: item.title, attributes: item.isDone
            ? [.strikethroughStyle: NSUnderlineStyle.single.rawValue, .foregroundColor: UIColor.secondaryLabel] : [:])
        content.image = UIImage(systemName: item.isDone ? "checkmark.circle.fill" : "circle")
        content.imageProperties.tintColor = item.isDone ? Theme.accent : Theme.color(item.kind)
        content.imageProperties.preferredSymbolConfiguration = .init(textStyle: .title2)

        var details = [KoreanFormat.when(item, calendar: calendar), item.location, subtitle].compactMap { $0 }
        if let date = item.date, item.kind == .deadline, !item.isDone { details.insert(KoreanFormat.dDay(date, now: now, calendar: calendar), at: 0) }
        let text = NSMutableAttributedString(string: details.joined(separator: " · "), attributes: [.foregroundColor: UIColor.secondaryLabel])
        for note in [item.warning, warning].compactMap({ $0 }) {
            text.append(NSAttributedString(string: (text.length > 0 ? "\n" : "") + "⚠︎ \(note)", attributes: [.foregroundColor: UIColor.systemOrange]))
        }
        if text.length > 0 { content.secondaryAttributedText = text }
        content.textToSecondaryTextVerticalPadding = 3
        return content
    }
}

/// 글자를 읽는 동안 화면을 덮는 표시.
final class LoadingView: UIVisualEffectView {
    init(text: String) {
        super.init(effect: UIBlurEffect(style: .systemThinMaterial))
        let spinner = UIActivityIndicatorView(style: .large)
        spinner.startAnimating()
        let label = UILabel()
        label.text = text
        label.font = .preferredFont(forTextStyle: .headline)
        label.adjustsFontForContentSizeCategory = true
        label.numberOfLines = 0
        label.textAlignment = .center
        let stack = UIStackView(arrangedSubviews: [spinner, label])
        stack.axis = .vertical
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            stack.widthAnchor.constraint(lessThanOrEqualTo: contentView.widthAnchor, constant: -48),
        ])
        accessibilityViewIsModal = true
    }

    required init?(coder: NSCoder) { fatalError() }
}
