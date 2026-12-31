import CoreGraphics
import Foundation
import ImageIO
import Vision

/// Vision으로 사진 속 글자를 읽어 위에서 아래, 왼쪽에서 오른쪽 순서의 글로 만든다.
public enum TextRecognizer {
    public struct Fragment: Equatable, Sendable {
        public var text: String
        /// Vision 좌표계(왼쪽 아래가 원점, 0~1).
        public var box: CGRect

        public init(text: String, box: CGRect) {
            self.text = text
            self.box = box
        }
    }

    public static func recognize(_ image: CGImage, orientation: CGImagePropertyOrientation = .up) async throws -> String {
        try await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.recognitionLanguages = ["ko-KR", "en-US"]
            request.usesLanguageCorrection = true
            request.customWords = NoticeExtractor.supplyLabels + NoticeExtractor.dateLabels + ["가정통신문", "관리사무소"]
            try VNImageRequestHandler(cgImage: image, orientation: orientation).perform([request])
            let fragments = (request.results ?? []).compactMap { observation in
                observation.topCandidates(1).first.map { Fragment(text: $0.string, box: observation.boundingBox) }
            }
            return layout(fragments)
        }.value
    }

    /// 표나 두 칸 배치에서도 같은 높이의 글자는 한 줄로 잇는다.
    public static func layout(_ fragments: [Fragment]) -> String {
        var rows: [[Fragment]] = []
        for fragment in fragments.sorted(by: { $0.box.midY > $1.box.midY }) {
            if let row = rows.last, let reference = row.last,
               abs(reference.box.midY - fragment.box.midY) < min(reference.box.height, fragment.box.height) * 0.5 {
                rows[rows.count - 1].append(fragment)
            } else {
                rows.append([fragment])
            }
        }
        return rows
            .map { $0.sorted { $0.box.minX < $1.box.minX }.map(\.text).joined(separator: " ") }
            .joined(separator: "\n")
    }
}
