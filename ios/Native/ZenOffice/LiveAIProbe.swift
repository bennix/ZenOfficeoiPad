#if DEBUG
import Foundation
import WebKit

@MainActor
enum LiveAIProbe {
    static func run(_ host: WorkspaceController, session: EditorSession) async {
        var report: [String: Any] = ["startedAt": ISO8601DateFormatter().string(from: Date())]
        do {
            let settings = SecureSettings.read(), provider = settings["provider"] as? String ?? "zenmux", config = (settings["providers"] as? [String: [String: Any]])?[provider] ?? [:]
            guard !(config["apiKey"] as? String ?? "").isEmpty else { throw BridgeError.message("AI Keychain configuration is missing") }
            report["model"] = config["model"]; report["baseUrl"] = config["baseUrl"]
            var ready = false
            for _ in 0..<200 {
                ready = (try? await session.webView.evaluateJavaScript("Boolean(document.querySelector('.ai-composer textarea'))")) as? Bool ?? false
                if ready { break }; try await Task.sleep(nanoseconds: 100_000_000)
            }
            guard ready else { throw BridgeError.message("AI composer did not become ready") }
            _ = try await session.webView.callAsyncJavaScript("""
                window.__liveAIStats = {chunks: 0, started: Date.now()};
                window.__liveAIStopObserving = window.desktop.onAiStream(chunk => {
                  if (chunk.type === 'delta' && chunk.text) { window.__liveAIStats.chunks++; window.__liveAIStats.firstDeltaMs ??= Date.now() - window.__liveAIStats.started; }
                  if (chunk.type === 'error') window.__liveAIStats.error = chunk.error;
                });
                const input = document.querySelector('.ai-composer textarea');
                Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype, 'value').set.call(input, '这是 iPad 客户端实测。只输出 Markdown：标题“真实流式验收”，加粗“连接正常”，行内公式 $a^2+b^2=c^2$，独立公式 $$E=mc^2$$。');
                input.dispatchEvent(new Event('input', {bubbles: true})); await new Promise(resolve => requestAnimationFrame(resolve));
                document.querySelector('.ai-composer .ai-send-btn').click(); return true;
            """, arguments: [:], in: nil, contentWorld: .page)
            var finished = false
            for _ in 0..<1800 {
                let raw = try? await session.webView.evaluateJavaScript("JSON.stringify({...window.__liveAIStats, busy: Boolean(document.querySelector('.ai-stop-btn')), markdown: Boolean(document.querySelector('.ai-msg-assistant strong')), latexCount: document.querySelectorAll('.ai-msg-assistant .katex').length, output: document.querySelector('.ai-msg-assistant')?.innerText})")
                if let raw = raw as? String, let state = try JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any], state["busy"] as? Bool == false, (state["chunks"] as? Int ?? 0) > 0 || state["error"] != nil {
                    report.merge(state) { _, new in new }; report["ok"] = (state["chunks"] as? Int ?? 0) > 0 && state["markdown"] as? Bool == true && (state["latexCount"] as? Int ?? 0) >= 2; finished = true; break
                }
                try await Task.sleep(nanoseconds: 100_000_000)
            }
            if !finished { report["ok"] = false; report["error"] = "Live UI probe timed out" }
            session.webView.evaluateJavaScript("window.__liveAIStopObserving?.()", completionHandler: nil)
        } catch { report["ok"] = false; report["error"] = error.localizedDescription }
        report["finishedAt"] = ISO8601DateFormatter().string(from: Date())
        if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
            _ = try? host.store.write(".diagnostics/live-ai.json", data: data)
        }
        host.status.text = report["ok"] as? Bool == true ? "真实 AI 流式、Markdown、LaTeX 实测通过" : "真实 AI 测试未通过，请查看测试报告"
    }
}
#endif
