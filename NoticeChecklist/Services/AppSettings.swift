import Foundation
import NoticeCore
import Security

/// 사용자가 고른 설정. API 키는 여기 두지 않고 키체인에만 저장한다.
enum AppSettings {
    static let defaultModel = "~anthropic/claude-sonnet-latest"
    private static let defaults = UserDefaults.standard

    static var model: String {
        get { defaults.string(forKey: "model") ?? defaultModel }
        set { defaults.set(newValue, forKey: "model") }
    }

    /// 안내문과 일정이 외부 AI로 나간다는 설명에 동의했는지.
    static var aiConsent: Bool {
        get { defaults.bool(forKey: "aiConsent") }
        set { defaults.set(newValue, forKey: "aiConsent") }
    }

    static var briefing: Bool {
        get { defaults.object(forKey: "briefing") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "briefing") }
    }

    /// 새 일정을 넣을 캘린더.
    static var calendarID: String? {
        get { defaults.string(forKey: "calendarID") }
        set { defaults.set(newValue, forKey: "calendarID") }
    }

    static var isAIReady: Bool { aiConsent && APIKeyStore.shared.key != nil }
    static let client = OpenRouterClient(apiKey: { APIKeyStore.shared.key })
}

final class APIKeyStore: @unchecked Sendable {
    static let shared = APIKeyStore()

    private let lock = NSLock()
    /// 키체인을 쓸 수 없는 빌드(서명 없는 Mac 빌드)에서 앱이 켜져 있는 동안만 쓰는 키.
    private var sessionKey: String?

    private let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "openrouter",
        kSecAttrAccount as String: "api-key",
    ]

    var key: String? {
        lock.withLock {
            if let sessionKey { return sessionKey }
            var result: CFTypeRef?
            let status = SecItemCopyMatching(query.merging([kSecReturnData as String: true]) { $1 } as CFDictionary, &result)
            guard status == errSecSuccess, let data = result as? Data else { return nil }
            return String(data: data, encoding: .utf8)
        }
    }

    /// 키체인에 저장했으면 true, 이번 실행 동안만 기억하면 false.
    @discardableResult
    func save(_ key: String) -> Bool {
        lock.withLock {
            SecItemDelete(query as CFDictionary)
            let status = SecItemAdd(query.merging([
                kSecValueData as String: Data(key.utf8),
                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            ]) { $1 } as CFDictionary, nil)
            sessionKey = status == errSecSuccess ? nil : key
            return status == errSecSuccess
        }
    }

    func delete() {
        lock.withLock {
            SecItemDelete(query as CFDictionary)
            sessionKey = nil
        }
    }
}
