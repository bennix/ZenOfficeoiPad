import UIKit

@MainActor
final class PrintRenderer: UIPrintPageRenderer {
    let paper: CGRect
    override var paperRect: CGRect { paper }
    override var printableRect: CGRect { paper }
    init(width: CGFloat = 595.28, height: CGFloat = 841.89) {
        paper = CGRect(x: 0, y: 0, width: max(72, width), height: max(72, height))
        super.init()
    }
    func pdf(_ formatter: UIPrintFormatter) throws -> Data {
        addPrintFormatter(formatter, startingAtPageAt: 0)
        prepare(forDrawingPages: NSRange(location: 0, length: 1))
        guard numberOfPages > 0 else { throw BridgeError.message("打印排版未生成页面，未保存空白 PDF") }
        return UIGraphicsPDFRenderer(bounds: paper).pdfData { context in
            for index in 0..<numberOfPages { context.beginPage(); drawPage(at: index, in: paper) }
        }
    }
}
