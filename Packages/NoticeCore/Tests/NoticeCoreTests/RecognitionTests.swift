import CoreText
import Foundation
import Testing
@testable import NoticeCore

/// 안내문을 그림으로 그린 뒤 Vision으로 읽어, 사진에서 체크리스트까지 이어지는지 본다.
@Suite struct RecognitionTests {
    func render(_ text: String) -> CGImage {
        let width = 1400, height = 1100
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let font = CTFontCreateWithName("AppleSDGothicNeo-Regular" as CFString, 34, nil)
        for (index, line) in text.components(separatedBy: "\n").enumerated() {
            let string = NSAttributedString(string: line, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
            context.textPosition = CGPoint(x: 80, y: height - 110 - index * 80)
            CTLineDraw(CTLineCreateWithAttributedString(string), context)
        }
        return context.makeImage()!
    }

    @Test func photoBecomesChecklist() async throws {
        let text = try await TextRecognizer.recognize(render(Sample.school))
        let notice = NoticeExtractor(now: now, calendar: seoul).extract(from: text)
        #expect(notice.category == .school)
        #expect(notice.items(of: .event).map(\.date) == [date(2027, 3, 12, 9)], "\(text)")
        #expect(notice.items(of: .deadline).map(\.date) == [date(2027, 3, 5), date(2027, 3, 8, 17)], "\(text)")
        #expect(notice.items(of: .supply).map(\.title).starts(with: ["도시락", "물통", "돗자리"]), "\(text)")
    }
}
