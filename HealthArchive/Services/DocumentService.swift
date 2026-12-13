import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import Vision

typealias ImportedDocument = ArchiveAttachment

enum DocumentService {
    static let supportedTypes: [UTType] = [.pdf, .image, .plainText]

    static func importDocument(from source: URL, in directory: URL? = nil) async throws -> ImportedDocument {
        let work = Task.detached(priority: .userInitiated) { try importFile(at: source, in: directory) }
        return try await withTaskCancellationHandler {
            try await work.value
        } onCancel: {
            work.cancel()
        }
    }

    static func originalURL(for document: ImportedDocument, in directory: URL? = nil) throws -> URL {
        let url = try ArchivePaths.fileURL(for: document.storedName, in: directory)
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              values.isRegularFile == true, values.isSymbolicLink != true else {
            throw ImportError.missingOriginal
        }
        return url
    }

    static func remove(_ document: ImportedDocument, in directory: URL? = nil) throws {
        let source = try ArchivePaths.fileURL(for: document.storedName, in: directory)
        if FileManager.default.fileExists(atPath: source.path) {
            try FileManager.default.removeItem(at: source)
        }
    }

    private static func importFile(at source: URL, in directory: URL?) throws -> ImportedDocument {
        try Task.checkCancellation()
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }

        let resourceType = try? source.resourceValues(forKeys: [.contentTypeKey]).contentType
        let candidates = [resourceType, UTType(filenameExtension: source.pathExtension)].compactMap { $0 }
        guard let type = candidates.first(where: { candidate in
            supportedTypes.contains { candidate.conforms(to: $0) }
        }) else { throw ImportError.unsupported }

        let id = UUID()
        let storedName = "\(id.uuidString).\(type.preferredFilenameExtension ?? "data")"
        let destination = try ArchivePaths.fileURL(for: storedName, in: directory)
        do {
            try coordinatedCopy(from: source, to: destination)
            try FileManager.default.setAttributes(ArchivePaths.fileAttributes,
                                                  ofItemAtPath: destination.path)
            try Task.checkCancellation()
            let pages: [String]
            if type.conforms(to: .pdf) {
                pages = try extractPDF(at: destination)
            } else if type.conforms(to: .image) {
                pages = try extractImage(at: destination)
            } else {
                var encoding = String.Encoding.utf8
                pages = [try String(contentsOf: destination, usedEncoding: &encoding)]
            }
            try Task.checkCancellation()
            let text = pages.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }.joined(separator: "\n\n")
            if type.conforms(to: .plainText), text.isEmpty { throw ImportError.emptyText }
            return ImportedDocument(id: id, originalName: source.lastPathComponent,
                                    storedName: storedName, text: text, pageCount: pages.count)
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
    }

    private static func coordinatedCopy(from source: URL, to destination: URL) throws {
        var coordinationError: NSError?
        var copy: Result<Void, Error>?
        NSFileCoordinator().coordinate(readingItemAt: source, options: .withoutChanges,
                                      error: &coordinationError) { readableURL in
            copy = Result {
                let values = try readableURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                guard values.isRegularFile == true, values.isSymbolicLink != true
                else { throw ImportError.unsupported }
                try FileManager.default.copyItem(at: readableURL, to: destination)
            }
        }
        if let coordinationError { throw coordinationError }
        guard let copy else { throw ImportError.unreadable }
        try copy.get()
    }

    private static func extractImage(at url: URL) throws -> [String] {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetCount(source) > 0 else { throw ImportError.unreadable }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 3200
        ]
        return try (0..<CGImageSourceGetCount(source)).map { index in
            try Task.checkCancellation()
            return try autoreleasepool {
                guard let image = CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary)
                else { throw ImportError.unreadable }
                return try recognize(image)
            }
        }
    }

    private static func extractPDF(at url: URL) throws -> [String] {
        guard let pdf = PDFDocument(url: url) else { throw ImportError.unreadable }
        guard !pdf.isLocked else { throw ImportError.lockedPDF }
        guard pdf.pageCount > 0 else { throw ImportError.unreadable }
        return try (0..<pdf.pageCount).map { index in
            try Task.checkCancellation()
            return try autoreleasepool {
                guard let page = pdf.page(at: index) else { throw ImportError.unreadable }
                if let embedded = page.string?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !embedded.isEmpty { return embedded }
                guard let reference = page.pageRef else { throw ImportError.unreadable }
                return try recognize(render(reference))
            }
        }
    }

    /// Bound page memory while preserving the PDF crop box and display rotation.
    private static func render(_ page: CGPDFPage) throws -> CGImage {
        let box = page.getBoxRect(.cropBox).standardized
        guard box.width.isFinite, box.height.isFinite, box.width > 0, box.height > 0
        else { throw ImportError.unreadable }
        let longest = max(box.width, box.height)
        let rotated = page.rotationAngle % 180 != 0
        let width = max(1, Int(ceil((rotated ? box.height : box.width) / longest * 3000)))
        let height = max(1, Int(ceil((rotated ? box.width : box.height) / longest * 3000)))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { throw ImportError.unreadable }
        let rectangle = CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height))
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(rectangle)
        context.concatenate(page.getDrawingTransform(.cropBox, rect: rectangle, rotate: 0,
                                                      preserveAspectRatio: true))
        context.drawPDFPage(page)
        guard let image = context.makeImage() else { throw ImportError.unreadable }
        return image
    }

    private static func recognize(_ image: CGImage) throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.usesLanguageCorrection = false
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
            .joined(separator: "\n")
    }

    private enum ImportError: LocalizedError {
        case unsupported, unreadable, lockedPDF, emptyText, missingOriginal

        var errorDescription: String? {
            switch self {
            case .unsupported: return "请选择图片、PDF 或纯文本文件。"
            case .unreadable: return "无法读取这份文件，请重新选择原件。"
            case .lockedPDF: return "这份 PDF 受密码保护，请解锁后重新导入。"
            case .emptyText: return "这份纯文本文件没有文字内容。"
            case .missingOriginal: return "找不到这份附件的原文件。"
            }
        }
    }
}
