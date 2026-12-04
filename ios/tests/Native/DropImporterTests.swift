import XCTest
import UniformTypeIdentifiers
@testable import ZenOfficeiPad

final class DropImporterTests: XCTestCase {
    func testFileProviderDropPreservesNameAndDataAfterProviderCallback() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("Finder 文稿.md"), data = Data("# 拖放正文".utf8)
        try data.write(to: source)
        let provider = NSItemProvider(); provider.suggestedName = source.lastPathComponent
        let type = UTType(filenameExtension: "md")!.identifier
        provider.registerFileRepresentation(forTypeIdentifier: type, fileOptions: [], visibility: .all) { completion in completion(source, false, nil); return nil }
        let staged = try await DropImporter.stage(provider)
        defer { try? FileManager.default.removeItem(at: staged.deletingLastPathComponent()) }
        XCTAssertEqual(staged.lastPathComponent, source.lastPathComponent)
        XCTAssertEqual(try Data(contentsOf: staged), data)
        try FileManager.default.removeItem(at: source)
        XCTAssertEqual(try Data(contentsOf: staged), data)
    }
    func testFileURLOnlyDropCopiesDocumentContents() async throws {
        let source = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".md")
        let contents = Data("# URL 拖放".utf8)
        try contents.write(to: source)
        defer { try? FileManager.default.removeItem(at: source) }
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier, visibility: .all) { completion in
            completion(source.dataRepresentation, nil)
            return nil
        }
        let staged = try await DropImporter.stage(provider)
        defer { try? FileManager.default.removeItem(at: staged.deletingLastPathComponent()) }
        XCTAssertEqual(staged.lastPathComponent, source.lastPathComponent)
        XCTAssertEqual(try Data(contentsOf: staged), contents)
    }
}
