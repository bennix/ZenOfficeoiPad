import UIKit
import QuickLook
import WebKit
import UniformTypeIdentifiers

@MainActor
final class EditorSession {
    let id = UUID().uuidString
    let module: String
    var path: String?
    var dirty = false
    var pending = true
    let webView: WKWebView
    var bridge: NativeBridge!
    init(module: String, path: String?, root: URL) {
        self.module = module; self.path = path
        let config = WKWebViewConfiguration()
        config.setURLSchemeHandler(AssetHandler(root: root), forURLScheme: "zenoffice")
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        config.allowsInlineMediaPlayback = true
        let preload = (try? String(contentsOf: root.appendingPathComponent("bridge/\(module).js"), encoding: .utf8)) ?? ""
        config.userContentController.addUserScript(WKUserScript(source: preload, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        if module == "pdf", let engine = try? String(contentsOf: root.appendingPathComponent("pdf-engine/engine.js"), encoding: .utf8) {
            config.userContentController.addUserScript(WKUserScript(source: engine, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        webView = WKWebView(frame: .zero, configuration: config)
        webView.isInspectable = _isDebugAssertConfiguration()
        if module == "slides" {
            let flag = webView.isInspectable ? "true" : "false"
            config.userContentController.addUserScript(WKUserScript(source: "window.zenPptInspectable = " + flag, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.accessibilityIdentifier = "editor-\(module)"
    }
    func event(_ channel: String, _ args: [Any] = []) {
        guard let data = try? JSONSerialization.data(withJSONObject: ["channel": channel, "args": args]), let json = String(data: data, encoding: .utf8) else { return }
        webView.evaluateJavaScript("window.__iosEvent?.(\(json))", completionHandler: nil)
    }
}

@MainActor
final class WorkspaceController: UIViewController, UIDocumentPickerDelegate, WKNavigationDelegate, WKUIDelegate {
    let store = DocumentStore()
    var sessions: [EditorSession] = []
    var active: EditorSession? { didSet { displayActive() } }
    var waitingSessions = Set<String>()
    func updateIdleTimer() { UIApplication.shared.isIdleTimerDisabled = !waitingSessions.isEmpty && view.window?.windowScene?.activationState == .foregroundActive }
    let editorContainer = UIView()
    let tabs = UISegmentedControl(items: [])
    private lazy var create = button("新建", action: #selector(newDocument))
    let status = UILabel()
    var pickerCompletion: (([URL]) -> Void)?
    let moduleTitles = ["docs": "Word", "sheets": "表格", "slides": "PPT", "pdf": "PDF", "markdown": "Markdown"]
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .landscape }
    override var shouldAutorotate: Bool { true }
    override func viewDidLoad() {
        super.viewDidLoad(); view.backgroundColor = .systemBackground
        view.addInteraction(UIDropInteraction(delegate: self))
        let title = UILabel(); title.text = "ZenOffice · iPad"; title.font = .boldSystemFont(ofSize: 18)
        create.accessibilityIdentifier = "new-document"
        let open = button("打开", action: #selector(openDocument)); open.accessibilityIdentifier = "open-document"
        let save = button("保存", action: #selector(saveDocument)); save.accessibilityIdentifier = "save-document"
        let share = button("共享", action: #selector(shareDocument)); share.accessibilityIdentifier = "share-document"
        let ai = button("AI 设置", action: #selector(aiSettings)); ai.accessibilityIdentifier = "ai-settings"
        let files = button("文件", action: #selector(showFiles)); files.accessibilityIdentifier = "show-files"
        let bar = UIStackView(arrangedSubviews: [title, UIView(), create, open, files, save, share, ai]); bar.spacing = 12; bar.alignment = .center
        tabs.addTarget(self, action: #selector(changeTab), for: .valueChanged)
        status.text = "仅 iPad 横屏 · 文件保存在本机 · AI 发送前由用户确认"; status.font = .systemFont(ofSize: 12); status.textColor = .secondaryLabel
        for v in [bar, tabs, editorContainer, status] { v.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(v) }
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: safe.topAnchor), bar.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 12), bar.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -12), bar.heightAnchor.constraint(equalToConstant: 48),
            tabs.topAnchor.constraint(equalTo: bar.bottomAnchor, constant: 4), tabs.leadingAnchor.constraint(equalTo: bar.leadingAnchor), tabs.trailingAnchor.constraint(equalTo: bar.trailingAnchor), tabs.heightAnchor.constraint(equalToConstant: 36),
            status.bottomAnchor.constraint(equalTo: safe.bottomAnchor), status.leadingAnchor.constraint(equalTo: bar.leadingAnchor), status.trailingAnchor.constraint(equalTo: bar.trailingAnchor), status.heightAnchor.constraint(equalToConstant: 24),
            editorContainer.topAnchor.constraint(equalTo: tabs.bottomAnchor, constant: 6), editorContainer.leadingAnchor.constraint(equalTo: safe.leadingAnchor), editorContainer.trailingAnchor.constraint(equalTo: safe.trailingAnchor), editorContainer.bottomAnchor.constraint(equalTo: status.topAnchor)
        ])
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--ui-testing") {
            _ = try? store.write("横屏导入测试.md", data: Data("# 导入内容验收\n\n拖入的文件应当可以在本机文稿列表中找到，并打开查看。".utf8))
        }
        #endif
        newSession("docs")
        #if DEBUG
        if ProcessInfo.processInfo.environment["ZENOFFICE_LIVE_AI_CHECK"] == "1", let session = active {
            Task { await LiveAIProbe.run(self, session: session) }
        }
        #endif
    }
    func button(_ title: String, action: Selector) -> UIButton {
        let b = UIButton(type: .system); b.setTitle(title, for: .normal); b.addTarget(self, action: action, for: .touchUpInside); b.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true; return b
    }
    func newSession(_ module: String, path: String? = nil) {
        guard module != "pdf" || path?.isEmpty == false else { return }
        guard let root = Bundle.main.url(forResource: "dist", withExtension: nil) else { error("找不到离线编辑器资源，请先执行 web 构建"); return }
        let session = EditorSession(module: module, path: path, root: root)
        session.bridge = NativeBridge(host: self, session: session)
        session.webView.configuration.userContentController.add(session.bridge, name: "zenoffice")
        session.webView.navigationDelegate = self; session.webView.uiDelegate = self
        sessions.append(session); tabs.insertSegment(withTitle: path.map { URL(fileURLWithPath: $0).lastPathComponent } ?? moduleTitles[module] ?? module, at: sessions.count - 1, animated: false)
        let modulePath = "\(module)/index.html"
        active = session; session.webView.load(URLRequest(url: URL(string: "zenoffice://app/modules/\(modulePath)")!))
    }
    func displayActive() {
        create.isHidden = active?.module == "pdf"
        editorContainer.subviews.forEach { $0.removeFromSuperview() }
        guard let active else { return }; tabs.selectedSegmentIndex = sessions.firstIndex(where: { $0 === active }) ?? 0
        let web = active.webView; web.translatesAutoresizingMaskIntoConstraints = false; editorContainer.addSubview(web)
        NSLayoutConstraint.activate([web.topAnchor.constraint(equalTo: editorContainer.topAnchor), web.bottomAnchor.constraint(equalTo: editorContainer.bottomAnchor), web.leadingAnchor.constraint(equalTo: editorContainer.leadingAnchor), web.trailingAnchor.constraint(equalTo: editorContainer.trailingAnchor)])
    }
    @objc func changeTab() { if sessions.indices.contains(tabs.selectedSegmentIndex) { active = sessions[tabs.selectedSegmentIndex] } }
    @objc func newDocument() {
        let menu = UIAlertController(title: "新建文稿", message: nil, preferredStyle: .actionSheet)
        for module in ["docs", "sheets", "slides", "markdown"] {
            menu.addAction(UIAlertAction(title: moduleTitles[module], style: .default) { _ in self.newSession(module) })
        }
        menu.addAction(UIAlertAction(title: "取消", style: .cancel)); menu.popoverPresentationController?.sourceView = view; menu.popoverPresentationController?.sourceRect = CGRect(x: 160, y: 45, width: 1, height: 1); present(menu, animated: true)
    }
    @objc func openDocument() { pick([.data], multiple: true) { urls in urls.forEach { self.importDocument($0) } } }
    func importDocument(_ url: URL) {
        do {
            let file = try (try? store.resolve(url.path)) ?? store.importFile(url)
            openStoredDocument(file)
            status.text = "已导入：\(file.lastPathComponent) · 点击“文件”查看本机文稿"
        } catch { self.error(error.localizedDescription) }
    }
    func openStoredDocument(_ file: URL) {
        let modules = ["docx": "docs", "xlsx": "sheets", "csv": "sheets", "pptx": "slides",
                       "pdf": "pdf", "md": "markdown", "markdown": "markdown", "txt": "markdown"]
        if let module = modules[file.pathExtension.lowercased()] {
            newSession(module, path: file.path)
            return
        }
        guard QLPreviewController.canPreview(file as NSURL) else {
            error("已保存到文件列表，系统无法预览此格式")
            return
        }
        let controller = DocumentPreview(file)
        present(controller, animated: true)
    }
    func pick(_ types: [UTType], multiple: Bool = false, completion: @escaping ([URL]) -> Void) {
        guard pickerCompletion == nil else { completion([]); return }
        pickerCompletion = completion
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true); picker.allowsMultipleSelection = multiple; picker.delegate = self; present(picker, animated: true)
    }
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { let callback = pickerCompletion; pickerCompletion = nil; callback?(urls) }
    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { let callback = pickerCompletion; pickerCompletion = nil; callback?([]) }
    @objc func saveDocument() {
        guard let active else { return }
        switch active.module {
        case "pdf": active.event("pdf:close-save-request")
        case "markdown": active.event("markdown:save-request", ["save"])
        case "slides": active.event("slides:menu", ["save"])
        case "sheets": active.event("menu:action", ["save"])
        default: active.event("menu:command", ["save"])
        }
    }
    @objc func shareDocument() {
        guard let active, let path = active.path else { error("请先保存文稿再共享"); return }
        if active.dirty { error("存在未保存修改，请先保存后再共享"); return }
        do { share(try store.resolve(path)) } catch { self.error(error.localizedDescription) }
    }
    func share(_ url: URL) {
        let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil); sheet.popoverPresentationController?.sourceView = view; sheet.popoverPresentationController?.sourceRect = CGRect(x: view.bounds.width - 100, y: 48, width: 1, height: 1); present(sheet, animated: true)
    }
    @objc func aiSettings() {
        let settings = AISettingsController(style: .insetGrouped)
        settings.saved = { [weak self] in self?.status.text = "AI 模型设置已安全保存" }
        let navigation = UINavigationController(rootViewController: settings); navigation.modalPresentationStyle = .formSheet
        present(navigation, animated: true)
    }

    func error(_ message: String) { status.text = message; let alert = UIAlertController(title: "ZenOffice", message: message, preferredStyle: .alert); alert.addAction(UIAlertAction(title: "好", style: .default)); if presentedViewController == nil { present(alert, animated: true) } }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard let session = sessions.first(where: { $0.webView === webView }), session.module == "slides" else { return }
        waitingSessions.remove(session.id)
        updateIdleTimer()
        session.pending = true
        session.dirty = false
        status.text = "PPT 编辑器已意外停止，正在重新打开最近保存的文稿。未保存的更改可能已丢失。"
        webView.load(URLRequest(url: URL(string: "zenoffice://app/modules/slides/index.html")!))
    }
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if action.request.url?.scheme == "zenoffice" || action.request.url?.absoluteString == "about:blank" { decisionHandler(.allow); return }
        decisionHandler(.cancel)
        if action.navigationType == .linkActivated, let url = action.request.url, ["https", "mailto"].contains(url.scheme ?? "") { UIApplication.shared.open(url) }
    }
    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let alert = UIAlertController(title: "ZenOffice", message: message, preferredStyle: .alert); alert.addAction(UIAlertAction(title: "好", style: .default) { _ in completionHandler() }); present(alert, animated: true)
    }
    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let alert = UIAlertController(title: "ZenOffice", message: message, preferredStyle: .alert); alert.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in completionHandler(false) }); alert.addAction(UIAlertAction(title: "确认", style: .default) { _ in completionHandler(true) }); present(alert, animated: true)
    }
}

private final class DocumentPreview: QLPreviewController, QLPreviewControllerDataSource {
    let file: NSURL
    init(_ url: URL) {
        file = url as NSURL
        super.init(nibName: nil, bundle: nil)
        dataSource = self
    }
    required init?(coder: NSCoder) { fatalError("Use init(_:)") }
    func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
    func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem { file }
}
