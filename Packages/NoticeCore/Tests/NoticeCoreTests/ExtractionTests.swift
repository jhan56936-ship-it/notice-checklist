import Foundation
import Testing
@testable import NoticeCore

@Suite struct DateParserTests {
    let parser = KoreanDateParser(now: now, calendar: seoul)

    @Test(arguments: [
        ("2027년 3월 5일(금)", date(2027, 3, 5), false),
        ("2027. 3. 5.(금) 14:00", date(2027, 3, 5, 14), true),
        ("2027-03-05", date(2027, 3, 5), false),
        ("'27.3.5", date(2027, 3, 5), false),
        ("3.5(금) 오전 10시 30분", date(2027, 3, 5, 10, 30), true),
        ("3/5(금)까지", date(2027, 3, 5), false),
        ("3/15까지", date(2027, 3, 15), false),
        ("3월 5일 금요일 오후 2시 반", date(2027, 3, 5, 14, 30), true),
        ("3월 5일(금) 3시", date(2027, 3, 5, 15), true),
        ("3월 5일(금) 낮 12시", date(2027, 3, 5, 12), true),
        ("3월 5일(금) 24:00까지", date(2027, 3, 5, 23, 59), true),
    ])
    func reads(_ text: String, _ expected: Date, _ hasTime: Bool) throws {
        let match = try #require(parser.matches(in: text).first)
        #expect(match.start == expected)
        #expect(match.hasTime == hasTime)
        #expect(!match.weekdayMismatch)
    }

    @Test(arguments: [
        ("3월 5일(금) ~ 3월 7일(일)", date(2027, 3, 5), date(2027, 3, 7)),
        ("3월 5일 ~ 7일", date(2027, 3, 5), date(2027, 3, 7)),
        ("3. 5.(금) ~ 6.(토)", date(2027, 3, 5), date(2027, 3, 6)),
        ("3월 5일부터 3월 7일까지", date(2027, 3, 5), date(2027, 3, 7)),
        ("3월 5일(금) 09:00~15:30", date(2027, 3, 5, 9), date(2027, 3, 5, 15, 30)),
        ("3월 5일(금) 오전 11시 ~ 1시", date(2027, 3, 5, 11), date(2027, 3, 5, 13)),
        ("3월 5일(금) 오후 2시 ~ 4시", date(2027, 3, 5, 14), date(2027, 3, 5, 16)),
    ])
    func readsRanges(_ text: String, _ start: Date, _ end: Date) throws {
        let matches = parser.matches(in: text)
        #expect(matches.count == 1)
        #expect(matches.first?.start == start)
        #expect(matches.first?.end == end)
    }

    @Test func picksNearbyYear() {
        let yearEnd = KoreanDateParser(now: date(2026, 12, 31), calendar: seoul)
        #expect(yearEnd.matches(in: "1월 8일(금)").first?.start == date(2027, 1, 8))
        let january = KoreanDateParser(now: date(2027, 1, 4), calendar: seoul)
        #expect(january.matches(in: "12월 24일").first?.start == date(2026, 12, 24))
    }

    @Test func flagsWrongWeekday() {
        #expect(parser.matches(in: "3월 5일(목)").first?.weekdayMismatch == true)
    }

    @Test(arguments: ["전화 02-1234-5678", "13월 5일", "2월 30일", "101동 ~ 105동", "점수 1/2", "2시간 소요", "준비물: 실내화"])
    func ignoresNonDates(_ text: String) {
        #expect(parser.matches(in: text).isEmpty)
    }

    @Test func fallsBackToDataDetector() {
        #expect(parser.matches(in: "Meeting on March 5, 2027").first?.start == date(2027, 3, 5))
    }
}

@Suite struct ExtractorTests {
    let extractor = NoticeExtractor(now: now, calendar: seoul)

    func summary(_ notice: Notice, _ kind: ItemKind) -> [String] {
        notice.items(of: kind).map { item in
            [item.title, KoreanFormat.when(item, calendar: seoul)].compactMap { $0 }.joined(separator: " | ")
        }
    }

    @Test func school() {
        let notice = extractor.extract(from: Sample.school)
        #expect(notice.title == "3학년 현장체험학습 안내")
        #expect(notice.category == .school)
        #expect(summary(notice, .event) == ["3학년 현장체험학습 | 3월 12일(금) 오전 9시–오후 3시 30분"])
        #expect(notice.items(of: .event).first?.location == "국립과천과학관")
        #expect(summary(notice, .supply) == ["도시락", "물통", "돗자리", "필기도구(연필, 지우개)"])
        #expect(summary(notice, .deadline) == ["참가 신청서 제출 | 3월 5일(금)", "참가비 납부 | 3월 8일(월) 오후 5시"])
        #expect(notice.items.allSatisfy { $0.warning == nil })
    }

    @Test func apartment() {
        let notice = extractor.extract(from: Sample.apartment)
        #expect(notice.title == "승강기 정기점검 안내")
        #expect(notice.category == .apartment)
        #expect(summary(notice, .event) == ["승강기 정기점검 | 3월 9일(화) 오전 10시–오후 12시"])
        #expect(summary(notice, .deadline) == ["음식물 쓰레기 카드 신청 | 3월 15일(월)"])
        #expect(summary(notice, .supply).isEmpty)
    }

    @Test func hospital() {
        let notice = extractor.extract(from: Sample.hospital)
        #expect(notice.category == .hospital)
        #expect(summary(notice, .event) == ["건강검진 예약 | 3월 18일(목) 오후 2시 30분"])
        #expect(summary(notice, .supply) == ["신분증", "진료의뢰서"])
        #expect(summary(notice, .deadline).isEmpty)
    }

    @Test func bulletedSupplies() {
        let notice = extractor.extract(from: """
        운동회 안내
        가. 일시: 3월 10일(수)
        시간: 10:00~12:00
        나. 준비물
        - 체육복
        - 물통 및 간식
        다. 문의: 교무실
        - 전화 주세요
        """)
        #expect(summary(notice, .supply) == ["체육복", "물통", "간식"])
        #expect(summary(notice, .event) == ["운동회 | 3월 10일(수) 오전 10시–오후 12시"])
    }

    @Test func labelsWithoutColons() {
        let notice = extractor.extract(from: """
        학부모 공개수업 안내
        일시 3월 19일(금) 14:00
        장소 본관 3층 강당
        회신서를 3월 16일(화)까지 보내 주세요.
        대중교통을 이용해 주시고 실내화를 가져오시기 바랍니다.
        """)
        #expect(summary(notice, .event) == ["학부모 공개수업 | 3월 19일(금) 오후 2시"])
        #expect(notice.items(of: .event).first?.location == "본관 3층 강당")
        #expect(summary(notice, .deadline) == ["회신서 보내기 | 3월 16일(화)"])
        #expect(summary(notice, .supply) == ["실내화"])
    }

    @Test func resultAnnouncementIsNotADeadline() {
        let notice = extractor.extract(from: """
        방과후학교 수강 신청 안내
        가. 신청 기간: 2027. 3. 8.(월) 09:00 ~ 3. 10.(수) 17:00
        나. 추첨 결과 발표: 3. 12.(금)
        """)
        #expect(summary(notice, .deadline) == ["방과후학교 수강 신청 | 3월 10일(수) 오후 5시"])
        #expect(summary(notice, .event) == ["추첨 결과 발표 | 3월 12일(금)"])
    }

    @Test func keepsWordsEndingInGwa() {
        #expect(NoticeExtractor.splitSupplies("사과 2개, 신분증과 도장") == ["사과 2개", "신분증", "도장"])
    }

    @Test func emptyTextIsSafe() {
        #expect(extractor.extract(from: "").items.isEmpty)
        #expect(extractor.extract(from: "\n \n").title == "제목 없는 안내문")
    }

    @Test func layoutJoinsColumns() {
        let text = TextRecognizer.layout([
            .init(text: "3월 5일", box: CGRect(x: 0.5, y: 0.80, width: 0.2, height: 0.04)),
            .init(text: "아래 줄", box: CGRect(x: 0.1, y: 0.60, width: 0.2, height: 0.04)),
            .init(text: "일시", box: CGRect(x: 0.1, y: 0.805, width: 0.1, height: 0.04)),
        ])
        #expect(text == "일시 3월 5일\n아래 줄")
    }
}

@Suite struct AgendaTests {
    let notice = NoticeExtractor(now: now, calendar: seoul).extract(from: Sample.school)

    func event(_ id: String, _ start: Date, _ end: Date) -> ExternalEvent {
        ExternalEvent(id: id, title: "치과", start: start, end: end, isAllDay: false, calendarName: "개인")
    }

    @Test func findsConflictsButNotLinkedEvent() throws {
        var notice = notice
        let index = try #require(notice.items.firstIndex { $0.kind == .event })
        notice.items[index].calendarEventID = "linked"
        let agenda = Agenda(notices: [notice], events: [
            event("linked", date(2027, 3, 12, 9), date(2027, 3, 12, 15)),
            event("dentist", date(2027, 3, 12, 15), date(2027, 3, 12, 16)),
            event("later", date(2027, 3, 12, 15, 30), date(2027, 3, 12, 16)),
        ], calendar: seoul)
        #expect(agenda.conflicts(with: notice.items[index]).map(\.id) == ["dentist"])
        #expect(agenda.entries(on: date(2027, 3, 12)).count == 3)
    }

    @Test func separatesOverdueDeadlines() {
        let agenda = Agenda(notices: [notice], events: [], calendar: seoul)
        #expect(agenda.openDeadlines(now: now).upcoming.count == 2)
        #expect(agenda.openDeadlines(now: date(2027, 3, 5, 23)).overdue.isEmpty)
        #expect(agenda.openDeadlines(now: date(2027, 3, 6)).overdue.count == 1)
        #expect(agenda.openDeadlines(now: date(2027, 3, 8, 18)).overdue.count == 2)
    }

    @Test func plansNotifications() {
        let agenda = Agenda(notices: [notice], events: [event("a", date(2027, 3, 3, 10), date(2027, 3, 3, 11))], calendar: seoul)
        let plan = NotificationPlanner().plan(agenda: agenda, now: now)
        #expect(plan.first?.id == "briefing-2027-03-03")
        #expect(plan.first?.body == "오전 10시 치과")
        #expect(plan.contains { $0.title == "내일 마감: 참가 신청서 제출" && $0.fireDate == date(2027, 3, 4, 20) })
        #expect(plan.contains { $0.title == "내일: 3학년 현장체험학습" && $0.body.contains("준비물: 도시락, 물통") })
        #expect(plan.allSatisfy { $0.fireDate > now })
        #expect(plan == plan.sorted { $0.fireDate < $1.fireDate })
    }

    @Test func doneItemsStaySilent() {
        var notice = notice
        for index in notice.items.indices { notice.items[index].isDone = true }
        #expect(NotificationPlanner().plan(agenda: Agenda(notices: [notice], events: [], calendar: seoul), now: now).isEmpty)
    }
}
