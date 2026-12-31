import Foundation

public struct ToolCall: Codable, Equatable, Sendable {
    public struct Function: Codable, Equatable, Sendable {
        public var name: String
        public var arguments: String
    }

    public var id: String
    public var type: String = "function"
    public var function: Function

    public init(id: String, name: String, arguments: String) {
        self.id = id
        self.function = Function(name: name, arguments: arguments)
    }

    /// 모델이 보낸 인자. JSON이 깨졌으면 nil.
    public var arguments: JSONValue? {
        if function.arguments.trimmingCharacters(in: .whitespaces).isEmpty { return .object([:]) }
        return try? JSONDecoder().decode(JSONValue.self, from: Data(function.arguments.utf8))
    }
}

public struct ChatMessage: Codable, Equatable, Sendable {
    public var role: String
    public var content: String?
    public var toolCalls: [ToolCall]?
    public var toolCallID: String?
    /// 추론 모델이 도구 호출 사이에 이어 써야 하는 값. 받은 그대로 돌려보낸다.
    public var reasoningDetails: JSONValue?

    enum CodingKeys: String, CodingKey {
        case role, content
        case toolCalls = "tool_calls"
        case toolCallID = "tool_call_id"
        case reasoningDetails = "reasoning_details"
    }

    public init(role: String, content: String?, toolCalls: [ToolCall]? = nil, toolCallID: String? = nil) {
        self.role = role
        self.content = content
        self.toolCalls = toolCalls
        self.toolCallID = toolCallID
    }

    public static func system(_ text: String) -> Self { .init(role: "system", content: text) }
    public static func user(_ text: String) -> Self { .init(role: "user", content: text) }
    public static func tool(_ id: String, _ text: String) -> Self { .init(role: "tool", content: text, toolCallID: id) }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(role, forKey: .role)
        try c.encode(content, forKey: .content)
        try c.encodeIfPresent(toolCalls, forKey: .toolCalls)
        try c.encodeIfPresent(toolCallID, forKey: .toolCallID)
        try c.encodeIfPresent(reasoningDetails, forKey: .reasoningDetails)
    }
}

public struct OpenRouterModel: Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    /// 100만 토큰당 달러. 자동 선택처럼 값이 정해지지 않은 모델은 nil.
    public var inputPrice: Double?
    public var outputPrice: Double?

    public init(id: String, name: String, inputPrice: Double?, outputPrice: Double?) {
        self.id = id
        self.name = name
        self.inputPrice = inputPrice
        self.outputPrice = outputPrice
    }
}

public struct OpenRouterKeyInfo: Equatable, Sendable {
    public var usage: Double
    public var limitRemaining: Double?
}

public enum OpenRouterError: Error, Equatable, LocalizedError {
    case missingKey
    case invalidKey
    case insufficientCredits
    case forbidden(String)
    case rateLimited
    case timedOut
    case unavailable
    case truncated
    case badResponse
    case server(Int, String)

    public var errorDescription: String? {
        switch self {
        case .missingKey: "OpenRouter API 키가 없어요. 설정에서 키를 등록해 주세요."
        case .invalidKey: "OpenRouter API 키가 맞지 않거나 만료됐어요. 설정에서 다시 확인해 주세요."
        case .insufficientCredits: "OpenRouter 크레딧이 부족해요. openrouter.ai에서 잔액이나 키 한도를 확인해 주세요."
        case .forbidden(let message): "OpenRouter가 요청을 거절했어요. (\(message))"
        case .rateLimited: "요청이 몰려 잠시 막혔어요. 조금 뒤에 다시 시도해 주세요."
        case .timedOut: "AI 응답이 늦어 중단했어요. 다시 시도해 주세요."
        case .unavailable: "지금 이 모델을 쓸 수 없어요. 잠시 뒤 다시 시도하거나 설정에서 다른 모델을 골라 주세요."
        case .truncated: "AI 답변이 중간에 끊겼어요. 다시 시도하거나 다른 모델을 골라 주세요."
        case .badResponse: "AI 응답을 읽지 못했어요. 다시 시도해 주세요."
        case .server(let code, let message): "OpenRouter 오류 \(code): \(message)"
        }
    }
}

/// OpenRouter Chat Completions 호출. 키는 요청 직전에만 읽고 어디에도 기록하지 않는다.
public struct OpenRouterClient: Sendable {
    public typealias Transport = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

    static let base = URL(string: "https://openrouter.ai/api/v1/")!

    let apiKey: @Sendable () -> String?
    let transport: Transport
    let sleep: @Sendable (Double) async throws -> Void

    public init(
        apiKey: @escaping @Sendable () -> String?,
        transport: @escaping Transport = OpenRouterClient.urlSessionTransport,
        sleep: @escaping @Sendable (Double) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }
    ) {
        self.apiKey = apiKey
        self.transport = transport
        self.sleep = sleep
    }

    public static let urlSessionTransport: Transport = { request in
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw OpenRouterError.badResponse }
            return (data, http)
        } catch let error as URLError where error.code == .timedOut {
            throw OpenRouterError.timedOut
        }
    }

    // MARK: - 대화

    private struct ChatBody: Encodable {
        struct Provider: Encodable {
            // 요청한 기능을 모두 지원하고, 입력을 학습용으로 모으지 않는 제공사만 쓴다.
            var require_parameters = true
            var data_collection = "deny"
        }

        var model: String
        var messages: [ChatMessage]
        var tools: JSONValue?
        var response_format: JSONValue?
        var max_tokens: Int
        var provider = Provider()
    }

    private struct ChatResponse: Decodable {
        struct Choice: Decodable {
            var message: ChatMessage?
            var finish_reason: String?
            var error: APIError?
        }

        var choices: [Choice]?
        var error: APIError?
    }

    private struct APIError: Decodable {
        var code: Int
        var message: String

        enum CodingKeys: String, CodingKey { case code, message }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            code = (try? c.decode(Int.self, forKey: .code)) ?? 500
            message = (try? c.decode(String.self, forKey: .message)) ?? ""
        }
    }

    public func chat(
        model: String, messages: [ChatMessage], tools: JSONValue? = nil, responseFormat: JSONValue? = nil, maxTokens: Int = 6000
    ) async throws -> ChatMessage {
        let body = ChatBody(model: model, messages: messages, tools: tools, response_format: responseFormat, max_tokens: maxTokens)
        var request = try authorizedRequest("chat/completions")
        request.httpMethod = "POST"
        request.httpBody = try JSONEncoder().encode(body)

        let data = try await send(request)
        guard let response = try? JSONDecoder().decode(ChatResponse.self, from: data) else { throw OpenRouterError.badResponse }
        // 제공사가 처리 중 실패하면 HTTP 200 본문에 오류가 담겨 온다.
        if let error = response.error ?? response.choices?.first?.error { throw Self.error(code: error.code, message: error.message) }
        guard let choice = response.choices?.first, var message = choice.message else { throw OpenRouterError.badResponse }
        if choice.finish_reason == "length" { throw OpenRouterError.truncated }
        if choice.finish_reason == "error" { throw OpenRouterError.unavailable }
        if message.toolCalls?.isEmpty == true { message.toolCalls = nil }
        return message
    }

    // MARK: - 키와 모델

    public func keyInfo() async throws -> OpenRouterKeyInfo {
        struct Body: Decodable {
            struct Info: Decodable {
                var usage: Double?
                var limit_remaining: Double?
            }
            var data: Info
        }
        let data = try await send(authorizedRequest("key"))
        guard let body = try? JSONDecoder().decode(Body.self, from: data) else { throw OpenRouterError.badResponse }
        return OpenRouterKeyInfo(usage: body.data.usage ?? 0, limitRemaining: body.data.limit_remaining)
    }

    /// 이 앱에 필요한 도구 호출과 구조화 출력을 모두 지원하는 모델만 돌려준다.
    public func models() async throws -> [OpenRouterModel] {
        struct Body: Decodable {
            struct Model: Decodable {
                struct Pricing: Decodable {
                    var prompt: String?
                    var completion: String?
                }
                var id: String
                var name: String
                var supported_parameters: [String]?
                var pricing: Pricing?
            }
            var data: [Model]
        }
        let data = try await send(URLRequest(url: Self.base.appending(path: "models"), timeoutInterval: 30))
        guard let body = try? JSONDecoder().decode(Body.self, from: data) else { throw OpenRouterError.badResponse }
        func price(_ text: String?) -> Double? {
            text.flatMap(Double.init).flatMap { $0 >= 0 ? $0 * 1_000_000 : nil }
        }
        return body.data
            .filter { model in
                let supported = Set(model.supported_parameters ?? [])
                return supported.isSuperset(of: ["tools", "structured_outputs"]) && !model.id.hasSuffix(":batch")
            }
            .map { OpenRouterModel(id: $0.id, name: $0.name, inputPrice: price($0.pricing?.prompt), outputPrice: price($0.pricing?.completion)) }
    }

    // MARK: - 전송

    private func authorizedRequest(_ path: String) throws -> URLRequest {
        guard let key = apiKey()?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty else { throw OpenRouterError.missingKey }
        var request = URLRequest(url: Self.base.appending(path: path), timeoutInterval: 90)
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        return request
    }

    private func send(_ request: URLRequest) async throws -> Data {
        var attempt = 0
        while true {
            let (data, response) = try await transport(request)
            if (200..<300).contains(response.statusCode) { return data }

            struct Failure: Decodable { var error: APIError }
            let message = (try? JSONDecoder().decode(Failure.self, from: data))?.error.message ?? ""
            let retryAfter = response.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init)
            let mayRetry = [408, 429, 502, 503].contains(response.statusCode)
                && response.value(forHTTPHeaderField: "X-Should-Retry") != "false"
            let wait = retryAfter ?? pow(2, Double(attempt))
            guard mayRetry, attempt < 2, wait <= 10 else { throw Self.error(code: response.statusCode, message: message) }
            attempt += 1
            try await sleep(wait)
        }
    }

    static func error(code: Int, message: String) -> OpenRouterError {
        switch code {
        case 401: .invalidKey
        case 402: .insufficientCredits
        case 403: .forbidden(message)
        case 408: .timedOut
        case 429: .rateLimited
        case 502, 503: .unavailable
        default: .server(code, message)
        }
    }
}
