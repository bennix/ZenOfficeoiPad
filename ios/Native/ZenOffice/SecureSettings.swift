import Foundation
import Security

enum SecureSettings {
    static let service = "com.genoffice.ipad.ai"
    static func read() -> [String: Any] {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: "providers", kSecReturnData as String: true]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data,
              let settings = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return AIModelDefaults.settings }
        return settings
    }
    static func write(_ settings: [String: Any]) throws {
        let data = try JSONSerialization.data(withJSONObject: settings)
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: "providers"]
        let attributes: [String: Any] = [kSecValueData as String: data, kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        var status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound { status = SecItemAdd(query.merging(attributes) { _, new in new } as CFDictionary, nil) }
        guard status == errSecSuccess else { throw BridgeError.message("无法安全保存 AI 设置：\(status)") }
    }
}
