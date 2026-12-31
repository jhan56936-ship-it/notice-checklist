import NoticeCore
import PDFKit
import UIKit

/// 사진·PDF·글을 읽어 체크리스트로 만든다.
enum NoticeReader {
    struct Result {
        var notice: Notice
        var images: [UIImage]
        /// AI 분석이 실패해 기기 안에서 읽은 결과만 쓴 이유.
        var aiProblem: String?
    }

    enum Failure: LocalizedError {
        case noText, unreadableFile

        var errorDescription: String? {
            switch self {
            case .noText: "글자를 찾지 못했어요. 밝은 곳에서 안내문이 꽉 차게 다시 찍어 주세요."
            case .unreadableFile: "이 파일은 열 수 없어요. 사진이나 PDF를 골라 주세요."
            }
        }
    }

    static func read(images: [UIImage]) async throws -> Result {
        var pages: [String] = []
        for image in images {
            guard let cgImage = image.cgImage else { continue }
            pages.append(try await TextRecognizer.recognize(cgImage, orientation: CGImagePropertyOrientation(image.imageOrientation)))
        }
        return try await read(text: pages.joined(separator: "\n\n"), images: images)
    }

    static func read(text: String, images: [UIImage] = []) async throws -> Result {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw Failure.noText }
        let local = NoticeExtractor().extract(from: text)
        guard AppSettings.isAIReady else { return Result(notice: local, images: images) }
        do {
            let notice = try await AINoticeAnalyzer(client: AppSettings.client).analyze(text, model: AppSettings.model)
            return Result(notice: notice, images: images)
        } catch {
            return Result(notice: local, images: images, aiProblem: error.localizedDescription)
        }
    }

    static func read(files urls: [URL]) async throws -> Result {
        var images: [UIImage] = []
        var texts: [String] = []
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            if let document = PDFDocument(url: url) {
                for index in 0..<min(document.pageCount, 10) {
                    guard let page = document.page(at: index) else { continue }
                    // 글자가 들어 있는 PDF는 그대로 읽고, 스캔본만 이미지로 바꿔 인식한다.
                    if let text = page.string, text.count > 20 { texts.append(text) } else {
                        let size = page.bounds(for: .mediaBox).size
                        images.append(page.thumbnail(of: CGSize(width: size.width * 3, height: size.height * 3), for: .mediaBox))
                    }
                }
            } else if let data = try? Data(contentsOf: url), let image = UIImage(data: data) {
                images.append(image)
            } else if let text = try? String(contentsOf: url, encoding: .utf8) {
                texts.append(text)
            }
        }
        if texts.isEmpty {
            guard !images.isEmpty else { throw Failure.unreadableFile }
            return try await read(images: images)
        }
        for image in images {
            guard let cgImage = image.cgImage else { continue }
            texts.append(try await TextRecognizer.recognize(cgImage))
        }
        return try await read(text: texts.joined(separator: "\n\n"), images: images)
    }
}

extension CGImagePropertyOrientation {
    init(_ orientation: UIImage.Orientation) {
        self = switch orientation {
        case .up: .up
        case .down: .down
        case .left: .left
        case .right: .right
        case .upMirrored: .upMirrored
        case .downMirrored: .downMirrored
        case .leftMirrored: .leftMirrored
        case .rightMirrored: .rightMirrored
        @unknown default: .up
        }
    }
}
