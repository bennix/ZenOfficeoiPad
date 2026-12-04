import XCTest
import UIKit
import WebKit
@testable import ZenOfficeiPad

final class WorkbookRoundtripTests: XCTestCase {
    @MainActor func testXlsxEditsAreSavedAndReadBackThroughNativeEngine() async throws {
        let host = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).compactMap { $0.rootViewController as? WorkspaceController }.first)
        let root = try XCTUnwrap(Bundle.main.url(forResource: "dist", withExtension: nil))
        let fixture = root.appendingPathComponent("fixtures/workbook.xlsx"), file = host.store.unique("iPad 表格保存验收.xlsx")
        _ = try host.store.write(file.path, data: Data(contentsOf: fixture))
        defer { try? FileManager.default.removeItem(at: file) }
        let session = EditorSession(module: "sheets", path: file.path, root: root)
        session.bridge = NativeBridge(host: host, session: session)
        session.webView.configuration.userContentController.add(session.bridge, name: "zenoffice")
        host.sessions.append(session); host.tabs.insertSegment(withTitle: "表格保存验收", at: host.sessions.count - 1, animated: false); host.active = session
        session.webView.load(URLRequest(url: URL(string: "zenoffice://app/acceptance.html")!))
        var ready = false
        for _ in 0..<100 {
            ready = (try? await session.webView.evaluateJavaScript("typeof window.desktopApi?.selectWorkbook === 'function'")) as? Bool ?? false
            if ready { break }; try await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTAssertTrue(ready); guard ready else { return }
        let result = try await session.webView.callAsyncJavaScript("""
          const file = await window.desktopApi.selectWorkbook();
          const request = {sessionId: file.sessionId, mode: 'save', edits: [{sheetId: file.sheets[0].id, row: 1, column: 1, writeValue: true, value: 42}], definedNamesState: null};
          for (const key of ['structuralOps','chartEdits','visualEdits','visualAdditions','tableAdditions','pivotAdditions','sheetOps','sheetOrder','filterStates','hyperlinkEdits','cfStates','dvStates','pageSetupStates','noteStates','formulaValues','pivotCacheRefreshPaths','pivotRefreshUpdates','sheetProtections','sparklineAdditions']) request[key] = [];
          const saved = await window.desktopApi.saveWorkbookEdits(request);
          return await window.desktopApi.readWorkbookRange({sessionId: saved.file.sessionId, sheetId: saved.file.sheets[0].id, range: {startRow: 1, endRow: 1, startColumn: 1, endColumn: 1}});
        """, arguments: [:], in: nil, contentWorld: .page) as? [String: Any]
        let cells = try XCTUnwrap(result?["cells"] as? [[String: Any]])
        XCTAssertEqual(cells.first?["value"] as? Int, 42)
    }
}
