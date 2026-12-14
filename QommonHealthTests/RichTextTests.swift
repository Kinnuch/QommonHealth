#if os(macOS)
import AppKit
import SwiftUI
import XCTest
@testable import QommonHealth

final class RichTextTests: XCTestCase {
    @MainActor
    func testMixedStylesRoundTripWithoutChangingTextOrOtherRanges() async throws {
        let text = "初诊 🩺\n检查内容和复查意见"
        let source = NSMutableAttributedString(attributedString: ReportTextStyles.attributed(text, styles: nil))
        XCTAssertNil(ReportTextStyles.encode(source))
        let selected = (text as NSString).range(of: "检查内容")
        source.addAttributes([
            .font: NSFont.boldSystemFont(ofSize: 22),
            .foregroundColor: NSColor(srgbRed: 0.2, green: 0.4, blue: 0.8, alpha: 1),
            .backgroundColor: NSColor.yellow,
            .underlineStyle: NSUnderlineStyle.single.rawValue
        ], range: selected)
        let stored = try XCTUnwrap(ReportTextStyles.encode(source))
        let restored = ReportTextStyles.attributed(text, styles: stored)
        XCTAssertEqual(restored.string, text)
        let styled = restored.attributes(at: selected.location, effectiveRange: nil)
        let font = try XCTUnwrap(styled[.font] as? NSFont)
        XCTAssertTrue(font.fontDescriptor.symbolicTraits.contains(.bold))
        XCTAssertEqual(font.pointSize, 22)
        let color = try XCTUnwrap((styled[.foregroundColor] as? NSColor)?.usingColorSpace(.sRGB))
        XCTAssertEqual(color.blueComponent, 0.8, accuracy: 0.005)
        XCTAssertNotNil(styled[.backgroundColor])
        XCTAssertEqual(styled[.underlineStyle] as? Int, NSUnderlineStyle.single.rawValue)
        XCTAssertNil(restored.attribute(.backgroundColor, at: selected.location - 1, effectiveRange: nil))
        XCTAssertNil(restored.attribute(.backgroundColor, at: NSMaxRange(selected), effectiveRange: nil))
        XCTAssertEqual(ReportTextStyles.encode(restored), stored)
        let view = NSHostingView(rootView: RichReportText(text: text, styles: stored).frame(width: 180))
        XCTAssertGreaterThan(view.fittingSize.height, 25)
    }

    @MainActor
    func testInvalidAndStaleDataFallBackToPlainText() async throws {
        let text = "ABCD"
        let source = NSAttributedString(string: text, attributes: [.font: NSFont.boldSystemFont(ofSize: 18)])
        let stored = try XCTUnwrap(ReportTextStyles.encode(source))
        XCTAssertTrue(ReportTextStyles.decode(stored, for: "DEFG").isEmpty)
        XCTAssertTrue(ReportTextStyles.decode(Data([0x00, 0xff]), for: text).isEmpty)
        let original = try JSONDecoder().decode(ReportTextStyles.self, from: stored)
        let bad = ReportTextStyles.Run(start: Int.max, length: 2, size: 18,
                                       bold: true, underline: false, ink: nil, highlight: nil)
        let invalid = try JSONEncoder().encode(ReportTextStyles(digest: original.digest, runs: [bad]))
        XCTAssertNil(ReportTextStyles.encode(ReportTextStyles.attributed(text, styles: invalid)))
    }

    @MainActor
    func testToolbarChangesSelectionOnlyAndSupportsTypingAttributes() async throws {
        let text = "原文保留"
        let editor = NSTextView(frame: NSRect(x: 0, y: 0, width: 240, height: 100))
        editor.isRichText = true
        editor.textStorage?.setAttributedString(ReportTextStyles.attributed(text, styles: nil))
        let selected = (text as NSString).range(of: "原文")
        editor.setSelectedRange(selected)
        let controls = ReportFormatting()
        controls.focus(editor)
        controls.setSize(24)
        controls.toggleBold()
        controls.setInk(.systemRed)
        controls.setHighlight(.yellow)
        controls.toggleUnderline()
        let storage = try XCTUnwrap(editor.textStorage)
        let saved = try XCTUnwrap(ReportTextStyles.encode(storage))
        let runs = ReportTextStyles.decode(saved, for: text)
        XCTAssertEqual(runs.map(\.range), [selected])
        let run = try XCTUnwrap(runs.first)
        XCTAssertEqual(run.size, 24)
        XCTAssertTrue(run.bold)
        XCTAssertTrue(run.underline)
        XCTAssertNotNil(run.ink)
        XCTAssertNotNil(run.highlight)
        controls.setHighlight(nil)
        XCTAssertNil(storage.attribute(.backgroundColor, at: 0, effectiveRange: nil))
        XCTAssertEqual(storage.string, text)
        controls.reset()
        XCTAssertNil(ReportTextStyles.encode(storage))
        editor.setSelectedRange(NSRange(location: storage.length, length: 0))
        controls.focus(editor)
        controls.setSize(20)
        controls.toggleBold()
        let font = try XCTUnwrap(editor.typingAttributes[.font] as? NSFont)
        XCTAssertEqual(font.pointSize, 20)
        XCTAssertTrue(font.fontDescriptor.symbolicTraits.contains(.bold))
        XCTAssertNil(ReportTextStyles.encode(storage))
    }
}
#endif
