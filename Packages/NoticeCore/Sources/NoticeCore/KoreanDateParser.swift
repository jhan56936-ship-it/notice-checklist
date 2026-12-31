import Foundation

public struct DateMatch: Equatable, Sendable {
    public var start: Date
    public var end: Date?
    public var hasTime: Bool
    /// `end`에 시각까지 적혀 있으면 true.
    public var endHasTime: Bool
    /// 원문에서 날짜·요일·시간이 차지하는 구간.
    public var range: NSRange
    /// 적힌 요일과 실제 요일이 다르면 true.
    public var weekdayMismatch: Bool
}

struct TimeMatch: Equatable {
    var hour: Int
    var minute: Int
    var hasMeridiem: Bool
    var range: NSRange
}

/// 한국어 안내문에서 자주 쓰는 날짜 표기를 읽는다.
/// 여기서 못 읽은 줄은 `NSDataDetector`가 이어받는다.
public struct KoreanDateParser: Sendable {
    public var calendar: Calendar
    public var now: Date

    public init(now: Date = Date(), calendar: Calendar = KoreanFormat.gregorian()) {
        self.now = now
        self.calendar = calendar
    }

    // MARK: - 정규식

    private static let weekday = #"(?:\s*[(（\[]\s*([월화수목금토일])(?:요일)?\s*[)）\]]|\s*([월화수목금토일])요일)"#
    private static let rangeMark = #"[~∼～〜\-–—]"#

    /// 2027년 3월 5일(금) · 3월 5일 금요일
    private static let hangulDate = regex(#"(?<!\d)(?:(\d{4}|['’‘]?\d{2})\s*년도?\s*)?(\d{1,2})\s*월\s*(\d{1,2})\s*일"# + weekday + "?")
    /// 2027. 3. 5.(금) · 2027-03-05 · '27.3.5
    private static let numericDate = regex(#"(?<!\d)(\d{4}|['’‘]\d{2})\s*([.\-/])\s*(\d{1,2})\s*\2\s*(\d{1,2})(?!\d)\.?"# + weekday + "?")
    /// 3.5(금) · 3/5(금) — 요일이 있어야 날짜로 본다.
    private static let shortDate = regex(#"(?<![\d./])(\d{1,2})\s*[./]\s*(\d{1,2})\.?"# + weekday)
    /// 3/5까지 · 3/5 ~ 3/7
    private static let slashDate = regex(#"(?<![\d./])(\d{1,2})/(\d{1,2})(?![\d/])(?=\s*(?:까지|부터|~))"#)
    /// "3월 5일 ~ 7일", "3. 5.(금) ~ 6.(토)"의 뒷부분
    private static let trailingDay = regex(#"^\s*(?:부터)?\s*"# + rangeMark + #"?\s*(\d{1,2})\s*(?:일(?!간)|\.?(?=\s*[(（\[]\s*[월화수목금토일]))"# + weekday + "?")
    private static let clockTime = regex(#"(?:(오전|오후|낮|저녁|밤|아침|새벽)\s*)?(?<![\d:])(\d{1,2})\s*[：:]\s*(\d{2})(?![\d:])"#)
    private static let hangulTime = regex(#"(?:(오전|오후|낮|저녁|밤|아침|새벽)\s*)?(?<!\d)(\d{1,2})\s*시(?![간작])(?:\s*(\d{1,2})\s*분|\s*(반)(?![가-힣]))?"#)
    private static let noonTime = regex(#"정오"#)
    private static let rangeGap = regex(#"^\s*(?:부터\s*"# + rangeMark + #"?|"# + rangeMark + #")\s*$"#)

    // MARK: - 날짜

    private struct DateToken {
        var date: Date
        var mismatch: Bool
        var range: NSRange
    }

    public func matches(in line: String) -> [DateMatch] {
        let ns = line as NSString
        let tokens = dateTokens(in: ns)
        guard !tokens.isEmpty else { return detectorMatches(in: line) }
        let times = timeTokens(in: line).filter { time in
            !tokens.contains { NSIntersectionRange($0.range, time.range).length > 0 }
        }

        var results: [DateMatch] = []
        var index = 0
        while index < tokens.count {
            let first = tokens[index]
            let firstLimit = index + 1 < tokens.count ? tokens[index + 1].range.location : ns.length
            let firstTimes = adjacentTimes(after: first.range, limit: firstLimit, times: times, in: ns)

            var last: DateToken?
            if index + 1 < tokens.count {
                let next = tokens[index + 1]
                let gapStart = firstTimes.last.map { NSMaxRange($0.range) } ?? NSMaxRange(first.range)
                if Self.fullMatch(Self.rangeGap, ns.substring(with: NSRange(location: gapStart, length: next.range.location - gapStart))) {
                    last = next
                }
            }

            if let last {
                let limit = index + 2 < tokens.count ? tokens[index + 2].range.location : ns.length
                let lastTimes = adjacentTimes(after: last.range, limit: limit, times: times, in: ns)
                let startTime = firstTimes.first
                let endTime = lastTimes.last
                // "3.5(금)~3.6(토) 10:00~16:00"처럼 시간이 뒤에만 있으면 시작·종료 시각으로 나눈다.
                let start = startTime ?? (lastTimes.count > 1 ? lastTimes.first : nil)
                let upper = lastTimes.last.map { NSMaxRange($0.range) } ?? NSMaxRange(last.range)
                results.append(DateMatch(
                    start: apply(start, to: first.date),
                    end: apply(endTime, to: last.date),
                    hasTime: start != nil,
                    endHasTime: endTime != nil,
                    range: NSRange(location: first.range.location, length: upper - first.range.location),
                    weekdayMismatch: first.mismatch || last.mismatch
                ))
                index += 2
            } else {
                let span = resolveSpan(firstTimes)
                let upper = firstTimes.last.map { NSMaxRange($0.range) } ?? NSMaxRange(first.range)
                results.append(DateMatch(
                    start: apply(span.0, to: first.date),
                    end: span.1.map { apply($0, to: first.date) },
                    hasTime: span.0 != nil,
                    endHasTime: span.1 != nil,
                    range: NSRange(location: first.range.location, length: upper - first.range.location),
                    weekdayMismatch: first.mismatch
                ))
                index += 1
            }
        }
        return results
    }

    private func dateTokens(in line: NSString) -> [DateToken] {
        var tokens: [DateToken] = []
        func add(_ range: NSRange, year: String?, month: String, day: String, weekday: String?) {
            guard !tokens.contains(where: { NSIntersectionRange($0.range, range).length > 0 }),
                  let resolved = resolve(year: year.flatMap(Self.fullYear), month: Int(month) ?? 0, day: Int(day) ?? 0, weekday: weekday)
            else { return }
            tokens.append(DateToken(date: resolved.date, mismatch: resolved.mismatch, range: range))
        }

        for m in Self.hangulDate.matches(in: line as String, range: line.fullRange) {
            add(m.range, year: line.group(m, 1), month: line.group(m, 2)!, day: line.group(m, 3)!, weekday: line.group(m, 4) ?? line.group(m, 5))
        }
        for m in Self.numericDate.matches(in: line as String, range: line.fullRange) {
            add(m.range, year: line.group(m, 1), month: line.group(m, 3)!, day: line.group(m, 4)!, weekday: line.group(m, 5) ?? line.group(m, 6))
        }
        for m in Self.shortDate.matches(in: line as String, range: line.fullRange) {
            add(m.range, year: nil, month: line.group(m, 1)!, day: line.group(m, 2)!, weekday: line.group(m, 3) ?? line.group(m, 4))
        }
        for m in Self.slashDate.matches(in: line as String, range: line.fullRange) {
            add(m.range, year: nil, month: line.group(m, 1)!, day: line.group(m, 2)!, weekday: nil)
        }
        tokens.sort { $0.range.location < $1.range.location }

        // "3월 5일 ~ 7일"처럼 뒤쪽에 월이 빠진 표기를 채운다.
        for token in tokens {
            let from = NSMaxRange(token.range)
            let tail = line.substring(from: from) as NSString
            guard let m = Self.trailingDay.firstMatch(in: tail as String, range: tail.fullRange) else { continue }
            let lead = tail.substring(to: m.range(at: 1).location)
            guard lead.contains("부터") || lead.contains(where: { "~∼～〜-–—".contains($0) }) else { continue }
            let range = NSRange(location: from + m.range(at: 1).location, length: NSMaxRange(m.range) - m.range(at: 1).location)
            guard !tokens.contains(where: { NSIntersectionRange($0.range, range).length > 0 }) else { continue }
            let c = calendar.dateComponents([.year, .month], from: token.date)
            guard let day = Int(tail.group(m, 1)!),
                  let resolved = resolve(year: c.year, month: c.month!, day: day, weekday: tail.group(m, 2) ?? tail.group(m, 3)),
                  resolved.date >= token.date else { continue }
            tokens.append(DateToken(date: resolved.date, mismatch: resolved.mismatch, range: range))
        }
        return tokens.sorted { $0.range.location < $1.range.location }
    }

    private static func fullYear(_ text: String) -> Int? {
        guard let value = Int(text.filter(\.isNumber)) else { return nil }
        return value < 100 ? 2000 + value : value
    }

    /// 연도가 없으면 오늘과 가까운 해를 고르고, 요일이 어긋나면 표시해 둔다.
    /// 작년 안내문을 고쳐 쓰다 요일을 안 바꾼 경우가 흔해서, 요일에 맞춰 연도를 바꾸지는 않는다.
    func resolve(year: Int?, month: Int, day: Int, weekday: String?) -> (date: Date, mismatch: Bool)? {
        let expected = weekday.flatMap { KoreanFormat.weekdaySymbols.firstIndex(of: $0) }.map { $0 + 1 }
        func make(_ year: Int) -> Date? {
            let components = DateComponents(year: year, month: month, day: day)
            guard let date = calendar.date(from: components) else { return nil }
            let check = calendar.dateComponents([.month, .day], from: date)
            return check.month == month && check.day == day ? date : nil
        }
        func fits(_ date: Date) -> Bool {
            expected == nil || calendar.component(.weekday, from: date) == expected
        }

        if let year {
            return make(year).map { ($0, !fits($0)) }
        }
        let today = calendar.startOfDay(for: now)
        let thisYear = calendar.component(.year, from: now)
        // 지난 날짜는 세 배 멀게 본다. 약 석 달 전까지는 지난 안내문으로, 그보다 오래되면 내년으로 읽는다.
        func distance(_ date: Date) -> Int {
            let days = calendar.dateComponents([.day], from: today, to: date).day ?? 0
            return days >= 0 ? days : -days * 3
        }
        let candidates = (thisYear - 1...thisYear + 1).compactMap(make)
        guard let nearest = candidates.min(by: { distance($0) < distance($1) }) else { return nil }
        return (nearest, !fits(nearest))
    }

    // MARK: - 시간

    func timeTokens(in text: String) -> [TimeMatch] {
        let line = text as NSString
        var tokens: [TimeMatch] = []
        for m in Self.clockTime.matches(in: text, range: line.fullRange) {
            let raw = line.group(m, 2)!
            guard let time = Self.normalize(meridiem: line.group(m, 1), hour: Int(raw)!, minute: Int(line.group(m, 3)!)!, assumePM: raw.count == 1) else { continue }
            tokens.append(TimeMatch(hour: time.0, minute: time.1, hasMeridiem: line.group(m, 1) != nil, range: m.range))
        }
        for m in Self.hangulTime.matches(in: text, range: line.fullRange) {
            let minute = line.group(m, 4) != nil ? 30 : Int(line.group(m, 3) ?? "0")!
            guard let time = Self.normalize(meridiem: line.group(m, 1), hour: Int(line.group(m, 2)!)!, minute: minute, assumePM: true) else { continue }
            tokens.append(TimeMatch(hour: time.0, minute: time.1, hasMeridiem: line.group(m, 1) != nil, range: m.range))
        }
        for m in Self.noonTime.matches(in: text, range: line.fullRange) {
            tokens.append(TimeMatch(hour: 12, minute: 0, hasMeridiem: true, range: m.range))
        }
        return tokens.sorted { $0.range.location < $1.range.location }
    }

    /// 오전·오후가 없는 1~6시는 안내문 관례대로 오후로 읽는다.
    private static func normalize(meridiem: String?, hour: Int, minute: Int, assumePM: Bool) -> (Int, Int)? {
        guard (0...24).contains(hour), (0..<60).contains(minute) else { return nil }
        if hour == 24 { return (23, 59) }
        switch meridiem {
        case "오전", "아침", "새벽":
            return (hour == 12 ? 0 : hour, minute)
        case "오후", "저녁", "낮":
            return (hour < 12 ? (meridiem == "낮" && hour >= 10 ? hour : hour + 12) : hour, minute)
        case "밤":
            return hour == 12 ? (23, 59) : (hour >= 6 && hour < 12 ? hour + 12 : hour, minute)
        default:
            return (assumePM && (1...6).contains(hour) ? hour + 12 : hour, minute)
        }
    }

    /// 날짜 바로 뒤에 이어지는 시간만 붙인다. 사이에 다른 문장이 있으면 별개로 본다.
    private func adjacentTimes(after range: NSRange, limit: Int, times: [TimeMatch], in line: NSString) -> [TimeMatch] {
        var result: [TimeMatch] = []
        var cursor = NSMaxRange(range)
        for time in times where time.range.location >= cursor && NSMaxRange(time.range) <= limit {
            let gap = line.substring(with: NSRange(location: cursor, length: time.range.location - cursor))
            let allowed = gap.allSatisfy { $0.isWhitespace || "~∼～〜-–—,()[]:/".contains($0) || "부터".contains($0) }
            guard allowed, gap.count <= 8, result.count < 2 else { break }
            result.append(time)
            cursor = NSMaxRange(time.range)
        }
        return result
    }

    func resolveSpan(_ times: [TimeMatch]) -> (TimeMatch?, TimeMatch?) {
        guard let first = times.first else { return (nil, nil) }
        guard times.count > 1 else { return (first, nil) }
        var second = times[1]
        if !second.hasMeridiem, (second.hour, second.minute) <= (first.hour, first.minute), second.hour + 12 < 24 {
            second.hour += 12
        }
        return (first, (second.hour, second.minute) > (first.hour, first.minute) ? second : nil)
    }

    func apply(_ time: TimeMatch?, to date: Date) -> Date {
        guard let time else { return date }
        return calendar.date(bySettingHour: time.hour, minute: time.minute, second: 0, of: date) ?? date
    }

    // MARK: - NSDataDetector

    /// "내일 오후 3시", "March 5, 2027"처럼 위 규칙이 모르는 표기는 시스템 감지기에 맡긴다.
    private func detectorMatches(in line: String) -> [DateMatch] {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue) else { return [] }
        let ns = line as NSString
        return detector.matches(in: line, range: ns.fullRange).compactMap { result in
            guard let date = result.date else { return nil }
            let text = ns.substring(with: result.range)
            let times = timeTokens(in: text)
            // 감지기는 "밤 9시"나 "2월 30일"도 날짜로 바꿔 주므로, 날짜가 분명한 표현만 받는다.
            let trusted = #"오늘|내일|모레|(?:이번|다음)\s*(?:주|달)|[월화수목금토일]요일|\d{4}|[A-Za-z]{3,}"#
            guard text.range(of: trusted, options: .regularExpression) != nil else { return nil }
            let hasTime = !times.isEmpty || text.range(of: #"\d\s*(?:am|pm)"#, options: [.regularExpression, .caseInsensitive]) != nil
            let end = result.duration > 0 ? date.addingTimeInterval(result.duration) : nil
            return DateMatch(start: hasTime ? date : calendar.startOfDay(for: date), end: hasTime ? end : nil, hasTime: hasTime, endHasTime: hasTime && end != nil, range: result.range, weekdayMismatch: false)
        }
    }

    // MARK: -

    private static func regex(_ pattern: String) -> NSRegularExpression {
        try! NSRegularExpression(pattern: pattern)
    }

    private static func fullMatch(_ regex: NSRegularExpression, _ text: String) -> Bool {
        regex.firstMatch(in: text, range: (text as NSString).fullRange) != nil
    }
}

extension NSString {
    var fullRange: NSRange { NSRange(location: 0, length: length) }

    func group(_ match: NSTextCheckingResult, _ index: Int) -> String? {
        let range = match.range(at: index)
        return range.location == NSNotFound ? nil : substring(with: range)
    }
}
