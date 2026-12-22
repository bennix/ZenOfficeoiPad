import Foundation
import CryptoKit

enum LocalMemory {
    // Bridge JSON can contain null, which cannot be stored as a property-list value.
    static func storeJSON(_ value: Any, key: String) throws {
        let data = try JSONSerialization.data(withJSONObject: value)
        UserDefaults.standard.set(data, forKey: key)
    }
    private static func storedValue(_ key: String) -> Any? {
        let value = UserDefaults.standard.object(forKey: key)
        guard let data = value as? Data else { return value }
        return try? JSONSerialization.jsonObject(with: data)
    }
    static var settings: [String: Any] { storedValue("knowledge.settings") as? [String: Any] ?? ["autoCapture": false, "useForReplies": true, "sameProjectBoost": true, "maxResults": 5] }
    static var memories: [[String: Any]] {
        get { UserDefaults.standard.array(forKey: "knowledge.memories") as? [[String: Any]] ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: "knowledge.memories") }
    }
    static func chatID(path: String?, temporary: String) -> String {
        // Blank decks send an empty path until the first save. Never share that history.
        guard let path, !path.isEmpty else { return temporary }
        return SHA256.hash(data: Data(path.utf8)).map { String(format: "%02x", $0) }.joined()
    }
    static func messages(_ id: String) -> [[String: Any]] { storedValue("chat.\(id)") as? [[String: Any]] ?? [] }
    static func append(_ request: [String: Any], path: String?) throws -> [String: Any] {
        let id = request["chatId"] as? String ?? "local", date = ISO8601DateFormatter().string(from: Date())
        var entries = messages(id), message = request
        message["seq"] = entries.count + 1; message["ts"] = date
        if let path { message["fileRef"] = path }
        entries.append(message); try storeJSON(entries, key: "chat.\(id)")
        if settings["autoCapture"] as? Bool == true, request["role"] as? String == "assistant", let answer = request["text"] as? String, !answer.isEmpty,
           let question = entries.dropLast().last(where: { $0["role"] as? String == "user" })?["text"] as? String {
            var memory: [String: Any] = ["id": UUID().uuidString, "createdAt": date, "updatedAt": date, "projectId": request["projectId"] as? String ?? "ipad-local", "chatId": id, "question": String(question.prefix(10000)), "answer": String(answer.prefix(30000)), "topics": [], "status": "active"]
            if let path { memory["sourceFile"] = path }
            var saved = memories; saved.append(memory); memories = Array(saved.suffix(1000))
        }
        return message
    }
    static func search(_ request: [String: Any]) -> [[String: Any]] {
        guard settings["useForReplies"] as? Bool == true else { return [] }
        let query = (request["query"] as? String ?? "").lowercased()
        let characters = Array(query.filter { !$0.isWhitespace && !$0.isPunctuation })
        var terms = Set(query.split(whereSeparator: \.isWhitespace).map(String.init))
        if characters.count > 1 { for index in 0..<min(100, characters.count - 1) { terms.insert(String(characters[index...index + 1])) } }
        let matches: [[String: Any]] = memories.compactMap { memory in
            guard memory["status"] as? String == "active" else { return nil }
            let text = ((memory["question"] as? String ?? "") + " " + (memory["answer"] as? String ?? "")).lowercased()
            let matched = terms.filter { !$0.isEmpty && text.contains($0) }
            guard !matched.isEmpty else { return nil }
            let boost = settings["sameProjectBoost"] as? Bool == true && memory["projectId"] as? String == request["projectId"] as? String ? 1.5 : 1.0
            return ["memory": memory, "score": Double(matched.count) * boost, "matchedTerms": Array(matched)]
        }
        return Array(matches.sorted { ($0["score"] as? Double ?? 0) > ($1["score"] as? Double ?? 0) }.prefix(max(1, min(12, settings["maxResults"] as? Int ?? 5))))
    }
}
