import Foundation
import Testing
@testable import NoticeCore

/// 정해 둔 응답을 차례로 돌려주고, 받은 요청을 기록한다.
final class StubServer: @unchecked Sendable {
    private let lock = NSLock()
    private var replies: [(Int, String, [String: String])]
    private(set) var requests: [URLRequest] = []

    init(_ replies: [(Int, String, [String: String])]) { self.replies = replies }

    convenience init(_ bodies: String...) { self.init(bodies.map { (200, $0, [:]) }) }

    func client(key: String? = "test-key") -> OpenRouterClient {
        OpenRouterClient(apiKey: { key }, transport: { request in
            self.lock.withLock {
                self.requests.append(request)
                let (status, body, headers) = self.replies.removeFirst()
                return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: headers)!)
            }
        }, sleep: { _ in })
    }

    func body(_ index: Int) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: requests[index].httpBody!)
    }
}

func reply(_ content: String, finish: String = "stop") -> String {
    let message = String(data: try! JSONEncoder().encode(ChatMessage(role: "assistant", content: content)), encoding: .utf8)!
    return #"{"choices":[{"finish_reason":"\#(finish)","message":\#(message)}]}"#
}

@Suite struct OpenRouterTests {
    @Test func sendsPrivateStrictRequest() async throws {
        let server = StubServer(reply("네"))
        _ = try await server.client().chat(model: "m", messages: [.user("안녕")])
        let request = server.requests[0]
        #expect(request.url?.absoluteString == "https://openrouter.ai/api/v1/chat/completions")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-key")
        let provider = try server.body(0)["provider"]
        #expect(provider?["data_collection"] == "deny")
        #expect(provider?["require_parameters"] == true)
    }

    @Test func needsKey() async {
        await #expect(throws: OpenRouterError.missingKey) { try await StubServer().client(key: " ").chat(model: "m", messages: []) }
    }

    @Test func mapsErrors() async {
        let error = #"{"error":{"code":402,"message":"no credits"}}"#
        await #expect(throws: OpenRouterError.insufficientCredits) { try await StubServer([(402, error, [:])]).client().chat(model: "m", messages: []) }
        await #expect(throws: OpenRouterError.unavailable) { try await StubServer(#"{"error":{"code":502,"message":"down"}}"#).client().chat(model: "m", messages: []) }
        await #expect(throws: OpenRouterError.truncated) { try await StubServer(reply("반쪽", finish: "length")).client().chat(model: "m", messages: []) }
    }

    @Test func retriesThenSucceeds() async throws {
        let server = StubServer([(429, "{}", ["Retry-After": "1"]), (200, reply("됐어요"), [:])])
        #expect(try await server.client().chat(model: "m", messages: []).content == "됐어요")
        #expect(server.requests.count == 2)
    }

    @Test func doesNotWaitForLongRateLimit() async {
        let server = StubServer([(429, "{}", ["Retry-After": "3600"])])
        await #expect(throws: OpenRouterError.rateLimited) { try await server.client().chat(model: "m", messages: []) }
        #expect(server.requests.count == 1)
    }

    @Test func listsOnlyUsableModels() async throws {
        let server = StubServer(#"{"data":[{"id":"a","name":"A","supported_parameters":["tools","structured_outputs"],"pricing":{"prompt":"0.000002","completion":"0.00001"}},{"id":"b","name":"B","supported_parameters":["tools"]},{"id":"a:batch","name":"A batch","supported_parameters":["tools","structured_outputs"]}]}"#)
        let models = try await server.client(key: nil).models()
        #expect(models.map(\.id) == ["a"])
        #expect(models.first?.inputPrice.map { ($0 * 100).rounded() } == 200)
    }
}

@Suite struct AnalyzerTests {
    @Test func parsesAndChecksSource() async throws {
        let json = #"""
        ```json
        {"title":"현장체험학습","category":"school","items":[
        {"kind":"deadline","title":"참가 신청서 제출","date":"2027-03-05","time":null,"end_date":null,"end_time":null,"location":null,"source":"참가 신청서를 3월 5일(금)까지"},
        {"kind":"event","title":"체험학습","date":"2027-03-12","time":"09:00","end_date":null,"end_time":"15:30","location":"국립과천과학관","source":"일시: 2027. 3. 12.(금) 09:00 ~ 15:30"},
        {"kind":"supply","title":"우산","date":null,"time":null,"end_date":null,"end_time":null,"location":null,"source":"우산을 꼭 챙기세요"},
        {"kind":"event","title":"설명회","date":"2027-02-30","time":null,"end_date":null,"end_time":null,"location":null,"source":"장소: 국립과천과학관"}]}
        ```
        """#
        let server = StubServer(reply(json))
        let notice = try await AINoticeAnalyzer(client: server.client(), calendar: seoul).analyze(Sample.school, model: "m", now: now)
        #expect(notice.analyzedByAI)
        #expect(notice.items.count == 4)
        #expect(notice.items[0].date == date(2027, 3, 5) && notice.items[0].warning == nil)
        #expect(notice.items[1].endDate == date(2027, 3, 12, 15, 30))
        #expect(notice.items[2].warning?.contains("원문") == true)
        #expect(notice.items[3].date == nil && notice.items[3].warning?.contains("날짜") == true)
        #expect(try server.body(0)["response_format"]?["json_schema"]?["strict"] == true)
    }

    @Test func rejectsProse() async {
        await #expect(throws: OpenRouterError.badResponse) {
            try await AINoticeAnalyzer(client: StubServer(reply("잘 모르겠어요")).client(), calendar: seoul).analyze("x", model: "m", now: now)
        }
    }
}

actor RecordingToolbox: AssistantToolbox {
    var calls: [(AssistantTool, JSONValue)] = []
    func run(_ name: AssistantTool, arguments: JSONValue) async -> String {
        calls.append((name, arguments))
        return "3월 5일(금) 참가 신청서 제출"
    }
}

@Suite struct AssistantTests {
    static let toolReply = #"{"choices":[{"finish_reason":"tool_calls","message":{"role":"assistant","content":null,"reasoning_details":[{"type":"x","data":"keep"}],"tool_calls":[{"id":"c1","type":"function","function":{"name":"get_schedule","arguments":"{\"start_date\":\"2027-03-02\",\"end_date\":\"2027-03-08\"}"}},{"id":"c2","type":"function","function":{"name":"unknown","arguments":"{}"}}]}}]}"#

    func messages(_ server: StubServer, _ index: Int) throws -> [JSONValue] {
        guard case .array(let messages) = try server.body(index)["messages"] else { return [] }
        return messages
    }

    @Test func readsScheduleBeforeAnswering() async throws {
        let server = StubServer(Self.toolReply, reply("금요일까지 신청서를 내세요."))
        let toolbox = RecordingToolbox()
        let assistant = ScheduleAssistant(client: server.client(), toolbox: toolbox, calendar: seoul, clock: { now })
        #expect(try await assistant.send("이번 주에 뭐 있어?", model: "m") == "금요일까지 신청서를 내세요.")

        let calls = await toolbox.calls
        #expect(calls.count == 1)
        #expect(calls.first?.0 == .getSchedule)
        let sent = try messages(server, 1)
        #expect(sent.map { $0["role"]?.text } == ["system", "user", "assistant", "tool", "tool"])
        try #require(sent.count == 5)
        #expect(sent[2]["reasoning_details"] != nil)
        #expect(sent[3]["tool_call_id"] == "c1")
        #expect(sent[4]["content"]?.text?.contains("없는 도구") == true)
        #expect(try server.body(1)["tools"] != nil)
    }

    @Test func failedTurnLeavesHistoryClean() async throws {
        let server = StubServer([(401, "{}", [:]), (200, reply("네"), [:])])
        let assistant = ScheduleAssistant(client: server.client(), toolbox: RecordingToolbox(), calendar: seoul, clock: { now })
        await #expect(throws: OpenRouterError.invalidKey) { try await assistant.send("첫 질문", model: "m") }
        _ = try await assistant.send("둘째 질문", model: "m")
        #expect(try messages(server, 1).count == 2)
    }

    @Test func trimKeepsWholeTurns() {
        let turn: [ChatMessage] = [.user("q"), .init(role: "assistant", content: nil, toolCalls: [.init(id: "1", name: "a", arguments: "{}")]), .tool("1", "r"), .init(role: "assistant", content: "a")]
        let trimmed = ScheduleAssistant.trim(Array(repeating: turn, count: 12).flatMap { $0 }, keepingTurns: 3)
        #expect(trimmed.count == 12)
        #expect(trimmed.first?.role == "user")
    }
}
