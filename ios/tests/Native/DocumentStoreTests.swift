import XCTest
@testable import ZenOfficeiPad

final class DocumentStoreTests: XCTestCase {
    func testTraversalAndSymlinkEscapesAreRejected() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DocumentStore(root: root)
        XCTAssertThrowsError(try store.resolve("../secret.docx"))
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("escape"), withDestinationURL: root.deletingLastPathComponent())
        XCTAssertThrowsError(try store.resolve("escape/secret.docx"))
    }
    func testImportedFileIsCopiedAndListedWithoutOverwritingSource() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let root = base.appendingPathComponent("documents")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let input = base.appendingPathComponent("Finder 导入.md"), data = Data("# 测试内容\n\n文稿正文".utf8)
        try data.write(to: input)
        let store = DocumentStore(root: root), copy = try store.importFile(input), second = try store.importFile(input)
        XCTAssertNotEqual(copy, second)
        XCTAssertEqual(try Data(contentsOf: input), data)
        XCTAssertEqual(try store.read(copy.path), data)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path).count, 2)
    }
    @MainActor func testOnlyIPadLandscapeIsEnabled() {
        let info = Bundle(for: AppDelegate.self).infoDictionary!
        XCTAssertEqual(info["UIDeviceFamily"] as? [Int], [2])
        XCTAssertEqual(Set(info["UISupportedInterfaceOrientations~ipad"] as? [String] ?? []), Set(["UIInterfaceOrientationLandscapeLeft", "UIInterfaceOrientationLandscapeRight"]))
        XCTAssertTrue(info["UIRequiresFullScreen"] as? Bool ?? false)
        XCTAssertEqual(WorkspaceController().supportedInterfaceOrientations, .landscape)
    }
}
