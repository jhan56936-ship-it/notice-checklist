import Foundation

/// 안내문을 보낸 곳.
public enum NoticeCategory: String, Codable, CaseIterable, Sendable {
    case school, apartment, hospital, other

    public var title: String {
        switch self {
        case .school: "학교"
        case .apartment: "아파트"
        case .hospital: "병원"
        case .other: "기타"
        }
    }

    public var symbolName: String {
        switch self {
        case .school: "graduationcap"
        case .apartment: "building.2"
        case .hospital: "cross.case"
        case .other: "doc.text"
        }
    }
}

/// 안내문에서 뽑아내는 세 가지 항목.
public enum ItemKind: String, Codable, CaseIterable, Sendable {
    case deadline, event, supply

    public var title: String {
        switch self {
        case .deadline: "제출 기한"
        case .event: "날짜"
        case .supply: "준비물"
        }
    }

    public var symbolName: String {
        switch self {
        case .deadline: "tray.and.arrow.up"
        case .event: "calendar"
        case .supply: "bag"
        }
    }
}

public struct ChecklistItem: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var kind: ItemKind
    public var title: String
    /// 시작 시각. `hasTime`이 false면 그날 0시.
    public var date: Date?
    public var endDate: Date?
    public var hasTime: Bool
    public var location: String?
    public var isDone: Bool
    /// 이 항목을 뽑아낸 원문 줄.
    public var sourceText: String
    /// 사용자가 다시 확인해야 하는 이유. 예: 날짜와 요일이 서로 다름.
    public var warning: String?
    /// 연결된 캘린더 일정(EKEvent)의 식별자.
    public var calendarEventID: String?
    /// 연결된 미리 알림(EKReminder)의 식별자.
    public var reminderID: String?

    public init(
        id: UUID = UUID(), kind: ItemKind, title: String, date: Date? = nil, endDate: Date? = nil,
        hasTime: Bool = false, location: String? = nil, isDone: Bool = false, sourceText: String = "",
        warning: String? = nil, calendarEventID: String? = nil, reminderID: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.date = date
        self.endDate = endDate
        self.hasTime = hasTime
        self.location = location
        self.isDone = isDone
        self.sourceText = sourceText
        self.warning = warning
        self.calendarEventID = calendarEventID
        self.reminderID = reminderID
    }

    /// `day`가 이 항목의 기간에 들어가는지.
    public func occurs(on day: Date, calendar: Calendar) -> Bool {
        guard let date else { return false }
        let target = calendar.startOfDay(for: day)
        let first = calendar.startOfDay(for: date)
        let last = calendar.startOfDay(for: endDate ?? date)
        return first <= target && target <= max(first, last)
    }

    /// 지났다고 볼 수 있는 시점. 시간이 없으면 그날이 끝날 때.
    public func expiry(calendar: Calendar) -> Date? {
        guard let last = endDate ?? date else { return nil }
        if hasTime { return last }
        return calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: last))
    }
}

public struct Notice: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var title: String
    public var category: NoticeCategory
    public var createdAt: Date
    public var rawText: String
    public var items: [ChecklistItem]
    public var imageFileNames: [String]
    public var analyzedByAI: Bool

    public init(
        id: UUID = UUID(), title: String, category: NoticeCategory, createdAt: Date = Date(),
        rawText: String, items: [ChecklistItem], imageFileNames: [String] = [], analyzedByAI: Bool = false
    ) {
        self.id = id
        self.title = title
        self.category = category
        self.createdAt = createdAt
        self.rawText = rawText
        self.items = items
        self.imageFileNames = imageFileNames
        self.analyzedByAI = analyzedByAI
    }

    public func items(of kind: ItemKind) -> [ChecklistItem] {
        items.filter { $0.kind == kind }
            .sorted { ($0.date ?? .distantFuture) < ($1.date ?? .distantFuture) }
    }

    public var doneCount: Int { items.filter(\.isDone).count }
    public var isComplete: Bool { !items.isEmpty && items.allSatisfy(\.isDone) }

    /// 아직 끝내지 않은 항목 중 가장 가까운 앞으로의 날짜.
    public func nextItem(after now: Date, calendar: Calendar) -> ChecklistItem? {
        items.filter { !$0.isDone && ($0.expiry(calendar: calendar) ?? .distantPast) > now }
            .min { ($0.date ?? .distantFuture) < ($1.date ?? .distantFuture) }
    }

    /// 공유 시트로 내보낼 글.
    public func shareText(calendar: Calendar) -> String {
        var lines = ["[\(category.title)] \(title)"]
        for kind in ItemKind.allCases {
            let group = items(of: kind)
            guard !group.isEmpty else { continue }
            lines.append("")
            lines.append("■ \(kind.title)")
            for item in group {
                let when = KoreanFormat.when(item, calendar: calendar).map { " (\($0))" } ?? ""
                lines.append("\(item.isDone ? "☑" : "☐") \(item.title)\(when)")
            }
        }
        return lines.joined(separator: "\n")
    }
}

/// 휴대폰 캘린더에서 읽어 온 일정. EventKit에 의존하지 않도록 값만 옮겨 담는다.
public struct ExternalEvent: Identifiable, Hashable, Sendable {
    public var id: String
    public var title: String
    public var start: Date
    public var end: Date
    public var isAllDay: Bool
    public var calendarName: String
    public var location: String?

    public init(id: String, title: String, start: Date, end: Date, isAllDay: Bool, calendarName: String, location: String? = nil) {
        self.id = id
        self.title = title
        self.start = start
        self.end = end
        self.isAllDay = isAllDay
        self.calendarName = calendarName
        self.location = location
    }

    public func occurs(on day: Date, calendar: Calendar) -> Bool {
        let dayStart = calendar.startOfDay(for: day)
        guard let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) else { return false }
        return start < dayEnd && (end > dayStart || start >= dayStart)
    }
}

/// 화면·알림·AI에서 함께 쓰는 한국어 날짜 표기.
public enum KoreanFormat {
    public static func gregorian(timeZone: TimeZone = .current) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "ko_KR")
        calendar.timeZone = timeZone
        return calendar
    }

    public static func day(_ date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.month, .day, .weekday], from: date)
        return "\(c.month!)월 \(c.day!)일(\(weekdaySymbols[c.weekday! - 1]))"
    }

    public static func time(_ date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        let hour = c.hour!, minute = c.minute!
        let prefix = hour < 12 ? "오전" : "오후"
        let shown = hour % 12 == 0 ? 12 : hour % 12
        return minute == 0 ? "\(prefix) \(shown)시" : "\(prefix) \(shown)시 \(minute)분"
    }

    public static func when(_ item: ChecklistItem, calendar: Calendar) -> String? {
        guard let date = item.date else { return nil }
        var text = day(date, calendar: calendar)
        if item.hasTime { text += " " + time(date, calendar: calendar) }
        if let end = item.endDate, end > date {
            if calendar.isDate(end, inSameDayAs: date) {
                if item.hasTime { text += "–" + time(end, calendar: calendar) }
            } else {
                text += " – " + day(end, calendar: calendar)
                if item.hasTime { text += " " + time(end, calendar: calendar) }
            }
        }
        return text
    }

    /// 오늘을 기준으로 한 D-day 표기.
    public static func dDay(_ date: Date, now: Date, calendar: Calendar) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
        return days == 0 ? "오늘" : days > 0 ? "D-\(days)" : "\(-days)일 지남"
    }

    static let weekdaySymbols = ["일", "월", "화", "수", "목", "금", "토"]
}
