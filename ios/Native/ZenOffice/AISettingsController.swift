import UIKit

enum AIModelDefaults {
    static let baseURL = "https://zenmux.ai/api/v1"
    static let textModels = ["google/gemini-4-neon", "openai/gpt-6.2-sol"]
    static let image = "openai/gpt-image-2.5-flare"
    static let judge = "microsoft/microsoft-decision-1.1"
    static let repair = "openai/gpt-6.2-sol"
    static var settings: [String: Any] { ["provider": "zenmux", "providers": ["zenmux": ["apiKey": "", "baseUrl": baseURL, "model": textModels[0], "models": textModels, "imageModel": image, "imageModels": [image], "jevModel": judge, "slideRepairModel": repair]]] }
}

@MainActor
final class AISettingsController: UITableViewController {
    private var probes: [Int: Task<Void, Never>] = [:]
    private let invite = UIButton(type: .system)
    let fields = (0..<7).map { _ in UITextField() }
    let labels = ["BaseURL", "文字模型", "生图模型", "判断模型", "PPT 修复模型", "API Key", "备选文字模型（逗号分隔）"]
    var settings = SecureSettings.read()
    var saved: (() -> Void)?
    override func viewDidLoad() {
        super.viewDidLoad(); title = "AI 模型与服务"; preferredContentSize = CGSize(width: 640, height: 540)
        tableView.keyboardDismissMode = .interactive
        navigationItem.leftBarButtonItem = UIBarButtonItem(title: "取消", style: .plain, target: self, action: #selector(close))
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "保存", style: .done, target: self, action: #selector(save))
        let provider = settings["provider"] as? String ?? "zenmux"
        let config = (settings["providers"] as? [String: [String: Any]])?[provider] ?? [:]
        let values = [config["baseUrl"] as? String ?? AIModelDefaults.baseURL, config["model"] as? String ?? AIModelDefaults.textModels[0], config["imageModel"] as? String ?? AIModelDefaults.image, config["jevModel"] as? String ?? AIModelDefaults.judge, config["slideRepairModel"] as? String ?? AIModelDefaults.repair, config["apiKey"] as? String ?? "", (config["models"] as? [String] ?? []).filter { $0 != (config["model"] as? String) }.joined(separator: ", ")]
        for (index, field) in fields.enumerated() {
            field.text = values[index]; field.autocapitalizationType = .none; field.autocorrectionType = .no
            field.font = .systemFont(ofSize: 15); field.clearButtonMode = .whileEditing; field.isSecureTextEntry = index == 5
            field.accessibilityIdentifier = "ai-setting-\(index)"
        }
        invite.setTitle("通过 ZenMux 邀请链接获取 API Key ↗", for: .normal)
        invite.contentHorizontalAlignment = .leading
        invite.accessibilityTraits.insert(.link)
        invite.addAction(UIAction { _ in
            if let url = URL(string: "https://zenmux.ai/invite/GBQMC5") {
                UIApplication.shared.open(url)
            }
        }, for: .touchUpInside)
        invite.isHidden = !keyIsEmpty
        fields[5].addTarget(self, action: #selector(keyChanged), for: .editingChanged)
        fields[0].keyboardType = .URL
        let choose = UIButton(type: .system); choose.accessibilityIdentifier = "ai-chat-model-picker"; choose.setImage(UIImage(systemName: "chevron.down.circle"), for: .normal); choose.frame = CGRect(x: 0, y: 0, width: 44, height: 44)
        let models = (config["models"] as? [String] ?? []).filter { !$0.isEmpty }
        choose.menu = UIMenu(children: models.map { model in UIAction(title: model) { _ in self.fields[1].text = model } }); choose.showsMenuAsPrimaryAction = true
        fields[1].rightView = choose; fields[1].rightViewMode = .always
    }
    private var keyIsEmpty: Bool {
        (fields[5].text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    @objc private func keyChanged() {
        guard invite.isHidden == keyIsEmpty else { return }
        invite.isHidden = !keyIsEmpty
        tableView.performBatchUpdates(nil)
    }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { fields.count }
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil); cell.selectionStyle = .none
        let label = UILabel(); label.text = labels[indexPath.row]; label.font = .preferredFont(forTextStyle: .caption1); label.textColor = .secondaryLabel
        let stack = UIStackView(arrangedSubviews: [label, fields[indexPath.row]]); stack.axis = .vertical; stack.spacing = 5; stack.translatesAutoresizingMaskIntoConstraints = false
        if indexPath.row == 5 { stack.addArrangedSubview(invite) }
        if indexPath.row > 0 {
            let row = indexPath.row
            let button = UIButton(type: .system)
            button.setTitle(row == 5 ? "测试 API Key" : row == 2 ? "测试生图（生成一张）" : "测试模型", for: .normal)
            button.contentHorizontalAlignment = .leading
            button.addAction(UIAction { [weak self, weak button] _ in
                guard let self, let button else { return }
                if let probe = self.probes[row] { probe.cancel(); return }
                self.probes[row] = Task {
                    await self.test(row, button: button)
                    self.probes.removeValue(forKey: row)
                }
            }, for: .touchUpInside)
            stack.addArrangedSubview(button)
        }
        cell.contentView.addSubview(stack)
        NSLayoutConstraint.activate([stack.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor, constant: 16), stack.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor, constant: -16), stack.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: 10), stack.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -10), fields[indexPath.row].heightAnchor.constraint(greaterThanOrEqualToConstant: 32)])
        return cell
    }
    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? { "清空模型名称后轻点保存。判断、生图或 PPT 修复留空时，生成会跳过对应步骤。" }
    @objc func close() { dismiss(animated: true) }
    @objc func save() {
        guard let url = URL(string: fields[0].text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""), url.scheme == "https", url.host != nil, url.user == nil, url.password == nil else { showError("BaseURL 必须是有效 HTTPS 地址"); return }
        let provider = url.host == "zenmux.ai" ? "zenmux" : "custom"
        var providers = settings["providers"] as? [String: [String: Any]] ?? [:], config = providers[provider] ?? [:]
        let names = fields.map { $0.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
        config["baseUrl"] = url.absoluteString
        for (index, key) in ["model", "imageModel", "jevModel", "slideRepairModel"].enumerated() {
            config[key] = names[index + 1]
        }
        config["apiKey"] = names[5]
        let alternatives = names[6].components(separatedBy: CharacterSet(charactersIn: ",，")).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        config["models"] = (NSOrderedSet(array: ([names[1]] + alternatives).filter { !$0.isEmpty }).array as? [String]) ?? []
        config["imageModels"] = names[2].isEmpty ? [] : [names[2]]
        providers[provider] = config
        do { try SecureSettings.write(["provider": provider, "providers": providers]); dismiss(animated: true) { self.saved?() } } catch { showError(error.localizedDescription) }
    }
    private func test(_ row: Int, button: UIButton) async {
        let values = fields.map { ($0.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        guard !values[5].isEmpty else { showError("请先填写 API Key"); return }
        guard let base = URL(string: values[0]), base.scheme == "https", base.host != nil, base.user == nil, base.password == nil else { showError("请填写有效的 HTTPS 地址"); return }
        let models = row == 6 ? values[6].components(separatedBy: CharacterSet(charactersIn: ",，")).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty } : [row == 5 ? values[1] : values[row]]
        guard !models.isEmpty, !models.contains("") else {
            showError(row == 5 ? "请填写一个可用的文字模型，以便发送鉴权测试请求。" : "该模型留空，已跳过测试。")
            return
        }
        let label = button.title(for: .normal)
        let start = Date()
        button.setTitle("等待响应 · 0 秒 · 停止测试", for: .normal)
        let ticker = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if Task.isCancelled { return }
                button.setTitle("等待响应 · " + String(Int(Date().timeIntervalSince(start))) + " 秒 · 停止测试", for: .normal)
            }
        }
        defer { ticker.cancel(); button.setTitle(label, for: .normal) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.waitsForConnectivity = true
        configuration.timeoutIntervalForRequest = 120
        configuration.timeoutIntervalForResource = 300
        let session = URLSession(configuration: configuration, delegate: ProbeRedirectPolicy(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        var results: [String] = []
        for model in models {
            if Task.isCancelled { return }
            do {
                var url = base.appendingPathComponent("chat/completions")
                var body: [String: Any] = ["model": model, "messages": [["role": "user", "content": row == 4 ? "Fix the overflow in a 100pt slide: a 20pt box starts at y=95. Return its corrected y as a number." : "Reply OK."]], "max_tokens": 1024]
                if row == 3 {
                    url = base.appendingPathComponent("systemone")
                    body = ["model": model, "state": ["bottom": 790, "limit": 720], "questions": ["overflow": ["type": "choice", "instructions": "Is bottom above the numeric limit?", "criteria": ["yes": "exceeds", "no": "does not exceed"]]]]
                } else if row == 2 {
                    let parts = model.split(separator: "/")
                    guard parts.count == 2, let origin = URLComponents(url: base, resolvingAgainstBaseURL: false) else { throw BridgeError.message("生图模型格式应为提供方/模型名") }
                    var target = origin
                    target.path = "/api/vertex-ai/v1/publishers/" + parts[0] + "/models/" + parts[1] + ":predict"
                    guard let imageURL = target.url else { throw BridgeError.message("生图接口地址无效") }
                    url = imageURL
                    body = ["instances": [["prompt": "A single blue circle on white"]], "parameters": ["sampleCount": 1, "aspectRatio": "1:1", "imageSize": "1024x1024", "outputOptions": ["mimeType": "image/png"]]]
                }
                var request = URLRequest(url: url)
                request.httpMethod = "POST"
                request.setValue("Bearer " + values[5], forHTTPHeaderField: "Authorization")
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.httpBody = try JSONSerialization.data(withJSONObject: body)
                let (data, response) = try await session.data(for: request)
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                guard (200..<300).contains(status) else {
                    let reason = [401:"认证失败，请检查 API Key", 403:"当前凭证没有访问权限", 404:"模型或接口不可用，请检查名称和订阅权限", 429:"服务限流或额度不足"][status] ?? "服务返回错误"
                    throw BridgeError.message("HTTP \(status) · \(reason)")
                }
                let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
                let valid: Bool
                if row == 2 {
                    let predictions = json?["predictions"] as? [[String: Any]]
                    let other = json?["data"] as? [[String: Any]]
                    valid = !(predictions?.first?["bytesBase64Encoded"] as? String ?? other?.first?["b64_json"] as? String ?? "").isEmpty
                } else if row == 3 {
                    valid = (json?["answers"] as? [String: Any])?["overflow"] != nil
                } else {
                    let choices = json?["choices"] as? [[String: Any]]
                    valid = !((choices?.first?["message"] as? [String: Any])?["content"] as? String ?? "").isEmpty
                }
                guard valid else { throw BridgeError.message("接口未返回预期的模型结果") }
                results.append(model + (row == 5 ? " · API Key 认证通过" : " · 调用成功"))
            } catch { results.append(model + " · " + error.localizedDescription) }
        }
        if !Task.isCancelled && viewIfLoaded?.window != nil { showError(results.joined(separator: "\n")) }
    }
    func showError(_ message: String) { let alert = UIAlertController(title: "AI 设置", message: message, preferredStyle: .alert); alert.addAction(UIAlertAction(title: "好", style: .default)); present(alert, animated: true) }
}

private final class ProbeRedirectPolicy: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
