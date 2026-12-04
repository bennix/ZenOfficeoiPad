import XCTest
import UIKit
import PDFKit
@testable import ZenOfficeiPad
final class PrintRendererTests: XCTestCase {
    @MainActor func testPdfUsesFullA4PageAndContainsDocumentText() throws {
        let formatter = UISimpleTextPrintFormatter(text: "ZenOffice iPad print verification")
        formatter.font = .systemFont(ofSize: 18)
        let data = try PrintRenderer().pdf(formatter)
        let pdf = try XCTUnwrap(PDFDocument(data: data))
        XCTAssertGreaterThan(pdf.pageCount, 0)
        XCTAssertEqual(pdf.page(at: 0)!.bounds(for: .mediaBox).width, 595.28, accuracy: 0.5)
        XCTAssertTrue(pdf.string?.contains("ZenOffice iPad print verification") ?? false)
    }
}
