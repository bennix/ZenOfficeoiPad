import WebKit
import UniformTypeIdentifiers

final class AssetHandler: NSObject, WKURLSchemeHandler {
    let root: URL
    init(root: URL) { self.root = root.standardizedFileURL }
    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let requestURL = task.request.url else { return }
        let file = root.appendingPathComponent(requestURL.path).standardizedFileURL.resolvingSymlinksInPath()
        guard file.path.hasPrefix(root.path + "/"), requestURL.host == "app" else {
            task.didFailWithError(BridgeError.message("资源地址无效")); return
        }
        do {
            let data = try Data(contentsOf: file)
            let mime: String
            switch file.pathExtension {
            case "js", "mjs": mime = "application/javascript"
            case "wasm": mime = "application/wasm"
            case "css": mime = "text/css"
            default: mime = UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
            }
            let response = HTTPURLResponse(url: requestURL, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": mime, "Content-Length": "\(data.count)", "Access-Control-Allow-Origin": "zenoffice://app"])!
            task.didReceive(response); task.didReceive(data); task.didFinish()
        } catch { task.didFailWithError(error) }
    }
    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
}
