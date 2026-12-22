import UIKit
import WebKit
import UniformTypeIdentifiers
import PDFKit

@MainActor
final class NativeBridge: NSObject, WKScriptMessageHandler {
    weak var host: WorkspaceController?
    weak var session: EditorSession?
    #if DEBUG
    var testAiSettings: [String: Any]?
    #endif
    lazy var network = NetworkClient { [weak self] channel, args in self?.session?.event(channel, args) }
    init(host: WorkspaceController, session: EditorSession) { self.host = host; self.session = session }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.request.url?.scheme == "zenoffice", message.frameInfo.request.url?.host == "app",
              let body = message.body as? [String: Any], let id = body["id"] as? String, let channel = body["channel"] as? String else { return }
        let args = body["args"] as? [Any] ?? []
        Task { @MainActor in
            do { let value = try await handle(channel, args); reply(id, value: value) }
            catch { reply(id, error: error.localizedDescription) }
        }
    }
    func reply(_ id: String, value: Any = NSNull(), error: String? = nil) {
        let payload: [String: Any] = error.map { ["id": id, "error": $0] } ?? ["id": id, "value": value]
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.fragmentsAllowed]), let json = String(data: data, encoding: .utf8) else { return }
        session?.webView.evaluateJavaScript("window.__iosReply?.(\(json))", completionHandler: nil)
    }
    func bytes(_ value: Any?) throws -> Data {
        guard let dict = value as? [String: Any], let base64 = dict["__bytes"] as? String, let data = Data(base64Encoded: base64) else { throw BridgeError.message("文件数据无效") }
        return data
    }
    func pick(_ types: [UTType] = [.data]) async throws -> URL? {
        guard let host else { throw BridgeError.message("窗口已关闭") }
        let urls: [URL] = await withCheckedContinuation { continuation in host.pick(types) { continuation.resume(returning: $0) } }
        return try urls.first.map { try host.store.importFile($0) }
    }
    func saved(_ url: URL) -> [String: Any] {
        session?.path = url.path; session?.dirty = false
        if let host, let session, let index = host.sessions.firstIndex(where: { $0 === session }) { host.tabs.setTitle(url.lastPathComponent, forSegmentAt: index) }
        return ["ok": true, "path": url.path]
    }
    func handle(_ channel: String, _ args: [Any]) async throws -> Any {
        guard let host, let session else { throw BridgeError.message("窗口已关闭") }
        let store = host.store
        func string(_ index: Int) -> String { args.indices.contains(index) ? args[index] as? String ?? "" : "" }
        func dict(_ index: Int = 0) -> [String: Any] { args.indices.contains(index) ? args[index] as? [String: Any] ?? [:] : [:] }
        switch channel {
        case "native:ai-waiting":
            if args.first as? Bool == true { host.waitingSessions.insert(session.id) }
            else { host.waitingSessions.remove(session.id) }
            host.updateIdleTimer()
            return NSNull()
        case "native:workbook": return try WorkbookEngine.call(dict(), store: store)
        case "native:gorden-list":
            // Personal template libraries are copied into Files / ZenOffice / GordenPPT.
            let directory = try store.resolve("GordenPPT")
            let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
            var templates: [[String: Any]] = []
            for slug in names.sorted() where slug.range(of: "^[a-z0-9][a-z0-9-]*$", options: .regularExpression) != nil {
                let folder = "GordenPPT/" + slug + "/"
                guard let data = try? store.read(folder + "detail.json"),
                      let detail = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let name = detail["name"] as? String, let count = detail["slide_count"] as? Int,
                      let file = try? store.resolve(folder + "template.pptx"),
                      let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size >= 1024,
                      let preview = try? store.resolve(folder + "preview.png"),
                      FileManager.default.fileExists(atPath: preview.path) else { continue }
                templates.append(["slug": slug, "name": name, "count": count])
            }
            return templates
        case "native:gorden-pick":
            return try await pick([UTType(filenameExtension: "pptx") ?? .data])?.path as Any? ?? NSNull()
        case "app:get-language": return UserDefaults.standard.string(forKey: "ui.language") ?? "zh"
        case "app:get-theme": return UserDefaults.standard.string(forKey: "ui.theme") ?? "system"
        case "ai:get-settings":
            #if DEBUG
            if let testAiSettings { return testAiSettings }
            #endif
            return SecureSettings.read()
        case "ai:set-settings": try SecureSettings.write(dict()); return NSNull()
        case "native:fetch": return try await network.fetch(dict())
        case "native:fetch-cancel": network.cancel(string(0)); return NSNull()
        case "native:pending-path":
            guard session.pending else { return NSNull() }; session.pending = false; return session.path as Any? ?? NSNull()
        case "docs:consume-pending-open":
            guard session.pending else { return NSNull() }; session.pending = false
            return try session.path.map { try store.openResult($0) } ?? NSNull()
        case "docs:consume-new-blank": return NSNull()
        case "markdown:consume-pending", "pdf:consume-pending":
            guard session.pending else { return NSNull() }; session.pending = false; return session.path as Any? ?? NSNull()
        case "docs:open", "native:pick-document":
            guard let url = try await pick() else { return NSNull() }
            if channel == "docs:open" { session.path = url.path; return try store.openResult(url.path) }
            return url.path
        case "docs:open-path": session.path = string(0); return try store.openResult(string(0))
        case "native:read-bytes", "pdf:read-file": return ["__bytes": try store.read(string(0)).base64EncodedString()]
        case "markdown:read-file": return String(decoding: try store.read(string(0)), as: UTF8.self)
        case "markdown:read-bibliography":
            guard let path = session.path else { return "" }; return (try? String(contentsOf: store.resolve(URL(fileURLWithPath: path).deletingPathExtension().path + ".bib"), encoding: .utf8)) ?? ""
        case "docs:save", "docs:save-as", "docs:save-new", "docs:write-recovery":
            let data = try bytes(args.count > 1 ? args[1] : nil)
            let url: URL
            if channel == "docs:save" && !string(0).isEmpty { url = try store.write(string(0), data: data) }
            else if channel == "docs:write-recovery" { url = try store.write(".recovery/\(session.id).docx", data: data); return ["ok": true, "path": url.path] }
            else { let name = string(0).isEmpty ? "未命名.docx" : string(0); url = try store.write(store.unique(name.hasSuffix(".docx") ? name : name + ".docx").path, data: data) }
            var result = saved(url); result["hash"] = try store.openResult(url.path)["hash"]; return result
        case "native:pick-pdf":
            return try await pick([.pdf])?.path as Any? ?? NSNull()
        case "native:write-copy":
            let url = store.unique(URL(fileURLWithPath: string(0)).lastPathComponent)
            return try store.write(url.path, data: bytes(args.count > 1 ? args[1] : nil)).path
        case "native:write-bytes":
            let path = string(0).isEmpty ? store.unique(string(1)).path : string(0)
            let url = try store.write(path, data: bytes(args.count > 2 ? args[2] : nil)); return saved(url)
        case "markdown:save":
            let request = dict(); let text = request["text"] as? String ?? ""
            var path = session.path
            if path == nil || request["mode"] as? String == "saveAs" { let name = request["suggestedName"] as? String ?? "未命名"; path = store.unique(name.hasSuffix(".md") ? name : name + ".md").path }
            let url = try store.write(path!, data: Data(text.utf8))
            if let bibliography = request["bibText"] as? String { _ = try store.write(url.deletingPathExtension().path + ".bib", data: Data(bibliography.utf8)) }
            return saved(url)
        case "docs:save-bibliography": _ = try store.write(URL(fileURLWithPath: string(0)).deletingPathExtension().path + ".bib", data: Data(string(1).utf8)); return ["ok": true]
        case "native:write-export":
            let request = dict(); let name = request["name"] as? String ?? "导出.bin"
            let url = try store.write(store.unique(name).path, data: bytes(request["data"]))
            if let module = request["openModule"] as? String { host.newSession(module, path: url.path) }
            return ["ok": true, "path": url.path]
        case "markdown:export-docx":
            guard let data = Data(base64Encoded: dict()["base64"] as? String ?? "") else { throw BridgeError.message("DOCX 数据无效") }
            let name = dict()["suggestedName"] as? String ?? "导出"
            let url = try store.write(store.unique(name + ".docx").path, data: data)
            if dict()["mode"] as? String == "openInDocs" { host.newSession("docs", path: url.path) }
            return ["ok": true, "path": url.path]
        case "docs:export-markdown":
            let url = try store.write(store.unique(string(0) + ".md").path, data: Data(string(1).utf8)); host.newSession("markdown", path: url.path); return ["ok": true, "path": url.path]
        case "docs:dirty-changed", "docs:set-dirty", "markdown:dirty-changed", "pdf:dirty-changed", "workbook:pending-edits", "slides:dirty-changed": session.dirty = (args.first as? Bool) ?? true; return NSNull()
        case "docs:recent": return []
        case "tabs:open-files", "connect:list-targets": return host.sessions.map { ["id": $0.id, "title": $0.path.map { URL(fileURLWithPath: $0).lastPathComponent } ?? $0.module, "kind": $0.module, "path": $0.path as Any? ?? NSNull()] }
        case "connect:send":
            guard let target = host.sessions.first(where: { $0.id == string(0) }) else { throw BridgeError.message("目标文稿已关闭") }
            target.event("connect:receive", [dict(1)]); return ["ok": true]
        case "docs:pick-images":
            let urls: [URL] = await withCheckedContinuation { continuation in
                host.pick([.png,.jpeg,.gif], multiple:true) { continuation.resume(returning:$0) }
            }
            return try urls.map { url in
                let data = try Data(contentsOf:url)
                return ["base64":data.base64EncodedString(),"mime":UTType(filenameExtension:url.pathExtension)?.preferredMIMEType ?? "image/png","name":url.lastPathComponent]
            }
        case "docs:pick-image", "markdown:pick-image":
            guard let url = try await pick([.image]) else { return NSNull() }
            let data = try store.read(url.path); let mime = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "image/png"
            return ["base64": data.base64EncodedString(), "mime": mime, "name": url.lastPathComponent, "src": "data:\(mime);base64,\(data.base64EncodedString())"]
        case "files:pick", "pdf:files-pick":
            guard let url = try await pick() else { return ["accepted": [], "rejected": []] }
            return ["accepted": [try attachment(url)], "rejected": []]
        case "files:add-pasted-image", "pdf:files-add-pasted-image":
            let ext = ["png", "jpg", "jpeg", "webp"].contains(string(1)) ? string(1) : "png"
            let url = try store.write(store.unique("图片.\(ext)").path, data: bytes(args.first)); return ["accepted": [try attachment(url)], "rejected": []]
        case "files:read-image", "pdf:files-read-image":
            let url = try store.resolve(string(0)); return ["ok": true, "base64": try store.read(url.path).base64EncodedString(), "mime": UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "image/png"]
        case "files:read", "pdf:files-read":
            let url = try store.resolve(string(0)), text = String(decoding: try store.read(url.path), as: UTF8.self)
            let offset = max(0, args.count > 1 ? args[1] as? Int ?? 0 : 0), count = max(0, min(20000, args.count > 2 ? args[2] as? Int ?? 12000 : 12000))
            return ["ok": true, "text": String(text.dropFirst(offset).prefix(count)), "name": url.lastPathComponent, "totalChars": text.count, "offset": offset]
        case "project:resolveChat":
            return ["chatId": LocalMemory.chatID(path: dict()["filePath"] as? String, temporary: dict()["tempChatId"] as? String ?? "unsaved-" + session.id), "projectId": "ipad-local"]
        case "project:loadChat": return Array(LocalMemory.messages(dict()["chatId"] as? String ?? session.id).suffix(max(1, min(200, dict()["limit"] as? Int ?? 200))))
        case "project:appendChat": return try LocalMemory.append(dict(), path: session.path)
        case "project:rebindChat":
            let old = dict()["tempChatId"] as? String ?? "", next = LocalMemory.chatID(path: dict()["newFilePath"] as? String, temporary: dict()["newChatId"] as? String ?? old)
            if next != old { try LocalMemory.storeJSON(LocalMemory.messages(old) + LocalMemory.messages(next), key: "chat.\(next)") }
            return ["chatId": next, "projectId": "ipad-local"]
        case "knowledge:search": return LocalMemory.search(dict())
        case "knowledge:list": return LocalMemory.memories
        case "knowledge:getSettings": return LocalMemory.settings
        case "knowledge:setSettings": try LocalMemory.storeJSON(dict(), key: "knowledge.settings"); return LocalMemory.settings
        case "knowledge:clear": LocalMemory.memories = []; return ["ok": true]
        case "knowledge:delete": LocalMemory.memories = LocalMemory.memories.filter { $0["id"] as? String != string(0) }; return ["ok": true]
        case "app:open-external", "shell:open-external":
            guard let url = URL(string: string(0)), ["https", "mailto"].contains(url.scheme ?? "") else { throw BridgeError.message("链接无效") }; await UIApplication.shared.open(url); return NSNull()
        case "native:share": host.share(try store.resolve(string(0))); return NSNull()
        case "docs:capture-formula-image":
            let request = dict(); let config = WKSnapshotConfiguration(); config.rect = CGRect(x: request["x"] as? Double ?? 0, y: request["y"] as? Double ?? 0, width: request["width"] as? Double ?? 0, height: request["height"] as? Double ?? 0)
            guard config.rect.width > 0, config.rect.height > 0, config.rect.width <= 4096, config.rect.height <= 4096 else { throw BridgeError.message("公式截图范围无效") }
            let image = try await session.webView.takeSnapshot(configuration: config); guard let data = image.pngData() else { throw BridgeError.message("无法生成截图") }; return "data:image/png;base64," + data.base64EncodedString()
        case "docs:print", "markdown:print":
            let print = UIPrintInteractionController.shared
            print.printFormatter = channel == "markdown:print" ? UIMarkupTextPrintFormatter(markupText: dict()["html"] as? String ?? "") : session.webView.viewPrintFormatter()
            print.present(animated: true); return ["ok": true]
        case "docs:print-pdf-buffer", "docs:export-pdf", "markdown:export-pdf":
            let widthIndex = channel == "docs:export-pdf" ? 1 : 0
            let width = (args.indices.contains(widthIndex) ? args[widthIndex] as? Double : nil).map { $0 / 20 } ?? 595.28
            let height = (args.indices.contains(widthIndex + 1) ? args[widthIndex + 1] as? Double : nil).map { $0 / 20 } ?? 841.89
            let formatter: UIPrintFormatter = channel == "markdown:export-pdf" ? UIMarkupTextPrintFormatter(markupText: dict()["html"] as? String ?? "") : session.webView.viewPrintFormatter()
            let data = try PrintRenderer(width: width, height: height).pdf(formatter)
            if channel == "docs:print-pdf-buffer" { return ["ok": true, "base64": data.base64EncodedString()] }
            let name = channel == "markdown:export-pdf" ? dict()["suggestedName"] as? String ?? "导出" : string(0)
            let url = try store.write(store.unique(name + ".pdf").path, data: data); return ["ok": true, "path": url.path]
        case "docs:save-merged-pdf":
            let merged = PDFDocument()
            for value in args.count > 1 ? args[1] as? [String] ?? [] : [] {
                guard let bytes = Data(base64Encoded: value), let fragment = PDFDocument(data: bytes) else { throw BridgeError.message("PDF 分段数据无效") }
                for index in 0..<fragment.pageCount { if let page = fragment.page(at: index) { merged.insert(page, at: merged.pageCount) } }
            }
            guard merged.pageCount > 0, let data = merged.dataRepresentation() else { throw BridgeError.message("没有可合并的 PDF 页面") }
            let url = try store.write(store.unique(string(0) + ".pdf").path, data: data); return ["ok": true, "path": url.path]
        case "docs:teardown", "docs:mcp-result", "markdown:mcp-result", "markdown:save-request-ack", "markdown:close-save-result", "pdf:close-save-result": return NSNull()
        default: throw BridgeError.message("此平台能力尚未迁移：\(channel)。原文件未修改。")
        }
    }
    func attachment(_ url: URL) throws -> [String: Any] {
        ["path": url.path, "name": url.lastPathComponent, "ext": url.pathExtension.lowercased(), "sizeBytes": try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0]
    }
}
