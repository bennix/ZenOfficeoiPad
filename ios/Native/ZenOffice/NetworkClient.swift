import Foundation

final class NetworkClient: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    typealias Emit = @MainActor (String, [Any]) -> Void
    struct Pending {
        let id: String
        let continuation: CheckedContinuation<Any, Error>
        var headersSent = false
    }
    var pending: [Int: Pending] = [:]
    let lock = NSLock()
    let emit: Emit
    let configuration: URLSessionConfiguration
    lazy var session: URLSession = {
        configuration.waitsForConnectivity = true
        configuration.timeoutIntervalForRequest = 120
        configuration.timeoutIntervalForResource = 1800
        return URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }()
    init(configuration: URLSessionConfiguration = .ephemeral, emit: @escaping Emit) { self.configuration = configuration; self.emit = emit }
    func fetch(_ request: [String: Any]) async throws -> Any {
        guard let address = request["url"] as? String, let url = URL(string: address), url.scheme == "https", url.host != nil,
              url.user == nil, url.password == nil, let id = request["id"] as? String else { throw BridgeError.message("网络地址必须使用 HTTPS") }
        var req = URLRequest(url: url); req.httpMethod = request["method"] as? String ?? "GET"
        for (key, value) in request["headers"] as? [String: String] ?? [:] { req.setValue(value, forHTTPHeaderField: key) }
        if let body = request["body"] as? String { req.httpBody = Data(base64Encoded: body) }
        return try await withCheckedThrowingContinuation { continuation in
            let task = session.dataTask(with: req)
            lock.lock(); pending[task.taskIdentifier] = Pending(id: id, continuation: continuation); lock.unlock()
            task.resume()
        }
    }
    func cancel(_ id: String) {
        session.getAllTasks { tasks in
            self.lock.lock(); let ids = Set(self.pending.filter { $0.value.id == id }.map(\.key)); self.lock.unlock()
            tasks.filter { ids.contains($0.taskIdentifier) }.forEach { $0.cancel() }
        }
    }
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let response = response as? HTTPURLResponse else { completionHandler(.cancel); return }
        lock.lock(); var entry = pending[dataTask.taskIdentifier]; entry?.headersSent = true; if let entry { pending[dataTask.taskIdentifier] = entry }; lock.unlock()
        var headers: [String: String] = [:]; for (key, value) in response.allHeaderFields { headers[String(describing: key)] = String(describing: value) }
        entry?.continuation.resume(returning: ["status": response.statusCode, "headers": headers])
        completionHandler(.allow)
    }
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock(); let entry = pending[dataTask.taskIdentifier]; lock.unlock()
        guard let entry else { return }; Task { @MainActor in emit("native:network-data", [["id": entry.id, "base64": data.base64EncodedString()]]) }
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock(); let entry = pending.removeValue(forKey: task.taskIdentifier); lock.unlock()
        guard let entry else { return }
        if !entry.headersSent { entry.continuation.resume(throwing: error ?? BridgeError.message("未收到网络响应")) }
        Task { @MainActor in emit("native:network-end", [["id": entry.id, "error": error?.localizedDescription as Any? ?? NSNull()]]) }
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        // Never forward credentials to another host or downgrade HTTPS.
        guard request.url?.scheme == "https", request.url?.host == task.originalRequest?.url?.host else { completionHandler(nil); return }
        completionHandler(request)
    }
}
