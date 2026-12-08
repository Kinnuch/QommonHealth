import UIKit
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
        let file = try temporaryFolder().appendingPathComponent("随访记录.txt")
        let bytes = Data("复查记录\nReview on Friday.".utf8)
        try bytes.write(to: file)

        let attachment = try await DocumentService.importDocument(from: file)
        defer { try? DocumentService.remove(attachment) }
        XCTAssertEqual(attachment.text, "复查记录\nReview on Friday.")
        XCTAssertEqual(attachment.pageCount, 1)
        let original = try DocumentService.originalURL(for: attachment)
        XCTAssertEqual(attachment.originalName, "随访记录.txt")
        XCTAssertEqual(try Data(contentsOf: original), bytes)
    }

    @MainActor
    func testImageIsRecognizedLocally() async throws {
        let file = try temporaryFolder().appendingPathComponent("scan.png")
        let image = printedScan()
        try XCTUnwrap(image.pngData()).write(to: file)

        let attachment = try await DocumentService.importDocument(from: file)
        defer { try? DocumentService.remove(attachment) }
        XCTAssertTrue(attachment.text.uppercased().contains("GLUCOSE"), attachment.text)
        XCTAssertEqual(attachment.pageCount, 1)
    }

    @MainActor
    func testMixedPDFUsesTextLayerAndRecognizesScannedPage() async throws {
        let file = try temporaryFolder().appendingPathComponent("report.pdf")
        let bounds = CGRect(x: 0, y: 0, width: 800, height: 400)
        let scan = printedScan()
        let pdf = UIGraphicsPDFRenderer(bounds: bounds).pdfData { context in
            context.beginPage()
            ("FOLLOWUP" as NSString).draw(at: CGPoint(x: 40, y: 100), withAttributes: [
                .font: UIFont.systemFont(ofSize: 60),
                .foregroundColor: UIColor.black
            ])
            context.beginPage()
            scan.draw(in: bounds)
        }
        try pdf.write(to: file)

        let attachment = try await DocumentService.importDocument(from: file)
        defer { try? DocumentService.remove(attachment) }
        let text = attachment.text.uppercased()
        XCTAssertEqual(attachment.pageCount, 2)
        let first = try XCTUnwrap(text.range(of: "FOLLOWUP"), text)
        let second = try XCTUnwrap(text.range(of: "GLUCOSE"), text)
        XCTAssertLessThan(first.lowerBound, second.lowerBound)
        let exported = try DocumentService.originalURL(for: attachment)
        XCTAssertEqual(try Data(contentsOf: exported), pdf)
    }

    @MainActor
    func testReadableImageWithoutTextRetainsOriginal() async throws {
        let file = try temporaryFolder().appendingPathComponent("影像.png")
        let size = CGSize(width: 600, height: 400)
        let image = UIGraphicsImageRenderer(size: size).image { context in
            context.cgContext.setFillColor(UIColor.white.cgColor)
            context.cgContext.fill(CGRect(origin: .zero, size: size))
        }
        let bytes = try XCTUnwrap(image.pngData())
        try bytes.write(to: file)

        let attachment = try await DocumentService.importDocument(from: file)
        defer { try? DocumentService.remove(attachment) }
        XCTAssertEqual(attachment.text, "")
        XCTAssertEqual(attachment.pageCount, 1)
        XCTAssertEqual(try Data(contentsOf: DocumentService.originalURL(for: attachment)), bytes)
    }

    func testFailedImportsLeaveNoNewOriginals() async throws {
        let folder = try temporaryFolder()
        let originals = try ArchivePaths.attachmentsDirectory()
        let before = try FileManager.default.contentsOfDirectory(atPath: originals.path)
        for (name, contents) in [("empty.txt", "  \n  "), ("broken.pdf", "This is not a PDF")] {
            let file = folder.appendingPathComponent(name)
            try Data(contents.utf8).write(to: file)
            do {
                let unexpected = try await DocumentService.importDocument(from: file)
                try DocumentService.remove(unexpected)
                XCTFail("不应成功导入 \(name)")
            } catch {
                XCTAssertFalse(error.localizedDescription.isEmpty)
            }
            XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        }
        let after = try FileManager.default.contentsOfDirectory(atPath: originals.path)
        XCTAssertEqual(Set(after), Set(before))
    }

    @MainActor
    private func printedScan() -> UIImage {
        let size = CGSize(width: 800, height: 400)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            context.cgContext.setFillColor(UIColor.white.cgColor)
            context.cgContext.fill(CGRect(origin: .zero, size: size))
            ("GLUCOSE 123" as NSString).draw(at: CGPoint(x: 48, y: 135), withAttributes: [
                .font: UIFont.systemFont(ofSize: 82, weight: .bold),
                .foregroundColor: UIColor.black
            ])
        }
    }
}
