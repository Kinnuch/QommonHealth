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

    @MainActor
    func testColorHSBRoundTripMatchesSRGB() async throws {
        for preset in ReportFormatting.highlightPresets + ReportFormatting.inkPresets {
            let hsb = ReportColorHSB(preset.color)
            let original = try XCTUnwrap(ReportTextStyles.RGB(preset.color))
            let roundTripped = try XCTUnwrap(ReportTextStyles.RGB(hsb.nsColor))
            XCTAssertEqual(Int(original.red), Int(roundTripped.red), accuracy: 1)
            XCTAssertEqual(Int(original.green), Int(roundTripped.green), accuracy: 1)
            XCTAssertEqual(Int(original.blue), Int(roundTripped.blue), accuracy: 1)
        }
    }

    @MainActor
    func testConfirmColorThenDragSelectAppliesHighlightAndInkWithoutOverwritingChosenColor() async throws {
        let text = "乳腺超声检查正常，建议半年复查"
        let editor = ReportTextView(frame: NSRect(x: 0, y: 0, width: 320, height: 120))
        editor.isRichText = true
        editor.textStorage?.setAttributedString(ReportTextStyles.attributed(text, styles: nil))
        let storage = try XCTUnwrap(editor.textStorage)
        let controls = ReportFormatting()

        // Confirm highlight BEFORE focusing any editor.
        let green = ReportFormatting.highlightPresets[1].color
        controls.confirmHighlight(green)
        XCTAssertEqual(controls.brush, .highlight)
        XCTAssertEqual(ReportTextStyles.RGB(controls.highlight), ReportTextStyles.RGB(green))

        // Drag-select first phrase; mid-drag focus must not clobber the chosen color.
        let firstRange = (text as NSString).range(of: "超声检查")
        editor.setSelectedRange(firstRange)
        controls.focus(editor)
        XCTAssertEqual(ReportTextStyles.RGB(controls.highlight), ReportTextStyles.RGB(green))
        controls.handlePointerSelectionFinished(in: editor, at: .zero)
        XCTAssertEqual(editor.selectedRange().length, 0)
        XCTAssertNil(editor.typingAttributes[.backgroundColor])
        XCTAssertEqual(
            ReportTextStyles.RGB(storage.attribute(.backgroundColor, at: firstRange.location, effectiveRange: nil) as? NSColor),
            ReportTextStyles.RGB(green)
        )
        XCTAssertNil(storage.attribute(.backgroundColor, at: 0, effectiveRange: nil))

        // Brush stays active for consecutive drag-selections, and trims trailing newlines.
        let lineWithNewline = "检查日期：2024-11-02\n检查内容：超声检查"
        editor.textStorage?.setAttributedString(ReportTextStyles.attributed(lineWithNewline, styles: nil))
        let firstLinePlusNewline = NSRange(location: 0, length: ("检查日期：2024-11-02\n" as NSString).length)
        editor.setSelectedRange(firstLinePlusNewline)
        controls.handlePointerSelectionFinished(in: editor, at: .zero)
        let newlineIndex = firstLinePlusNewline.length - 1
        XCTAssertEqual(
            ReportTextStyles.RGB(storage.attribute(.backgroundColor, at: newlineIndex - 1, effectiveRange: nil) as? NSColor),
            ReportTextStyles.RGB(green)
        )
        XCTAssertNil(storage.attribute(.backgroundColor, at: newlineIndex, effectiveRange: nil))
        XCTAssertEqual(editor.selectedRange().location, newlineIndex)

        // Restore original text and test ink brush on consecutive selection.
        editor.textStorage?.setAttributedString(ReportTextStyles.attributed(text, styles: nil))
        controls.confirmHighlight(green)
        editor.setSelectedRange(firstRange)
        controls.handlePointerSelectionFinished(in: editor, at: .zero)
        let secondRange = (text as NSString).range(of: "半年复查")
        editor.setSelectedRange(secondRange)
        controls.handlePointerSelectionFinished(in: editor, at: .zero)
        XCTAssertEqual(
            ReportTextStyles.RGB(storage.attribute(.backgroundColor, at: secondRange.location, effectiveRange: nil) as? NSColor),
            ReportTextStyles.RGB(green)
        )

        // Confirm text color, then drag-select text to apply ink without removing existing highlight.
        let blue = ReportFormatting.inkPresets[2].color
        controls.confirmInk(blue)
        XCTAssertEqual(controls.brush, .ink)
        editor.setSelectedRange(firstRange)
        controls.focus(editor)
        XCTAssertEqual(ReportTextStyles.RGB(controls.ink), ReportTextStyles.RGB(blue))
        controls.handlePointerSelectionFinished(in: editor, at: .zero)
        XCTAssertEqual(editor.selectedRange().length, 0)
        XCTAssertEqual(
            ReportTextStyles.RGB(storage.attribute(.foregroundColor, at: firstRange.location, effectiveRange: nil) as? NSColor),
            ReportTextStyles.RGB(blue)
        )
        XCTAssertEqual(
            ReportTextStyles.RGB(storage.attribute(.backgroundColor, at: firstRange.location, effectiveRange: nil) as? NSColor),
            ReportTextStyles.RGB(green)
        )
        XCTAssertTrue(controls.stopBrush())
        XCTAssertNil(controls.brush)
    }

    @MainActor
    func testQuickClearHighlightWorksForSelectionDragAndSingleClick() async throws {
        let text = "左侧结节复查记录清晰"
        let editor = ReportTextView(frame: NSRect(x: 0, y: 0, width: 320, height: 120))
        editor.isRichText = true
        editor.textStorage?.setAttributedString(ReportTextStyles.attributed(text, styles: nil))
        let storage = try XCTUnwrap(editor.textStorage)
        let controls = ReportFormatting()
        let yellow = ReportFormatting.defaultHighlight

        // Highlight two phrases and bold part of the first one.
        let first = (text as NSString).range(of: "左侧结节")
        let second = (text as NSString).range(of: "复查记录")
        storage.addAttribute(.backgroundColor, value: yellow, range: first)
        storage.addAttribute(.font, value: NSFont.boldSystemFont(ofSize: 16), range: NSRange(location: 0, length: 2))
        storage.addAttribute(.backgroundColor, value: yellow, range: second)

        // 1) Quick clear on an existing selection removes only that highlight and preserves bold.
        let partial = NSRange(location: 0, length: 2)
        editor.setSelectedRange(partial)
        controls.focus(editor)
        controls.quickClearHighlight()
        XCTAssertNil(storage.attribute(.backgroundColor, at: 0, effectiveRange: nil))
        let preservedFont = try XCTUnwrap(storage.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
        XCTAssertTrue(preservedFont.fontDescriptor.symbolicTraits.contains(.bold))
        XCTAssertNotNil(storage.attribute(.backgroundColor, at: 2, effectiveRange: nil))

        // 2) Quick clear with no selection activates clearHighlight brush mode.
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        controls.focus(editor)
        controls.quickClearHighlight()
        XCTAssertEqual(controls.brush, .clearHighlight)

        // Dragging over a subrange clears only that subrange.
        let subSecond = NSRange(location: second.location, length: 2)
        editor.setSelectedRange(subSecond)
        controls.handlePointerSelectionFinished(in: editor, at: .zero)
        XCTAssertNil(storage.attribute(.backgroundColor, at: second.location, effectiveRange: nil))
        XCTAssertNotNil(storage.attribute(.backgroundColor, at: second.location + 2, effectiveRange: nil))

        // Clicking a highlighted character clears its full contiguous highlighted run.
        let layoutManager = try XCTUnwrap(editor.layoutManager)
        let container = try XCTUnwrap(editor.textContainer)
        layoutManager.ensureLayout(for: container)
        let glyph = layoutManager.glyphRange(forCharacterRange: NSRange(location: 2, length: 1), actualCharacterRange: nil)
        let rect = layoutManager.boundingRect(forGlyphRange: glyph, in: container)
        let clickPoint = NSPoint(x: rect.midX + editor.textContainerOrigin.x,
                                 y: rect.midY + editor.textContainerOrigin.y)
        editor.setSelectedRange(NSRange(location: 2, length: 0))
        controls.handlePointerSelectionFinished(in: editor, at: clickPoint)
        XCTAssertNil(storage.attribute(.backgroundColor, at: 2, effectiveRange: nil))
        XCTAssertNil(storage.attribute(.backgroundColor, at: 3, effectiveRange: nil))

        // Clicking quickClearHighlight again with no selection exits brush mode.
        controls.quickClearHighlight()
        XCTAssertNil(controls.brush)
    }
}
#endif
