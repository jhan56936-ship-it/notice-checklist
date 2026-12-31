import AppIntents
import NoticeCore

/// Siri와 단축어 앱에서 부르는 "오늘 챙길 일".
struct TodayBriefingIntent: AppIntent {
    static let title: LocalizedStringResource = "오늘 챙길 일 확인"
    static let description = IntentDescription("캘린더 일정과 안내문의 준비물·제출 기한을 함께 알려 줍니다.")

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let service = CalendarService.shared
        let start = service.calendar.startOfDay(for: Date())
        let agenda = service.agenda(from: start, to: service.calendar.date(byAdding: .day, value: 1, to: start)!)
        let text = agenda.briefing(for: start) ?? "오늘은 챙길 일이 없어요."
        return .result(value: text, dialog: "\(text)")
    }
}

/// 자연어로 묻는 일정 질문. 확인 창을 띄울 수 없으므로 조회만 한다.
struct AskScheduleIntent: AppIntent {
    static let title: LocalizedStringResource = "AI 비서에게 일정 묻기"
    static let description = IntentDescription("캘린더와 안내문을 확인해 답합니다. OpenRouter 키가 필요합니다.")

    @Parameter(title: "질문", requestValueDialog: "무엇이 궁금하세요?")
    var question: String

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        guard AppSettings.isAIReady else {
            let text = "앱의 설정에서 AI 기능을 먼저 켜 주세요."
            return .result(value: text, dialog: "\(text)")
        }
        let assistant = ScheduleAssistant(client: AppSettings.client, toolbox: AssistantTools { _, _ in false })
        let answer = try await assistant.send(question, model: AppSettings.model)
        return .result(value: answer, dialog: "\(answer)")
    }
}

struct NoticeShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: TodayBriefingIntent(), phrases: ["\(.applicationName)에서 오늘 챙길 일 알려줘", "\(.applicationName) 오늘 일정"], shortTitle: "오늘 챙길 일", systemImageName: "checklist")
        AppShortcut(intent: AskScheduleIntent(), phrases: ["\(.applicationName)에 일정 물어보기"], shortTitle: "일정 묻기", systemImageName: "sparkles")
    }
}
