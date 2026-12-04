import PDFKit
import UIKit
import WebKit
import XCTest
@testable import ZenOfficeiPad

final class PdfSaveRoundtripTests: XCTestCase {
    @MainActor func testSavedNoteAndMetadataReopenInPDFKit() async throws {
        let host = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).compactMap { $0.rootViewController as? WorkspaceController }.first)
        let root = try XCTUnwrap(Bundle.main.url(forResource: "dist", withExtension: nil))
        let file = host.store.unique("批注验收.pdf")
        let source = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 300, height: 400)).pdfData { $0.beginPage() }
        _ = try host.store.write(file.path, data: source)
        defer { try? FileManager.default.removeItem(at: file) }
        let session = EditorSession(module: "pdf", path: file.path, root: root)
        session.bridge = NativeBridge(host: host, session: session)
        session.webView.configuration.userContentController.add(session.bridge, name: "zenoffice")
        session.webView.load(URLRequest(url: URL(string: "zenoffice://app/acceptance.html")!))
        for _ in 0..<100 {
            if (try? await session.webView.evaluateJavaScript("typeof window.pdfApi?.save === 'function'")) as? Bool == true { break }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        let result = try await session.webView.callAsyncJavaScript("""
            return await window.pdfApi.save({path, drawings: [{kind:'note', pageIndex:0, color:[1,0,0], at:[20,50], contents:'保留批注'}], markups:[], formValues:[], stamps:[], metadata:{title:'文档标题'}})
            """, arguments: ["path": file.path], in: nil, contentWorld: .page) as? [String: Any]
        XCTAssertEqual(result?["ok"] as? Bool, true)
        let reopened = try XCTUnwrap(PDFDocument(url: file))
        XCTAssertEqual(reopened.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String, "文档标题")
        XCTAssertEqual(reopened.page(at: 0)?.annotations.first?.contents, "保留批注")
    }

    @MainActor func testOriginalTextAndImageContentRewritten() async throws {
        let host = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).compactMap { $0.rootViewController as? WorkspaceController }.first)
        let file = host.store.unique("PDF content edits.pdf")
        let bitmap = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20)).image { ctx in
            UIColor.red.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
        }
        let source = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 300, height: 400)).pdfData { ctx in
            ctx.beginPage()
            ("Original" as NSString).draw(at: CGPoint(x: 30, y: 40), withAttributes: [.font: UIFont.systemFont(ofSize: 14)])
            bitmap.draw(in: CGRect(x: 50, y: 120, width: 80, height: 50))
        }
        _ = try host.store.write(file.path, data: source)
        defer { try? FileManager.default.removeItem(at: file) }
        host.newSession("pdf", path: file.path)
        let session = try XCTUnwrap(host.active)
        var rendered = false
        for _ in 0..<120 {
            rendered = (try? await session.webView.evaluateJavaScript("Boolean(document.querySelector('canvas') && document.body.textContent.includes('Original'))")) as? Bool ?? false
            if rendered { break }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        let visible = try? await session.webView.evaluateJavaScript("document.body.innerText.slice(-800)")
        XCTAssertTrue(rendered, visible as? String ?? "")
        let result = try await session.webView.callAsyncJavaScript("""
            try {
            const api = window.pdfApi;
            const images = await api.listPageImages(path);
            const original = images[0];
            const rect = original.rect.map((n,i)=>n + (i % 2 ? 0 : 20));
            const canvas = document.createElement('canvas'); canvas.width = canvas.height = 8;
            const ctx = canvas.getContext('2d'); ctx.fillStyle = 'blue'; ctx.fillRect(0,0,8,8);
            const replacement = canvas.toDataURL().split(',')[1];
            const textEdit = {pageIndex:0, rect:[28,337,95,362], oldText:'Original', newText:'Changed', fontSize:14, newFont:'arial'};
            const result = await api.save({path, textEdits:[textEdit], imageEdits:[{kind:'replaceImage',image:replacement,pageIndex:0,oldRect:original.rect,rect}],drawings:[],markups:[],formValues:[],stamps:[]});
            if (!result.ok || result.skippedTextEdits?.length || result.skippedImageEdits?.length) throw Error(JSON.stringify(result));
            const after = await api.listPageImages(path);
            const png = await api.pageImagePng({path, pageIndex:0, rect:after[0].rect});
            const bitmap = new Image(); bitmap.src = 'data:image/png;base64,' + png; await bitmap.decode();
            ctx.drawImage(bitmap,0,0,8,8);
            const pixel = ctx.getImageData(4,4,1,1).data;
            return pixel[2] > 200 && pixel[0] < 10 && Math.abs(after[0].rect[0] - rect[0]) < 1;
            } catch (error) { return String(error) + " " + error.stack }
            """, arguments: ["path": file.path], in: nil, contentWorld: .page)
        XCTAssertEqual(result as? Bool, true, String(describing: result))
        let pdf = try XCTUnwrap(PDFDocument(url: file))
        XCTAssertTrue(pdf.string?.contains("Changed") == true)
        XCTAssertFalse(pdf.string?.contains("Original") == true)
    }
}
