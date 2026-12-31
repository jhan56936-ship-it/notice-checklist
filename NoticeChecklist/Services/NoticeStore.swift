import Foundation
import NoticeCore
import UIKit

extension Notification.Name {
    /// 안내문이나 휴대폰 캘린더가 바뀌어 화면을 다시 그려야 할 때.
    static let scheduleDidChange = Notification.Name("scheduleDidChange")
}

/// 안내문과 스캔 이미지를 기기 안에 보관한다.
@MainActor
final class NoticeStore {
    static let shared = NoticeStore()

    private(set) var notices: [Notice] = []
    /// 저장 파일을 읽거나 쓰지 못했을 때의 안내.
    private(set) var problem: String?

    private let folder: URL
    private var file: URL { folder.appending(path: "notices.json") }

    /// Mac 빌드는 샌드박스가 없어 앱마다 폴더를 나눠야 한다.
    nonisolated static let defaultFolder = URL.applicationSupportDirectory.appending(path: Bundle.main.bundleIdentifier ?? "NoticeChecklist").appending(path: "Notices")

    init(folder: URL = NoticeStore.defaultFolder) {
        self.folder = folder
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: file.path) {
                notices = try JSONDecoder().decode([Notice].self, from: Data(contentsOf: file))
            }
        } catch {
            // 읽지 못한 파일을 빈 목록으로 덮어쓰지 않도록 옆으로 옮겨 둔다.
            let backup = folder.appending(path: "notices-\(Int(Date().timeIntervalSince1970)).broken.json")
            try? FileManager.default.moveItem(at: file, to: backup)
            problem = "저장된 안내문을 읽지 못해 따로 보관했어요."
        }
    }

    func notice(_ id: UUID) -> Notice? { notices.first { $0.id == id } }

    func add(_ notice: Notice, images: [UIImage]) {
        var notice = notice
        notice.imageFileNames = images.enumerated().compactMap { index, image in
            let name = "\(notice.id.uuidString)-\(index).jpg"
            guard let data = image.jpegData(compressionQuality: 0.7),
                  (try? data.write(to: folder.appending(path: name), options: [.atomic, .completeFileProtection])) != nil else { return nil }
            return name
        }
        notices.insert(notice, at: 0)
        save()
    }

    func update(_ notice: Notice) {
        guard let index = notices.firstIndex(where: { $0.id == notice.id }), notices[index] != notice else { return }
        notices[index] = notice
        save()
    }

    func update(itemID: UUID, _ change: (inout ChecklistItem) -> Void) {
        for index in notices.indices {
            guard let position = notices[index].items.firstIndex(where: { $0.id == itemID }) else { continue }
            var notice = notices[index]
            change(&notice.items[position])
            return update(notice)
        }
    }

    func delete(_ id: UUID) {
        guard let notice = notice(id) else { return }
        for name in notice.imageFileNames { try? FileManager.default.removeItem(at: folder.appending(path: name)) }
        notices.removeAll { $0.id == id }
        save()
    }

    func images(of notice: Notice) -> [UIImage] {
        notice.imageFileNames.compactMap { UIImage(contentsOfFile: folder.appending(path: $0).path) }
    }

    private func save() {
        do {
            // 백그라운드 확인 중에도 읽을 수 있어야 하므로 첫 잠금 해제 이후 접근을 허용한다.
            try JSONEncoder().encode(notices).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            problem = nil
        } catch {
            problem = "안내문을 저장하지 못했어요. 저장 공간을 확인해 주세요."
        }
        NotificationCenter.default.post(name: .scheduleDidChange, object: nil)
    }
}
