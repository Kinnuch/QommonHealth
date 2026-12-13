import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import QommonHealth

final class DocumentServiceTests: XCTestCase {
    private func temporaryFolder() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        return directory
    }

    func testPlainTextRoundTripPreservesTextAndOriginalBytes() async throws {
        let folder = try temporaryFolder()
        let file = folder.appendingPathComponent("随访记录.txt")
        let bytes = Data("复查记录\nReview on Friday.".utf8)
        try bytes.write(to: file)

        let attachment = try await DocumentService.importDocument(from: file, in: folder)
        defer { try? DocumentService.remove(attachment, in: folder) }
        XCTAssertEqual(attachment.text, "复查记录\nReview on Friday.")
        XCTAssertEqual(attachment.pageCount, 1)
        let original = try DocumentService.originalURL(for: attachment, in: folder)
        XCTAssertEqual(attachment.originalName, "随访记录.txt")
        XCTAssertEqual(try Data(contentsOf: original), bytes)
    }

    @MainActor
    func testImageIsRecognizedLocally() async throws {
        let folder = try temporaryFolder()
        let file = folder.appendingPathComponent("scan.png")
        try writePNG(try imageFixture(), to: file)

        let attachment = try await DocumentService.importDocument(from: file, in: folder)
        defer { try? DocumentService.remove(attachment, in: folder) }
        XCTAssertTrue(attachment.text.uppercased().contains("GLUCOSE"), attachment.text)
        XCTAssertEqual(attachment.pageCount, 1)
    }

    @MainActor
    func testMixedPDFUsesTextLayerAndRecognizesScannedPage() async throws {
        let folder = try temporaryFolder()
        let file = folder.appendingPathComponent("report.pdf")
        var bounds = CGRect(x: 0, y: 0, width: 800, height: 400)
        let scan = try imageFixture()
        let context = try XCTUnwrap(CGContext(file as CFURL, mediaBox: &bounds, nil))
        context.beginPDFPage(nil)
        draw("FOLLOWUP", in: context)
        context.endPDFPage()
        context.beginPDFPage(nil)
        context.draw(scan, in: bounds)
        context.endPDFPage()
        context.closePDF()
        let pdf = try Data(contentsOf: file)

        let attachment = try await DocumentService.importDocument(from: file, in: folder)
        defer { try? DocumentService.remove(attachment, in: folder) }
        let text = attachment.text.uppercased()
        XCTAssertEqual(attachment.pageCount, 2)
        let first = try XCTUnwrap(text.range(of: "FOLLOWUP"), text)
        let second = try XCTUnwrap(text.range(of: "GLUCOSE"), text)
        XCTAssertLessThan(first.lowerBound, second.lowerBound)
        let exported = try DocumentService.originalURL(for: attachment, in: folder)
        XCTAssertEqual(try Data(contentsOf: exported), pdf)
    }

    @MainActor
    func testReadableImageWithoutTextRetainsOriginal() async throws {
        let folder = try temporaryFolder()
        let file = folder.appendingPathComponent("影像.png")
        try writePNG(try imageFixture(blank: true), to: file)
        let bytes = try Data(contentsOf: file)

        let attachment = try await DocumentService.importDocument(from: file, in: folder)
        defer { try? DocumentService.remove(attachment, in: folder) }
        XCTAssertEqual(attachment.text, "")
        XCTAssertEqual(attachment.pageCount, 1)
        XCTAssertEqual(try Data(contentsOf: DocumentService.originalURL(for: attachment, in: folder)), bytes)
    }

    func testFailedImportsLeaveNoNewOriginals() async throws {
        let folder = try temporaryFolder()
        let originals = try ArchivePaths.attachmentsDirectory(in: folder)
        let before = try FileManager.default.contentsOfDirectory(atPath: originals.path)
        for (name, contents) in [("empty.txt", "  \n  "), ("broken.pdf", "This is not a PDF")] {
            let file = folder.appendingPathComponent(name)
            try Data(contents.utf8).write(to: file)
            do {
                let unexpected = try await DocumentService.importDocument(from: file, in: folder)
                try DocumentService.remove(unexpected, in: folder)
                XCTFail("不应成功导入 \(name)")
            } catch {
                XCTAssertFalse(error.localizedDescription.isEmpty)
            }
            XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        }
        let after = try FileManager.default.contentsOfDirectory(atPath: originals.path)
        XCTAssertEqual(Set(after), Set(before))
    }

    private func imageFixture(blank: Bool = false) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 800, height: 400, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
        ))
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 800, height: 400))
        if !blank { draw("GLUCOSE 123", in: context) }
        return try XCTUnwrap(context.makeImage())
    }

    private func draw(_ string: String, in context: CGContext) {
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica-Bold" as CFString, 82, nil),
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1)
        ]
        context.textPosition = CGPoint(x: 48, y: 165)
        let text = NSAttributedString(string: string, attributes: attributes)
        CTLineDraw(CTLineCreateWithAttributedString(text as CFAttributedString), context)
    }

    private func writePNG(_ image: CGImage, to file: URL) throws {
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(
            file as CFURL, UTType.png.identifier as CFString, 1, nil
        ))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
    }
}
