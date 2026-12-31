import Foundation

/// 인식한 글에서 날짜·준비물·제출 기한만 골라낸다. 인터넷 없이 기기 안에서 돈다.
public struct NoticeExtractor: Sendable {
    public var calendar: Calendar
    public var now: Date

    public init(now: Date = Date(), calendar: Calendar = KoreanFormat.gregorian()) {
        self.now = now
        self.calendar = calendar
    }

    public func extract(from rawText: String) -> Notice {
        let lines = Self.normalize(rawText)
        let parser = KoreanDateParser(now: now, calendar: calendar)
        let title = Self.title(in: lines, parser: parser)
        let subject = Self.subject(from: title)

        var items: [ChecklistItem] = []
        items += dateItems(in: lines, subject: subject, parser: parser)
        items += supplyItems(in: lines, parser: parser)

        return Notice(title: title, category: Self.category(of: lines.map(\.text).joined(separator: "\n")),
                      createdAt: now, rawText: rawText, items: items)
    }

    // MARK: - 줄 나누기

    enum Marker: Equatable { case none, bullet, circled, numberDot, numberParen, hangul }

    struct Line {
        var text: String
        var marker: Marker
        /// 머리 기호를 뗀 내용.
        var body: String
        var label: String?
        /// 이름표(`준비물:`) 뒤의 내용. 이름표가 없으면 `body`와 같다.
        var content: String
    }

    static func normalize(_ raw: String) -> [Line] {
        raw.precomposedStringWithCanonicalMapping
            .replacingOccurrences(of: "：", with: ":")
            .replacingOccurrences(of: "\u{00A0}", with: " ")
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .map(makeLine)
    }

    private static let markers: [(Marker, String)] = [
        (.bullet, #"^(?:[•·∙○●◦▪■□◆◇▶▷►☞※*✓✔☑❍◎]+|[-–](?=\s*[^\d\s]))\s*"#),
        (.circled, #"^[①-⑳]\s*"#),
        (.numberDot, #"^\d{1,2}\.(?!\s*\d{1,2}\s*[.(（일월])\s*"#),
        (.numberParen, #"^\(?\d{1,2}\)\s*"#),
        (.hangul, #"^[가나다라마바사아자차카타파하][.)]\s*"#),
    ]

    private static func makeLine(_ text: String) -> Line {
        var marker = Marker.none
        var body = text
        for (kind, pattern) in markers {
            if let range = text.range(of: pattern, options: .regularExpression) {
                marker = kind
                body = String(text[range.upperBound...])
                break
            }
        }
        var label: String?
        var content = body
        if let range = body.range(of: #"^[^:\d]{1,16}?\s*:\s*"#, options: .regularExpression) {
            label = body[range].replacingOccurrences(of: ":", with: "").trimmingCharacters(in: .whitespaces)
            content = String(body[range.upperBound...])
        } else if let known = (supplyLabels + dateLabels + placeLabels).first(where: { compact(body).hasPrefix($0) }) {
            // 인식 과정에서 쌍점이 빠진 "준비물 실내화, 물통" 형태.
            if let end = body.endIndex(ofCompactPrefix: known), end == body.endIndex || " \t".contains(body[end]) {
                label = known
                content = body[end...].trimmingCharacters(in: .whitespaces)
            }
        }
        return Line(text: text, marker: marker, body: body, label: label, content: content)
    }

    static func compact(_ text: String) -> String { text.filter { !$0.isWhitespace } }

    // MARK: - 제목·종류

    private static let titleWords = ["안내", "알림", "공지", "신청", "모집", "실시", "개최", "예약", "교육", "행사", "공사", "점검", "검진", "학습", "총회", "설명회"]
    private static let genericTitles: Set<String> = ["가정통신문", "안내문", "공지사항", "알림장", "알림", "공고문", "공고", "안내", "공지"]

    static func title(in lines: [Line], parser: KoreanDateParser) -> String {
        func clean(_ text: String) -> String {
            text.trimmingCharacters(in: CharacterSet(charactersIn: " 「」『』<>〈〉《》[]【】\"'“”*-=~■□◆◇●○▶※"))
        }
        let head = lines.filter { !$0.text.isEmpty }.prefix(12).filter {
            $0.label == nil && parser.matches(in: $0.text).isEmpty && !$0.text.contains("☎")
        }.map { clean($0.body) }
        let candidates = head.filter { (4...40).contains($0.count) && !genericTitles.contains(compact($0)) && !$0.hasSuffix(".") && !$0.hasSuffix("니다") }
        return candidates.first { text in titleWords.contains { text.contains($0) } }
            ?? candidates.first
            ?? head.first { !$0.isEmpty }
            ?? "제목 없는 안내문"
    }

    /// "현장체험학습 안내" → "현장체험학습"
    static func subject(from title: String) -> String {
        var text = title
        while let range = text.range(of: #"\s*(?:안내문?|알림|공지|실시|개최|협조|요청|신청서?|및)$"#, options: .regularExpression),
              range.lowerBound > text.startIndex {
            text = String(text[..<range.lowerBound])
        }
        return text
    }

    private static let categoryWords: [(NoticeCategory, [String])] = [
        (.school, ["학교", "학년", "학부모", "담임", "가정통신문", "학생", "유치원", "어린이집", "교장", "원장님", "등교", "하교", "수업"]),
        (.apartment, ["아파트", "입주민", "관리사무소", "관리소", "세대", "입주자", "주차", "엘리베이터", "승강기", "단수", "단지", "관리비"]),
        (.hospital, ["병원", "의원", "진료", "검진", "환자", "내원", "외래", "금식", "처방", "수술", "검사", "보건소", "예방접종"]),
    ]

    static func category(of text: String) -> NoticeCategory {
        let scores = categoryWords.map { entry in
            (entry.0, entry.1.reduce(0) { $0 + text.components(separatedBy: $1).count - 1 })
        }
        guard let best = scores.max(by: { $0.1 < $1.1 }), best.1 > 0 else { return .other }
        return best.0
    }

    // MARK: - 날짜와 제출 기한

    static let dateLabels = ["행사일시", "운영일시", "진료일시", "예약일시", "검사일시", "일시", "날짜", "일자", "기간", "행사일", "예약일", "진료일", "일정",
                             "제출기한", "제출기간", "제출일", "신청기한", "신청기간", "접수기간", "접수기한", "납부기한", "납부기간", "회신기한", "반납기한", "마감일", "마감", "기한", "시간"]
    static let placeLabels = ["집결장소", "장소", "위치"]
    private static let genericEventLabels: Set<String> = ["행사일시", "운영일시", "일시", "날짜", "일자", "기간", "행사일", "일정", "시간", "때", "언제", "행사기간", "운영기간", "예약일시", "진료일시", "검사일시", "예약일", "진료일", "일시및장소", "날짜및시간"]
    private static let deadlineVerbs = ["제출", "신청", "납부", "접수", "회신", "반납", "등록", "예약", "입금", "응답"]
    private static let deadlineWords = ["마감", "기한"]
    private static let notDeadlineWords = ["발표", "결과", "시작일", "공사", "휴관", "휴무", "단수", "중단", "전시", "운영"]
    private static let issuedWords = ["시행일", "발행일", "작성일", "게시일", "공고일", "게시기간", "등록일"]

    private func dateItems(in lines: [Line], subject: String, parser: KoreanDateParser) -> [ChecklistItem] {
        var items: [ChecklistItem] = []
        var place: String?
        var lastEventIndex: Int?
        var lastEventLine = -10
        let lastContentLine = lines.lastIndex { !$0.text.isEmpty } ?? 0

        for (index, line) in lines.enumerated() where !line.text.isEmpty {
            let label = line.label.map(Self.compact)
            if let label, Self.placeLabels.contains(label), place == nil, !line.content.isEmpty {
                place = String(line.content.prefix(60))
                continue
            }
            if let label, Self.issuedWords.contains(where: label.contains) { continue }

            let matches = parser.matches(in: line.text)
            if matches.isEmpty {
                // "일시: 3월 5일" 다음 줄에 "시간: 10:00~12:00"만 따로 적힌 경우.
                if let position = lastEventIndex, index - lastEventLine <= 3, !items[position].hasTime, let date = items[position].date,
                   label == nil || label!.contains("시간") {
                    let times = parser.timeTokens(in: line.text)
                    let span = parser.resolveSpan(times)
                    if let start = span.0, label != nil || line.body.count <= 20 {
                        items[position].date = parser.apply(start, to: date)
                        items[position].endDate = span.1.map { parser.apply($0, to: date) } ?? items[position].endDate
                        items[position].hasTime = true
                        items[position].sourceText += "\n" + line.text
                    }
                }
                continue
            }

            let previous = lines[..<index].last { !$0.text.isEmpty }
            let ns = line.text as NSString
            for (order, match) in matches.enumerated() {
                let segmentStart = order == 0 ? 0 : NSMaxRange(matches[order - 1].range)
                let segmentEnd = order + 1 < matches.count ? matches[order + 1].range.location : ns.length
                let before = ns.substring(with: NSRange(location: segmentStart, length: match.range.location - segmentStart))
                let after = ns.substring(with: NSRange(location: NSMaxRange(match.range), length: segmentEnd - NSMaxRange(match.range)))
                let segment = before + " " + after

                // 맨 아래 "2027. 3. 2."처럼 날짜만 덩그러니 있으면 발행일이다.
                if matches.count == 1, !segment.contains(where: \.isLetter) {
                    let previousLabel = previous.flatMap { line in line.content.isEmpty || Self.dateLabels.contains(Self.compact(line.body)) ? line.label ?? line.body : nil }
                    let next = lines[(index + 1)...].first { !$0.text.isEmpty }?.text ?? ""
                    let signed = next.range(of: #"(?:장|대표|일동|귀하|직인|인\)|드림|올림)\s*$"#, options: .regularExpression) != nil
                    if previousLabel == nil, signed || !match.hasTime && index * 10 >= lastContentLine * 6 || index <= 2 { continue }
                }

                let isDeadline = Self.isDeadline(label: label, segment: segment, after: after)
                let title = Self.itemTitle(label: line.label, segment: segment, subject: subject, isDeadline: isDeadline)
                var item = ChecklistItem(kind: isDeadline ? .deadline : .event, title: title, sourceText: line.text)
                if isDeadline, let end = match.end {
                    item.date = end
                    item.hasTime = match.endHasTime
                } else {
                    item.date = match.start
                    item.endDate = match.end
                    item.hasTime = match.hasTime
                }
                if match.weekdayMismatch { item.warning = "안내문의 날짜와 요일이 서로 달라요." }
                items.append(item)
                if !isDeadline {
                    lastEventIndex = items.count - 1
                    lastEventLine = index
                }
            }
        }

        for index in items.indices where items[index].kind == .event { items[index].location = place }
        return Self.deduplicate(items, subject: subject, calendar: calendar)
    }

    private static func isDeadline(label: String?, segment: String, after: String) -> Bool {
        let words = (label ?? "") + compact(segment)
        if notDeadlineWords.contains(where: words.contains) && !deadlineVerbs.contains(where: words.contains) { return false }
        if words.contains("발표") || words.contains("결과") { return false }
        if compact(after).range(of: #"^.{0,4}까지"#, options: .regularExpression) != nil { return true }
        if deadlineWords.contains(where: words.contains) { return true }
        if let label, deadlineVerbs.contains(where: label.contains), !label.contains("예약일") , !label.contains("후") { return true }
        return segment.range(of: #"(?:제출|회신|납부|반납|입금)(?:해|하|바랍|부탁)"#, options: .regularExpression) != nil
    }

    private static func itemTitle(label: String?, segment: String, subject: String, isDeadline: Bool) -> String {
        let verb = deadlineVerbs.first { segment.contains($0) }
        if let label {
            let key = compact(label)
            if isDeadline {
                if let verb = deadlineVerbs.first(where: key.contains) {
                    let object = key.replacingOccurrences(of: #"(?:기한|기간|마감일?|일자?|일시)$"#, with: "", options: .regularExpression)
                    return object == verb ? "\(subject) \(verb)" : label.replacingOccurrences(of: #"\s*(?:기한|기간|마감일?|일시)$"#, with: "", options: .regularExpression)
                }
                if deadlineWords.contains(where: key.contains) { return "\(subject) \(verb ?? "마감")" }
            } else if genericEventLabels.contains(key) {
                return subject
            }
            return label
        }

        var text = segment
        let rules: [(String, String)] = [
            (#"^\s*(?:[•·∙○●◦▪■□◆◇▶▷►☞※*✓☑①-⑳-]|\(?\d{1,2}[.)]|[가나다라마바사아자차카타파하][.)])+\s*"#, ""),
            // "카드 신청은 … 접수해 주세요"는 앞의 '카드 신청'만 남긴다.
            (#"(제출|신청|납부|접수|회신|반납|등록|예약)(?:은|는)\s.*$"#, "$1"),
            (#"^\s*(?:까지|부터|에는?|은|는|이|가)(?=\s|$|[,.])"#, " "),
            (#"\s까지(?:는|만)?(?=\s|$|[,.])"#, " "),
            (#"\s*(?:하여|하시어|해)?\s*(?:주시기|주시길|하시기|하여야|주실 것을)\s*(?:바랍니다|부탁드립니다|합니다).*$"#, ""),
            (#"\s*(?:해|하여)?\s*(?:주세요|주십시오|주시면 됩니다).*$"#, ""),
            (#"\s*(?:하세요|하십시오|합니다|됩니다|있습니다|예정입니다|입니다|바랍니다|부탁드립니다).*$"#, ""),
            (#"\(\s*\)|\[\s*\]"#, " "),
            (#"(?:담임\s*선생님|관리사무소|관리소|학교|교무실|행정실|접수처|원무과)(?:께|로|에|으로)\s+"#, ""),
            (#"(?:꼭|반드시|필히)\s+"#, ""),
            (#"(?:을|를)\s+(제출|신청|납부|접수|회신|반납|등록|예약|입금)"#, " $1"),
            (#"(?:을|를)\s+보내\s*$"#, " 보내기"),
            (#"\s*(?:을|를|이|가|은|는)?\s*(?:실시|진행|예정|개최)?\s*$"#, ""),
            (#"\s+"#, " "),
        ]
        for (pattern, replacement) in rules {
            text = text.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
        }
        text = text.trimmingCharacters(in: CharacterSet(charactersIn: " ,.:·-~()[]"))
        guard text.count >= 2, text.contains(where: \.isLetter) else {
            return isDeadline ? "\(subject) \(verb ?? "마감")" : subject
        }
        if text == verb { return "\(subject) \(text)" }
        return text.count > 34 ? String(text.prefix(33)) + "…" : text
    }

    /// 제목과 본문에 같은 날짜가 두 번 나오면 하나로 합친다.
    static func deduplicate(_ items: [ChecklistItem], subject: String, calendar: Calendar) -> [ChecklistItem] {
        var result: [ChecklistItem] = []
        for item in items {
            guard let date = item.date, let index = result.firstIndex(where: { other in
                guard other.kind == item.kind, let otherDate = other.date, calendar.isDate(otherDate, inSameDayAs: date) else { return false }
                if other.hasTime && item.hasTime && otherDate != date { return false }
                let a = compact(other.title), b = compact(item.title), s = compact(subject)
                return a.contains(b) || b.contains(a) || a == s || b == s || a.hasPrefix(s) && b.hasPrefix(s)
            }) else {
                result.append(item)
                continue
            }
            var merged = result[index]
            if item.hasTime && !merged.hasTime {
                merged.date = item.date
                merged.endDate = item.endDate ?? merged.endDate
                merged.hasTime = true
            }
            merged.endDate = merged.endDate ?? item.endDate
            merged.warning = merged.warning ?? item.warning
            result[index] = merged
        }
        return result
    }

    // MARK: - 준비물

    static let supplyLabels = ["개인준비물", "준비물품", "준비물", "지참물", "지참서류", "구비서류", "제출서류", "필요서류", "가져올것", "챙길것", "소지품"]
    private static let requestEnding = #"(?:바랍니다|주세요|주십시오|하세요|하십시오|오세요|오십시오|해야|필수|요망|부탁드립니다|지참)\s*[.!]?\s*$"#

    private func supplyItems(in lines: [Line], parser: KoreanDateParser) -> [ChecklistItem] {
        var found: [(String, String)] = []
        var section: (header: Marker, list: Marker?, open: Bool)?

        for line in lines {
            if line.text.isEmpty {
                if section?.list != nil { section = nil }
                continue
            }
            let label = line.label.map(Self.compact)
            if let label, Self.supplyLabels.contains(where: label.hasPrefix) {
                let parts = Self.splitSupplies(line.content)
                found += parts.map { ($0, line.text) }
                section = (line.marker, nil, parts.isEmpty || line.content.hasSuffix(","))
                continue
            }
            if var current = section {
                let isHeading = line.marker != .none && line.marker == current.header
                let isList = line.marker != .none && (current.list == nil || current.list == line.marker)
                let isContinuation = line.marker == .none && current.open
                if !isHeading, line.label == nil, isList || isContinuation, parser.matches(in: line.text).isEmpty,
                   line.text.range(of: #"니다\.?$"#, options: .regularExpression) == nil {
                    found += Self.splitSupplies(line.body).map { ($0, line.text) }
                    if isList { current.list = line.marker }
                    current.open = line.body.hasSuffix(",") || (isContinuation && current.list == nil && current.open && line.body.count <= 14)
                    section = current
                    continue
                }
                section = nil
            }
            found += Self.suppliesInSentence(line.text).map { ($0, line.text) }
        }

        var seen: Set<String> = []
        return found.compactMap { name, source in
            seen.insert(Self.compact(name)).inserted ? ChecklistItem(kind: .supply, title: name, sourceText: source) : nil
        }
    }

    /// "내원 시 신분증과 진료카드를 지참해 주세요." → [신분증, 진료카드]
    static func suppliesInSentence(_ sentence: String) -> [String] {
        guard sentence.range(of: requestEnding, options: .regularExpression) != nil,
              let range = sentence.range(of: #"(?:을|를|은|는)?\s*(?:꼭|반드시|필히|함께|미리)?\s*(?:지참|준비하|준비해|챙겨|가져오|가져와|구비)"#, options: .regularExpression)
        else { return [] }
        var object = String(sentence[..<range.lowerBound])
        let lead = #"^.*(?:\s시에?는?|때에?는?|날에?는?|당일에?는?|께서는|에는|까지|하여|시고|하고|위해|경우|분은|학생은|,)\s+"#
        if let prefix = object.range(of: lead, options: .regularExpression) {
            // 쉼표는 준비물끼리도 나누므로, 앞에 안내 문구가 있을 때만 잘라낸다.
            let head = object[prefix]
            if !head.hasSuffix(", ") && !head.hasSuffix(",") { object = String(object[prefix.upperBound...]) }
        }
        let parts = splitSupplies(object)
        return parts.allSatisfy { $0.count <= 20 } ? parts : []
    }

    static func splitSupplies(_ text: String) -> [String] {
        var parts: [String] = []
        var current = ""
        var depth = 0
        for character in text {
            if "([（".contains(character) { depth += 1 }
            if ")]）".contains(character) { depth = max(0, depth - 1) }
            if depth == 0, ",、，;·∙ㆍ".contains(character) {
                parts.append(current)
                current = ""
            } else {
                current.append(character)
            }
        }
        parts.append(current)
        return parts.flatMap(splitByParticle).map(cleanSupply).filter { name in
            (1...40).contains(name.count) && name.contains(where: \.isLetter) && !["없음", "추후 안내", "추후안내", "기타"].contains(name)
        }
    }

    /// "신분증과 진료카드", "물통 및 간식"을 나눈다. "사과 2개"의 '과'는 앞 글자에 받침이 없어 남는다.
    private static func splitByParticle(_ text: String) -> [String] {
        var result = [""]
        let words = text.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        for (index, word) in words.enumerated() {
            if ["및", "그리고", "/", "와", "과"].contains(word) {
                result.append("")
                continue
            }
            var kept = word
            var splits = false
            if index < words.count - 1, word.count >= 3, !word.contains("("), let last = word.last, last == "과" || last == "와" {
                let stem = word.dropLast()
                if let hasFinal = stem.last?.hasFinalConsonant, hasFinal == (last == "과") {
                    kept = String(stem)
                    splits = true
                }
            }
            result[result.count - 1] += (result[result.count - 1].isEmpty ? "" : " ") + kept
            if splits { result.append("") }
        }
        return result
    }

    private static func cleanSupply(_ text: String) -> String {
        var name = text
        for pattern in [#"^\s*[-•·∙○●◦▪■□◆◇▶▷✓☑*①-⑳]+\s*"#, #"\s*(?:을|를)?\s*(?:꼭|반드시)?\s*(?:지참|준비|챙겨|가져).*$"#, #"\s+등(?:을|은|의)?\s*$"#, #"^\s*(?:각자|개인별로?|꼭|반드시)\s+"#] {
            name = name.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        }
        return name.trimmingCharacters(in: CharacterSet(charactersIn: " .:-~"))
    }
}

private extension Character {
    /// 한글 음절에 받침이 있는지. 한글이 아니면 nil.
    var hasFinalConsonant: Bool? {
        guard let scalar = unicodeScalars.first, (0xAC00...0xD7A3).contains(scalar.value) else { return nil }
        return (scalar.value - 0xAC00) % 28 != 0
    }
}

private extension String {
    /// 공백을 무시하고 `prefix`와 맞는 앞부분의 끝 위치.
    func endIndex(ofCompactPrefix prefix: String) -> String.Index? {
        var remaining = prefix[...]
        var index = startIndex
        while index < endIndex, let next = remaining.first {
            if self[index] == next {
                remaining = remaining.dropFirst()
            } else if !self[index].isWhitespace {
                return nil
            }
            index = self.index(after: index)
        }
        return remaining.isEmpty ? index : nil
    }
}
