import NoticeCore
import UIKit

/// AI 비서의 도구를 실제 캘린더·미리 알림·체크리스트에 연결한다. 바꾸는 일은 매번 사용자에게 확인받는다.
final class AssistantTools: AssistantToolbox {
    /// 확인 창을 띄워 사용자가 허락하면 true.
    private let confirm: @MainActor @Sendable (_ title: String, _ message: String) async -> Bool

    init(confirm: @escaping @MainActor @Sendable (String, String) async -> Bool) {
        self.confirm = confirm
    }

    func run(_ name: AssistantTool, arguments: JSONValue) async -> String {
        do { return try await perform(name, arguments) } catch { return "오류: \(error.localizedDescription)" }
    }

    @MainActor
    private func perform(_ tool: AssistantTool, _ arguments: JSONValue) async throws -> String {
        let service = CalendarService.shared
        let calendar = service.calendar
        func parse(_ key: String, time: String? = nil) -> (date: Date, hasTime: Bool)? {
            arguments[key]?.text.flatMap { AssistantDate.parse(day: $0, time: time.flatMap { arguments[$0]?.text }, calendar) }
        }

        switch tool {
        case .getSchedule:
            guard let start = parse("start_date")?.date, let last = parse("end_date")?.date, start <= last else { return "오류: 날짜 범위가 잘못됐습니다." }
            if !service.canReadEvents { try? await service.requestCalendarAccess() }
            let days = min(calendar.dateComponents([.day], from: start, to: last).day ?? 0, 90)
            let end = calendar.date(byAdding: .day, value: days + 1, to: start)!
            let agenda = service.agenda(from: start, to: end)
            var lines: [String] = service.canReadEvents ? [] : ["주의: 캘린더 접근 권한이 없어 안내문 일정만 보입니다."]
            for offset in 0...days {
                let day = calendar.date(byAdding: .day, value: offset, to: start)!
                for entry in agenda.entries(on: day) { lines.append("\(AssistantDate.day(day, calendar)) " + describe(entry, agenda)) }
            }
            return lines.isEmpty ? "이 기간에는 일정이 없습니다." : lines.prefix(200).joined(separator: "\n")

        case .getChecklist:
            let includeDone = arguments["include_done"]?.flag ?? false
            let blocks = NoticeStore.shared.notices.compactMap { notice -> String? in
                let items = notice.items.filter { includeDone || !$0.isDone }
                guard !items.isEmpty else { return nil }
                return "[\(notice.category.title)] \(notice.title)\n" + items.map { item in
                    "- \(item.kind.title): \(item.title) / \(KoreanFormat.when(item, calendar: calendar) ?? "날짜 없음") / \(item.isDone ? "완료" : "미완료") / id=\(item.id.uuidString)"
                }.joined(separator: "\n")
            }
            return blocks.isEmpty ? "남은 항목이 없습니다." : blocks.prefix(40).joined(separator: "\n\n")

        case .createEvent, .createReminder:
            let isEvent = tool == .createEvent
            guard let title = arguments["title"]?.text, let start = parse("date", time: isEvent ? "start_time" : "time") else { return "오류: 제목이나 날짜가 잘못됐습니다." }
            var item = ChecklistItem(kind: isEvent ? .event : .deadline, title: title, date: start.date, hasTime: start.hasTime, location: arguments["location"]?.text)
            if isEvent, start.hasTime, let end = parse("date", time: "end_time"), end.hasTime, end.date > start.date { item.endDate = end.date }
            let when = KoreanFormat.when(item, calendar: calendar) ?? ""
            let place = item.location.map { "\n\($0)" } ?? ""
            guard await confirm(isEvent ? "캘린더에 추가할까요?" : "미리 알림에 추가할까요?", "\(title)\n\(when)\(place)") else { return "사용자가 취소함" }
            if isEvent { try await service.saveEvent(for: item, notice: nil) } else { try await service.saveReminder(for: item, notice: nil) }
            NotificationCenter.default.post(name: .scheduleDidChange, object: nil)
            return "추가했습니다: \(title), \(when)"

        case .completeItem:
            guard let id = arguments["item_id"]?.text.flatMap(UUID.init),
                  let notice = NoticeStore.shared.notices.first(where: { $0.items.contains { $0.id == id } }),
                  var item = notice.items.first(where: { $0.id == id }) else { return "오류: 항목을 찾지 못했습니다." }
            guard await confirm("완료로 표시할까요?", item.title) else { return "사용자가 취소함" }
            item.isDone = true
            NoticeStore.shared.update(itemID: id) { $0.isDone = true }
            try await service.push(item, notice: notice.title)
            return "완료로 표시했습니다: \(item.title)"
        }
    }

    @MainActor
    private func describe(_ entry: AgendaEntry, _ agenda: Agenda) -> String {
        switch entry {
        case .item(let item, _, let title):
            let clash = agenda.conflicts(with: item).map(\.title).joined(separator: ", ")
            return "[안내문 \(item.kind.title)] \(item.title) / \(KoreanFormat.when(item, calendar: agenda.calendar) ?? "") / \(title) / \(item.isDone ? "완료" : "미완료")" + (clash.isEmpty ? "" : " / 겹침: \(clash)")
        case .external(let event):
            let time = event.isAllDay ? "종일" : "\(KoreanFormat.time(event.start, calendar: agenda.calendar))–\(KoreanFormat.time(event.end, calendar: agenda.calendar))"
            return "[캘린더 \(event.calendarName)] \(event.title) / \(time)" + (event.location.map { " / \($0)" } ?? "")
        }
    }
}
