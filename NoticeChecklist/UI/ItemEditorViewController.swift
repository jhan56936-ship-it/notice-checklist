import NoticeCore
import UIKit

/// 항목의 이름·종류·날짜를 고친다.
final class ItemEditorViewController: UIViewController {
    private var item: ChecklistItem
    private let isNew: Bool
    private let onSave: (ChecklistItem) -> Void

    private let nameField = UITextField()
    private let kindControl = UISegmentedControl(items: ItemKind.allCases.map(\.title))
    private let dateSwitch = UISwitch()
    private let timeSwitch = UISwitch()
    private let picker = UIDatePicker()

    init(item: ChecklistItem?, onSave: @escaping (ChecklistItem) -> Void) {
        self.item = item ?? ChecklistItem(kind: .deadline, title: "", date: CalendarService.shared.calendar.startOfDay(for: Date()))
        self.isNew = item == nil
        self.onSave = onSave
        super.init(nibName: nil, bundle: nil)
        title = isNew ? "항목 추가" : "항목 수정"
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        nameField.text = item.title
        nameField.placeholder = "할 일이나 준비물"
        nameField.font = .preferredFont(forTextStyle: .title3)
        nameField.adjustsFontForContentSizeCategory = true
        nameField.borderStyle = .roundedRect
        nameField.clearButtonMode = .whileEditing
        kindControl.selectedSegmentIndex = ItemKind.allCases.firstIndex(of: item.kind)!
        dateSwitch.isOn = item.date != nil
        timeSwitch.isOn = item.hasTime
        picker.locale = Locale(identifier: "ko_KR")
        picker.preferredDatePickerStyle = .compact
        picker.date = item.date ?? Date()

        for control in [dateSwitch, timeSwitch] { control.addAction(UIAction { [weak self] _ in self?.refresh() }, for: .valueChanged) }
        kindControl.addAction(UIAction { [weak self] _ in self?.refresh() }, for: .valueChanged)
        nameField.addAction(UIAction { [weak self] _ in self?.refresh() }, for: .editingChanged)

        let stack = UIStackView(arrangedSubviews: [nameField, kindControl, row("날짜 정하기", dateSwitch), row("시간 정하기", timeSwitch), row("언제", picker)])
        stack.axis = .vertical
        stack.spacing = 20
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 20),
            stack.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor),
        ])
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .cancel, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .save, primaryAction: UIAction { [weak self] _ in self?.save() })
        refresh()
        if isNew { nameField.becomeFirstResponder() }
    }

    private func row(_ title: String, _ control: UIView) -> UIStackView {
        let label = UILabel()
        label.text = title
        label.font = .preferredFont(forTextStyle: .body)
        label.adjustsFontForContentSizeCategory = true
        control.accessibilityLabel = title
        control.setContentHuggingPriority(.required, for: .horizontal)
        return UIStackView(arrangedSubviews: [label, control])
    }

    private func refresh() {
        timeSwitch.isEnabled = dateSwitch.isOn
        picker.isEnabled = dateSwitch.isOn
        picker.datePickerMode = timeSwitch.isOn ? .dateAndTime : .date
        navigationItem.rightBarButtonItem?.isEnabled = nameField.text?.trimmingCharacters(in: .whitespaces).isEmpty == false
    }

    private func save() {
        let calendar = CalendarService.shared.calendar
        let before = item.date
        item.title = nameField.text!.trimmingCharacters(in: .whitespaces)
        item.kind = ItemKind.allCases[kindControl.selectedSegmentIndex]
        item.hasTime = dateSwitch.isOn && timeSwitch.isOn
        item.date = dateSwitch.isOn ? (item.hasTime ? picker.date : calendar.startOfDay(for: picker.date)) : nil
        if let before, let date = item.date, let end = item.endDate {
            // 시작을 옮기면 끝나는 시각도 같은 만큼 옮긴다.
            item.endDate = end.addingTimeInterval(date.timeIntervalSince(before))
        } else { item.endDate = nil }
        item.warning = nil
        onSave(item)
        dismiss(animated: true)
    }
}
