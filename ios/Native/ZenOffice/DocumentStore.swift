import Foundation
import CryptoKit

struct DocumentStore {
    let root: URL
    init(root: URL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]) {
        self.root = root.standardizedFileURL.resolvingSymlinksInPath()
    }
    func resolve(_ path: String) throws -> URL {
        let candidate = (path.hasPrefix("/") ? URL(fileURLWithPath: path) : root.appendingPathComponent(path)).standardizedFileURL
        var ancestor = candidate
        var missing: [String] = []
        while !FileManager.default.fileExists(atPath: ancestor.path), ancestor.path != "/" {
            missing.append(ancestor.lastPathComponent)
            ancestor.deleteLastPathComponent()
        }
        var url = ancestor.resolvingSymlinksInPath()
        for component in missing.reversed() { url.appendPathComponent(component) }
        url = url.standardizedFileURL.resolvingSymlinksInPath()
        guard url.path.hasPrefix(root.path + "/"), url != root else { throw BridgeError.message("文件超出应用文稿目录") }
        return url
    }
    func read(_ path: String) throws -> Data { try Data(contentsOf: resolve(path)) }
    func write(_ path: String, data: Data) throws -> URL {
        let url = try resolve(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        return url
    }
    func unique(_ name: String) -> URL {
        let allowed = name.replacingOccurrences(of: "[/:\\\\:*?\"<>|\\x00-\\x1f]", with: "_", options: .regularExpression)
        let base = String(allowed.prefix(160)).trimmingCharacters(in: .whitespacesAndNewlines)
        let url = root.appendingPathComponent(base.isEmpty ? "未命名" : base)
        var next = url; var index = 1
        while FileManager.default.fileExists(atPath: next.path) {
            next = root.appendingPathComponent(url.deletingPathExtension().lastPathComponent + "-\(index)." + url.pathExtension); index += 1
        }
        return next
    }
    func importFile(_ url: URL) throws -> URL {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let destination = unique(url.lastPathComponent)
        var coordinationError: NSError?
        var result: Result<Data, Error>?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { coordinated in
            result = Result { try Data(contentsOf: coordinated) }
        }
        if let error = coordinationError { throw error }
        guard let result else { throw BridgeError.message("无法读取所选文件") }
        return try write(destination.path, data: result.get())
    }
    func openResult(_ path: String) throws -> [String: Any] {
        let url = try resolve(path), data = try read(path)
        return ["path": url.path, "name": url.lastPathComponent, "data": ["__bytes": data.base64EncodedString()], "hash": SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()]
    }
}

enum BridgeError: LocalizedError {
    case message(String)
    var errorDescription: String? { if case let .message(value) = self { return value }; return nil }
}
