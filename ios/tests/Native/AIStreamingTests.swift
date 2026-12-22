import XCTest
import UIKit
import WebKit
@testable import ZenOfficeiPad

private final class MockSSEProtocol: URLProtocol {
    static var started = 0
    static var sent = 0
    private let queue = DispatchQueue(label: "zenoffice.mock-sse")
    private var stopped = false
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.started += 1
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "text/event-stream"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        let portions = ["## 流式验证\n\n**已逐步到达**\n", "\n行内公式 $x^2+y^2$。\n\n$$\n\\frac{a}{b}=c\n$$\n", "\n```python\nprint(1)\n```\n"]
        for (index, text) in portions.enumerated() {
            queue.asyncAfter(deadline: .now() + 0.2 + Double(index) * 0.8) {
                guard !self.stopped else { return }
                let payload = try! JSONSerialization.data(withJSONObject: ["choices": [["delta": ["content": text]]]])
                Self.sent += 1
                self.client?.urlProtocol(self, didLoad: Data("data: ".utf8) + payload + Data("\n\n".utf8))
            }
        }
        queue.asyncAfter(deadline: .now() + 2.8) {
            guard !self.stopped else { return }
            self.client?.urlProtocol(self, didLoad: Data("data: [DONE]\n\n".utf8)); self.client?.urlProtocolDidFinishLoading(self)
        }
    }
    override func stopLoading() { queue.async { self.stopped = true } }
}

private final class WaitingProtocol: URLProtocol {
    static var cancelled: XCTestExpectation?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {}
    override func stopLoading() { Self.cancelled?.fulfill() }
}

final class AIStreamingTests: XCTestCase {
    @MainActor func testTemplatePagesAppearBeforeTheNextAnswerAndSurviveStop() async throws {
        let host = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).compactMap { $0.rootViewController as? WorkspaceController }.first)
        let library = host.store.root.appendingPathComponent("GordenPPT")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: library.path), "Optional local template library")
        let root = try XCTUnwrap(Bundle.main.url(forResource: "dist", withExtension: nil))
        let session = EditorSession(module: "slides", path: nil, root: root)
        session.bridge = NativeBridge(host: host, session: session)
        session.bridge.testAiSettings = ["provider": "zenmux", "providers": ["zenmux": ["model":"mock", "apiKey":"test-only"]]]
        session.webView.configuration.userContentController.add(session.bridge, name: "zenoffice")
        host.sessions.append(session)
        host.tabs.insertSegment(withTitle: "PPT", at: host.sessions.count - 1, animated: false)
        host.active = session
        session.webView.load(URLRequest(url: URL(string: "zenoffice://app/modules/slides/index.html")!))
        for _ in 0..<150 {
            if (try? await session.webView.evaluateJavaScript("!!document.querySelector('.gorden-options img')")) as? Bool == true { break }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        let result = try await session.webView.callAsyncJavaScript("""
            const api = window.slidesApi, wait = () => new Promise(r=>setTimeout(r,50));
            const pages = ['春','夏','秋'].map(title=>({title,brief:title}));
            const seen = [];
            let path, finished, started = false;
            const save = api.gorden.finish;
            api.gorden.finish = async file => { path = file; await save(file); finished = true };
            api.aiStream = async req => {
              const send = (type,extra) => window.__iosEvent({channel:'ai:stream-chunk',args:[{requestId:req.requestId,type,...extra}]});
              if (!started) {
                started = true;
                send('tool-call',{toolCall:{id:'seasons',name:'generate_deck',input:{topic:'季节',pages}}});
              } else if (req.system.includes('Write final presentation copy')) {
                const data = JSON.parse(req.messages[0].text);
                const bar = document.querySelector('.deck-live-progress progress');
                if (data.pageNumber > 1) {
                  const active = document.querySelector('.thumb.active .thumb-num');
                  seen.push([bar?.value,bar?.max,active?.textContent].join('/'));
                }
                if (data.pageNumber === 3) return true;
                send('delta',{text: JSON.stringify({texts:data.slots.map(()=>data.page.title)})});
              } else send('delta',{text:'完成'});
              send('done',{}); return true;
            };
            const input = document.querySelector('[data-slides-ai-input]');
            Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype,'value').set.call(input,'制作三页季节演示');
            input.dispatchEvent(new Event('input',{bubbles:true}));
            await wait();
            document.querySelector('.ai-panel .ai-send-btn').click();
            for (let i=0; i<200 && seen.length<2 && !finished; i++) await wait();
            document.querySelector('.ai-panel .ai-stop-btn')?.click();
            for (let i=0; i<100 && !finished; i++) await wait();
            const count = finished ? (await api.openPptxPath(path,960)).slides.length : 0;
            return {seen,path,count,debug:document.querySelector('.ai-panel')?.innerText.slice(-140)};
            """, arguments: [:], in: nil, contentWorld: .page) as? [String: Any]
        if let path = result?["path"] as? String { try? FileManager.default.removeItem(atPath: path) }
        XCTAssertEqual(result?["seen"] as? [String], ["1/3/1", "2/3/2"], String(describing: result?["debug"]))
        XCTAssertEqual(result?["count"] as? Int, 2)
    }
    @MainActor func testPptWaitingIndicatorCanCancelBeforeFirstByte() async throws {
        let host = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).compactMap { $0.rootViewController as? WorkspaceController }.first)
        let root = try XCTUnwrap(Bundle.main.url(forResource: "dist", withExtension: nil))
        let session = EditorSession(module: "slides", path: nil, root: root)
        session.bridge = NativeBridge(host: host, session: session)
        session.bridge.testAiSettings = ["provider": "zenmux", "providers": ["zenmux": ["model":"mock", "apiKey":"test-only", "baseUrl":"https://zenmux.ai/api/v1"]]]
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [WaitingProtocol.self]
        let stopped = expectation(description: "URLSession cancelled before response headers")
        WaitingProtocol.cancelled = stopped
        defer { WaitingProtocol.cancelled = nil }
        session.bridge.network = NetworkClient(configuration: config) { [weak session] channel, args in session?.event(channel, args) }
        session.webView.configuration.userContentController.add(session.bridge, name: "zenoffice")
        session.webView.load(URLRequest(url: URL(string: "zenoffice://app/acceptance.html")!))
        for _ in 0..<100 {
            if (try? await session.webView.evaluateJavaScript("typeof window.slidesApi?.aiStream === 'function'")) as? Bool == true { break }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        let result = try await session.webView.callAsyncJavaScript("""
            const api = window.slidesApi;
            await api.aiStream({requestId:'waiting-test',settings:await api.getAiSettings(),system:'test',messages:[{role:'user',content:'test'}]});
            await new Promise(resolve=>setTimeout(resolve,1200));
            const panel = document.querySelector('.ipad-ai-progress');
            const text = panel?.innerText ?? '';
            panel?.querySelector('button')?.click();
            return text.includes('等待服务响应') && /[1-9][0-9]* 秒/.test(text) && !document.querySelector('.ipad-ai-progress');
            """, arguments: [:], in: nil, contentWorld: .page)
        XCTAssertEqual(result as? Bool, true)
        await fulfillment(of: [stopped], timeout: 5)
    }
    @MainActor func testPptThinkingBubbleStopsRealPanelRequest() async throws {
        let host = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).compactMap { $0.rootViewController as? WorkspaceController }.first)
        let root = try XCTUnwrap(Bundle.main.url(forResource: "dist", withExtension: nil))
        let session = EditorSession(module: "slides", path: nil, root: root)
        session.bridge = NativeBridge(host: host, session: session)
        session.bridge.testAiSettings = ["provider": "zenmux", "providers": ["zenmux": ["model":"mock", "apiKey":"test-only", "baseUrl":"https://zenmux.ai/api/v1"]]]
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [WaitingProtocol.self]
        let stopped = expectation(description: "URLSession cancelled before response headers")
        WaitingProtocol.cancelled = stopped
        defer { WaitingProtocol.cancelled = nil }
        session.bridge.network = NetworkClient(configuration: config) { [weak session] channel, args in session?.event(channel, args) }
        session.webView.configuration.userContentController.add(session.bridge, name: "zenoffice")
        host.sessions.append(session)
        host.tabs.insertSegment(withTitle: "PPT", at: host.sessions.count - 1, animated: false)
        host.active = session
        session.webView.load(URLRequest(url: URL(string: "zenoffice://app/modules/slides/index.html")!))
        for _ in 0..<150 {
            if (try? await session.webView.evaluateJavaScript("!!document.querySelector('[data-slides-ai-input]')")) as? Bool == true { break }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        let result = try await session.webView.callAsyncJavaScript("""
            const input = document.querySelector('[data-slides-ai-input]');
            if (!input) return 'missing input';
            Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype,'value').set.call(input,'请解释这一页');
            input.dispatchEvent(new Event('input',{bubbles:true}));
            await new Promise(r=>requestAnimationFrame(r));
            document.querySelector('.ai-panel .ai-send-btn').click();
            for(let i=0;i<100 && !document.querySelector('.ipad-ai-progress');i++) await new Promise(r=>setTimeout(r,100));
            const button = document.querySelector('.ipad-ppt-stop');
            if (!document.querySelector('.deck-live-start')?.getBoundingClientRect().height) return 'missing live canvas';
            if (!button || !button.getBoundingClientRect().height) return 'missing inline stop: '+document.querySelector('.ai-panel')?.innerText.slice(-250);
            return 'ready';
            """, arguments: [:], in: nil, contentWorld: .page)
        XCTAssertEqual(result as? String, "ready")
        for _ in 0..<20 where !UIApplication.shared.isIdleTimerDisabled { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertTrue(UIApplication.shared.isIdleTimerDisabled)
        let finished = try await session.webView.callAsyncJavaScript("""
            document.querySelector('.ipad-ppt-stop').click();
            for(let i=0;i<40 && document.querySelector('.ai-panel .ai-stop-btn');i++) await new Promise(r=>setTimeout(r,100));
            return document.querySelector('.ai-panel .ai-stop-btn,.ipad-ppt-stop,.ipad-ai-progress,.deck-live-start')?'still busy':'stopped';
            """, arguments: [:], in: nil, contentWorld: .page)
        XCTAssertEqual(finished as? String, "stopped")
        for _ in 0..<20 where UIApplication.shared.isIdleTimerDisabled { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertFalse(UIApplication.shared.isIdleTimerDisabled)
        await fulfillment(of: [stopped], timeout: 5)
    }
    func testReplyWithNullMetadataAppendsToLegacyHistory() throws {
        let id = UUID().uuidString
        let key = "chat." + id
        defer { UserDefaults.standard.removeObject(forKey: key) }
        UserDefaults.standard.set([["role": "user", "text": "question"]], forKey: key)
        _ = try LocalMemory.append(["chatId": id, "role": "assistant", "text": "reply",
                                    "metadata": ["optional": NSNull()]], path: nil)
        let history = LocalMemory.messages(id)
        XCTAssertEqual(history.count, 2)
        XCTAssertEqual(history.first?["text"] as? String, "question")
        XCTAssertTrue((history.last?["metadata"] as? [String: Any])?["optional"] is NSNull)
    }
    @MainActor func testClearedOptionalModelsSkipImageAndDecisionCalls() async throws {
        let host = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).compactMap { $0.rootViewController as? WorkspaceController }.first)
        let root = try XCTUnwrap(Bundle.main.url(forResource: "dist", withExtension: nil))
        let session = EditorSession(module: "slides", path: nil, root: root)
        session.bridge = NativeBridge(host: host, session: session)
        session.bridge.testAiSettings = ["provider": "zenmux", "providers": ["zenmux": ["model": "", "models": [], "jevModel": "", "imageModel": "", "slideRepairModel": "", "apiKey": ""]]]
        session.webView.configuration.userContentController.add(session.bridge, name: "zenoffice")
        session.webView.load(URLRequest(url: URL(string: "zenoffice://app/acceptance.html")!))
        for _ in 0..<100 {
            if (try? await session.webView.evaluateJavaScript("typeof window.slidesApi?.getAiSettings === 'function'")) as? Bool == true { break }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        let result = try await session.webView.callAsyncJavaScript("""
            const api = window.slidesApi, config = (await api.getAiSettings()).providers.zenmux;
            const image = await api.generateImage({prompt:'test', model:'stale-choice'});
            const judge = await api.systemOne({state:{}, questions:{}});
            return ['model','imageModel','jevModel','slideRepairModel'].every(k => config[k] === '') &&
              config.models.length === 0 && image.skipped === true && judge.skipped === true;
            """, arguments: [:], in: nil, contentWorld: .page)
        XCTAssertEqual(result as? Bool, true)
    }
    @MainActor func testOriginalAiPanelStreamsMarkdownAndLatexWithoutRealNetwork() async throws {
        let host = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).compactMap { $0.rootViewController as? WorkspaceController }.first)
        let root = try XCTUnwrap(Bundle.main.url(forResource: "dist", withExtension: nil))
        let session = EditorSession(module: "docs", path: nil, root: root)
        session.bridge = NativeBridge(host: host, session: session)
        session.bridge.testAiSettings = ["provider": "zenmux", "providers": ["zenmux": ["apiKey": "test-only-no-service", "model": "mock-model", "baseUrl": "https://zenmux.ai/api/v1"]]]
        let configuration = URLSessionConfiguration.ephemeral; configuration.protocolClasses = [MockSSEProtocol.self]
        session.bridge.network = NetworkClient(configuration: configuration) { [weak session] channel, args in session?.event(channel, args) }
        session.webView.configuration.userContentController.add(session.bridge, name: "zenoffice")
        host.sessions.append(session); host.tabs.insertSegment(withTitle: "AI 流式验收", at: host.sessions.count - 1, animated: false); host.active = session
        session.webView.load(URLRequest(url: URL(string: "zenoffice://app/modules/docs/index.html")!))
        var ready = false
        for _ in 0..<150 {
            ready = (try? await session.webView.evaluateJavaScript("Boolean(document.querySelector('.ai-composer textarea'))")) as? Bool ?? false
            if ready { break }; try await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTAssertTrue(ready); guard ready else { return }
        _ = try await session.webView.callAsyncJavaScript("""
          const settings = await window.desktop.getAiSettings();
          for (const config of Object.values(settings.providers)) { config.apiKey = 'test-only-no-service'; config.model = 'mock-model'; }
          settings.provider = 'zenmux'; window.desktop.getAiSettings = async () => settings;
          const input = document.querySelector('.ai-composer textarea');
          Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype, 'value').set.call(input, '解释 Markdown 和 LaTeX 公式');
          input.dispatchEvent(new Event('input', {bubbles: true}));
          await new Promise(resolve => requestAnimationFrame(resolve));
          document.querySelector('.ai-composer .ai-send-btn').click(); return true;
        """, arguments: [:], in: nil, contentWorld: .page)
        var sawPartial = false, rendered = false
        for _ in 0..<200 {
            let value = try? await session.webView.evaluateJavaScript("JSON.stringify({partial: Boolean(document.querySelector('.ai-msg-streaming .ai-md strong')), math: document.querySelectorAll('.ai-msg-assistant .katex').length, code: Boolean(document.querySelector('.ai-msg-assistant pre code')), busy: Boolean(document.querySelector('.ai-stop-btn'))})")
            if let json = value as? String, let data = json.data(using: .utf8), let state = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                sawPartial = sawPartial || state["partial"] as? Bool == true
                rendered = (state["math"] as? Int ?? 0) >= 2 && state["code"] as? Bool == true && state["busy"] as? Bool == false
                if rendered { break }
            }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTAssertTrue(sawPartial, "The original AI panel must render partial content before the stream finishes")
        XCTAssertTrue(rendered, "Markdown code and both inline/display LaTeX must render in the original AI panel")
        if !rendered {
            let diagnostic = try? await session.webView.evaluateJavaScript("document.querySelector('.ai-panel')?.innerText ?? 'No AI panel'")
            XCTFail("AI panel rendering failed (requests=\(MockSSEProtocol.started), chunks=\(MockSSEProtocol.sent), pending=\(session.bridge.network.pending.count)): \(diagnostic ?? "unknown")")
        }
    }
}
