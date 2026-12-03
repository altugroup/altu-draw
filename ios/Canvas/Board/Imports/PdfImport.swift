// SPDX-License-Identifier: AGPL-3.0-or-later

import CanvasEngine
import CanvasRender
import CoreGraphics
import Foundation
import PDFKit

/// PDF pages as pictures, with PDFKit (spec §10.2), the twin of
/// web/src/app/_lib/board/imports/pdf.ts. Runs off the main thread, one
/// page at a time: a page's bitmap is released before the next is drawn, so
/// a long PDF needs the memory of one page.
enum PdfImport {
    struct Result {
        var pages: [ImportedPage]
        var warnings: [String]
    }

    static func importPdf(
        _ file: ImportFile, files: FileStore, images: ImageStore, onProgress: (String) -> Void
    ) throws -> Result {
        guard let document = PDFDocument(data: file.data), !document.isLocked else {
            throw ImportError("\(file.name) could not be read as a PDF.")
        }
        let total = document.pageCount
        if total == 0 { throw ImportError(ImportMessages.noPages(file.name)) }
        let count = min(total, Int(PDF_PAGE_LIMIT))
        let warnings = total > Int(PDF_PAGE_LIMIT) ? [ImportMessages.pageLimit(Int(PDF_PAGE_LIMIT), total)] : []
        var pages: [ImportedPage] = []
        for number in 1...count {
            onProgress(ImportMessages.rendering(number, count))
            let page: ImportedPage? = try autoreleasepool {
                guard let page = document.page(at: number - 1) else { return nil }
                // The page as it is shown: its crop box, turned by its rotation.
                let box = page.bounds(for: .cropBox)
                let turned = page.rotation % 180 != 0
                let baseWidth = Double(turned ? box.height : box.width)
                let baseHeight = Double(turned ? box.width : box.height)
                let scale = pdfScale(baseWidth, baseHeight)
                let width = max(1, Int((baseWidth * scale).rounded()))
                let height = max(1, Int((baseHeight * scale).rounded()))
                guard let canvas = ImageImport.bitmap(width, height, { context in
                    // On white: transparent PDF backgrounds would show the black board.
                    context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
                    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
                    context.interpolationQuality = .high
                    context.scaleBy(x: CGFloat(Double(width) / baseWidth), y: CGFloat(Double(height) / baseHeight))
                    page.draw(with: .cropBox, to: context)
                }), let image = canvas.makeImage() else { throw ImportError(ImportMessages.noPages(file.name)) }
                return ImportedPage(
                    file: try ImageImport.store(image, .jpeg, files: files, images: images), height: Double(height), width: Double(width)
                )
            }
            if let page { pages.append(page) }
        }
        return Result(pages: pages, warnings: warnings)
    }
}
