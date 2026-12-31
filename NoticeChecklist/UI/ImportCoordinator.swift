import NoticeCore
import PhotosUI
import UIKit
import UniformTypeIdentifiers
import VisionKit

/// 스캔·사진·파일·붙여넣기로 안내문을 들여온다.
@MainActor
final class ImportCoordinator: NSObject {
    private weak var presenter: UIViewController?
    private let onImport: (Notice) -> Void

    init(presenter: UIViewController, onImport: @escaping (Notice) -> Void) {
        self.presenter = presenter
        self.onImport = onImport
    }

    var menu: UIMenu {
        var actions = [
            UIAction(title: "사진에서 고르기", image: UIImage(systemName: "photo.on.rectangle")) { [weak self] _ in self?.pickPhotos() },
            UIAction(title: "파일에서 열기", image: UIImage(systemName: "folder")) { [weak self] _ in self?.pickFiles() },
            UIAction(title: "글 붙여넣기", image: UIImage(systemName: "doc.on.clipboard")) { [weak self] _ in self?.pasteText() },
        ]
        if VNDocumentCameraViewController.isSupported {
            actions.insert(UIAction(title: "안내문 찍기", image: UIImage(systemName: "doc.viewfinder")) { [weak self] _ in self?.scan() }, at: 0)
        }
        return UIMenu(children: actions)
    }

    func scan() {
        guard VNDocumentCameraViewController.isSupported else { return pickPhotos() }
        let camera = VNDocumentCameraViewController()
        camera.delegate = self
        presenter?.present(camera, animated: true)
    }

    private func pickPhotos() {
        var configuration = PHPickerConfiguration()
        configuration.filter = .images
        configuration.selectionLimit = 5
        configuration.selection = .ordered
        let picker = PHPickerViewController(configuration: configuration)
        picker.delegate = self
        presenter?.present(picker, animated: true)
    }

    private func pickFiles() {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.image, .pdf, .plainText], asCopy: true)
        picker.allowsMultipleSelection = true
        picker.delegate = self
        presenter?.present(picker, animated: true)
    }

    private func pasteText() {
        let editor = TextEntryViewController { [weak self] text in self?.run { try await NoticeReader.read(text: text) } }
        presenter?.present(UINavigationController(rootViewController: editor), animated: true)
    }

    func importFiles(_ urls: [URL]) {
        run { try await NoticeReader.read(files: urls) }
    }

    func importSample() {
        run { try await NoticeReader.read(text: SampleNotice.text()) }
    }

    private func run(_ read: @escaping () async throws -> NoticeReader.Result) {
        guard let presenter, let view = presenter.view else { return }
        let loading = LoadingView(text: AppSettings.isAIReady ? "AI가 안내문을 읽고 있어요" : "안내문을 읽고 있어요")
        loading.frame = view.bounds
        loading.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(loading)
        Task {
            defer { loading.removeFromSuperview() }
            do {
                let result = try await read()
                NoticeStore.shared.add(result.notice, images: result.images)
                onImport(result.notice)
                if let problem = NoticeStore.shared.problem { presenter.showAlert("저장 문제", problem) }
                else if let problem = result.aiProblem { presenter.showAlert("AI 없이 읽었어요", problem) }
                else if result.notice.items.isEmpty { presenter.showAlert("찾은 항목이 없어요", "원문을 확인하고 오른쪽 위 + 버튼으로 직접 추가해 주세요.") }
            } catch {
                presenter.showAlert("안내문을 읽지 못했어요", error.localizedDescription)
            }
        }
    }
}

extension ImportCoordinator: @preconcurrency VNDocumentCameraViewControllerDelegate {
    func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
        let images = (0..<scan.pageCount).map(scan.imageOfPage)
        controller.dismiss(animated: true) { [weak self] in self?.run { try await NoticeReader.read(images: images) } }
    }

    func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) { controller.dismiss(animated: true) }

    func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) {
        controller.dismiss(animated: true) { [weak self] in self?.presenter?.showAlert("카메라를 쓸 수 없어요", error.localizedDescription) }
    }
}

extension ImportCoordinator: PHPickerViewControllerDelegate {
    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        guard !results.isEmpty else { return }
        run {
            var images: [UIImage] = []
            for result in results {
                let image: UIImage? = await withCheckedContinuation { continuation in
                    result.itemProvider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                        continuation.resume(returning: data.flatMap(UIImage.init(data:)))
                    }
                }
                if let image { images.append(image) }
            }
            guard !images.isEmpty else { throw NoticeReader.Failure.unreadableFile }
            return try await NoticeReader.read(images: images)
        }
    }
}

extension ImportCoordinator: UIDocumentPickerDelegate {
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { importFiles(urls) }
}

/// 문자나 메신저로 받은 안내를 붙여넣는 화면.
final class TextEntryViewController: UIViewController {
    private let textView = UITextView()
    private let onDone: (String) -> Void

    init(onDone: @escaping (String) -> Void) {
        self.onDone = onDone
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "글 붙여넣기"
        view.backgroundColor = .systemBackground
        textView.font = .preferredFont(forTextStyle: .body)
        textView.adjustsFontForContentSizeCategory = true
        textView.textContainerInset = UIEdgeInsets(top: 16, left: 12, bottom: 16, right: 12)
        textView.accessibilityLabel = "안내문 내용"
        textView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(textView)
        NSLayoutConstraint.activate([
            textView.topAnchor.constraint(equalTo: view.topAnchor),
            textView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            textView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            textView.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
        ])
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .cancel, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "정리하기", primaryAction: UIAction { [weak self] _ in
            guard let self else { return }
            let text = textView.text ?? ""
            dismiss(animated: true) { self.onDone(text) }
        })
        textView.becomeFirstResponder()
    }
}

/// 카메라 없이 기능을 살펴볼 수 있는 예시 안내문. 날짜는 늘 앞으로의 날로 만든다.
enum SampleNotice {
    static func text(now: Date = Date()) -> String {
        let calendar = KoreanFormat.gregorian()
        func day(_ offset: Int) -> String { KoreanFormat.day(calendar.date(byAdding: .day, value: offset, to: now)!, calendar: calendar) }
        return """
        가정통신문
        3학년 현장체험학습 안내
        학부모님 안녕하십니까? 아래와 같이 현장체험학습을 실시합니다.
        1. 일시: \(day(9)) 09:00 ~ 15:30
        2. 장소: 국립과천과학관
        3. 준비물: 도시락, 물통, 돗자리, 필기도구
        4. 참가 신청서를 \(day(2))까지 담임선생님께 제출해 주시기 바랍니다.
        5. 참가비 납부 기한: \(day(5)) 17:00
        문의: 교무실 02-000-0000
        한빛초등학교장
        """
    }
}
