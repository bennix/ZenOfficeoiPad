import Foundation

@_silgen_name("ios_xlsx_request") private func workbookRequest(_ input: UnsafePointer<CChar>) -> UnsafeMutablePointer<CChar>?
@_silgen_name("ios_xlsx_free") private func workbookFree(_ input: UnsafeMutablePointer<CChar>)

@MainActor
enum WorkbookEngine {
    static func call(_ command: [String: Any], store: DocumentStore) throws -> Any {
        let allowed = Set(["open", "read_range", "read_formula_cells", "read_media", "close", "recalc_cells"])
        guard let name = command["command"] as? String, allowed.contains(name) else { throw BridgeError.message("不支持的表格引擎请求") }
        var request = command
        if let path = command["path"] as? String { request["path"] = try store.resolve(path).path }
        request["version"] = 1; request["requestId"] = UUID().uuidString
        let data = try JSONSerialization.data(withJSONObject: request), string = String(decoding: data, as: UTF8.self)
        let response = string.withCString { pointer -> String? in
            guard let result = workbookRequest(pointer) else { return nil }
            defer { workbookFree(result) }; return String(cString: result)
        }
        guard let response, let object = try JSONSerialization.jsonObject(with: Data(response.utf8)) as? [String: Any] else { throw BridgeError.message("表格引擎未返回有效结果") }
        guard object["ok"] as? Bool == true else { throw BridgeError.message((object["error"] as? [String: Any])?["message"] as? String ?? "表格引擎错误") }
        return object["result"] ?? NSNull()
    }
}
