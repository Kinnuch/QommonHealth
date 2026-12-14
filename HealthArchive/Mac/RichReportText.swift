#if os(macOS)
import AppKit
import CryptoKit
import SwiftUI

/// The report text remains ordinary searchable UTF-8. Only supported, explicit
/// attributes are persisted, with UTF-16 ranges matching AppKit selections.
struct ReportTextStyles: Codable {
    struct RGB: Codable, Equatable {
        let red: UInt8
        let green: UInt8
        let blue: UInt8

        init?(_ color: NSColor?) {
            guard let color, let rgb = color.usingColorSpace(.sRGB), rgb.alphaComponent > 0 else { return nil }
            func component(_ value: CGFloat) -> UInt8 {
                UInt8(clamping: Int((min(1, max(0, value)) * 255).rounded()))
            }
            red = component(rgb.redComponent)
            green = component(rgb.greenComponent)
            blue = component(rgb.blueComponent)
        }

        var color: NSColor {
            NSColor(srgbRed: CGFloat(red) / 255, green: CGFloat(green) / 255, blue: CGFloat(blue) / 255, alpha: 1)
        }
    }

    struct Run: Codable {
        let start: Int
        let length: Int
        let size: CGFloat?
        let bold: Bool
        let underline: Bool
        let ink: RGB?
        let highlight: RGB?

        var range: NSRange { NSRange(location: start, length: length) }
    }

    static let defaultSize: CGFloat = 14
    static let sizes: ClosedRange<CGFloat> = 9...72
    let digest: Data
    let runs: [Run]

    static func encode(_ string: NSAttributedString) -> Data? {
        var runs: [Run] = []
        string.enumerateAttributes(in: NSRange(location: 0, length: string.length)) { attributes, range, _ in
            let font = attributes[.font] as? NSFont
            let size = min(sizes.upperBound, max(sizes.lowerBound, font?.pointSize ?? defaultSize))
            let bold = font?.fontDescriptor.symbolicTraits.contains(.bold) == true
            let underline = (attributes[.underlineStyle] as? NSNumber)?.intValue ?? 0
            let color = attributes[.foregroundColor] as? NSColor
            let ink = color == .labelColor || color == .textColor ? nil : RGB(color)
            let highlight = RGB(attributes[.backgroundColor] as? NSColor)
            guard size != defaultSize || bold || underline != 0 || ink != nil || highlight != nil else { return }
            runs.append(Run(start: range.location, length: range.length, size: size == defaultSize ? nil : size,
                            bold: bold, underline: underline != 0, ink: ink, highlight: highlight))
        }
        guard !runs.isEmpty else { return nil }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let styles = Self(digest: Data(SHA256.hash(data: Data(string.string.utf8))), runs: runs)
        return try? encoder.encode(styles)
    }

    static func decode(_ data: Data?, for text: String) -> [Run] {
        guard let data, let styles = try? JSONDecoder().decode(Self.self, from: data),
              styles.digest == Data(SHA256.hash(data: Data(text.utf8))) else { return [] }
        let count = text.utf16.count
        var end = 0
        for run in styles.runs {
            guard run.start >= end, run.length > 0, run.length <= count - run.start,
                  sizes.contains(run.size ?? defaultSize) else { return [] }
            end = run.start + run.length
        }
        return styles.runs
    }

    static var defaults: [NSAttributedString.Key: Any] {
        [.font: NSFont.systemFont(ofSize: defaultSize), .foregroundColor: NSColor.labelColor]
    }

    static func attributed(_ text: String, styles: Data?) -> NSAttributedString {
        let string = NSMutableAttributedString(string: text, attributes: defaults)
        for run in decode(styles, for: text) {
            let font = NSFont.systemFont(ofSize: run.size ?? defaultSize, weight: run.bold ? .bold : .regular)
            string.addAttribute(.font, value: font, range: run.range)
            if run.underline {
                string.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: run.range)
            }
            if let ink = run.ink { string.addAttribute(.foregroundColor, value: ink.color, range: run.range) }
            if let highlight = run.highlight {
                string.addAttribute(.backgroundColor, value: highlight.color, range: run.range)
            }
        }
        return string
    }
}

/// SwiftUI measures the wrapped text, including mixed sizes, in a table cell or a full report.
struct RichReportText: View {
    let text: String
    let styles: Data?
    var baseFont: Font = .body
    var baseColor: Color = .primary

    var body: some View {
        Text(formatted)
            .font(baseFont)
            .foregroundStyle(baseColor)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var formatted: AttributedString {
        var result = AttributedString()
        let original = text as NSString
        var cursor = 0
        for run in ReportTextStyles.decode(styles, for: text) {
            if cursor < run.start {
                let gap = NSRange(location: cursor, length: run.start - cursor)
                result.append(AttributedString(original.substring(with: gap)))
            }
            var part = AttributedString(original.substring(with: run.range))
            let font = run.size.map { Font.system(size: $0) } ?? baseFont
            part.font = run.bold ? font.bold() : font
            if run.underline { part.underlineStyle = .single }
            if let color = run.ink { part.foregroundColor = Color(nsColor: color.color) }
            if let color = run.highlight { part.backgroundColor = Color(nsColor: color.color) }
            result.append(part)
            cursor = run.start + run.length
        }
        result.append(AttributedString(original.substring(from: cursor)))
        return result
    }
}

@MainActor
final class ReportFormatting: ObservableObject {
    private weak var editor: NSTextView?
    @Published private(set) var size = ReportTextStyles.defaultSize
    @Published private(set) var bold = false
    @Published private(set) var underline = false
    @Published private(set) var ink = NSColor.labelColor
    @Published private(set) var highlight = NSColor(srgbRed: 1, green: 0.88, blue: 0.43, alpha: 1)
    @Published private(set) var highlighted = false

    func focus(_ view: NSTextView) {
        editor = view
        let range = view.selectedRange()
        var attributes = view.typingAttributes
        if range.length > 0, let storage = view.textStorage, range.location < storage.length {
            attributes = storage.attributes(at: range.location, effectiveRange: nil)
        }
        let font = attributes[.font] as? NSFont
        size = font?.pointSize ?? ReportTextStyles.defaultSize
        bold = font?.fontDescriptor.symbolicTraits.contains(.bold) == true
        underline = ((attributes[.underlineStyle] as? NSNumber)?.intValue ?? 0) != 0
        ink = attributes[.foregroundColor] as? NSColor ?? .labelColor
        if let background = attributes[.backgroundColor] as? NSColor {
            highlight = background
            highlighted = true
        } else {
            highlighted = false
        }
    }

    func setSize(_ value: CGFloat) {
        guard ReportTextStyles.sizes.contains(value) else { return }
        change { attributes in
            let font = attributes[.font] as? NSFont
            let weight: NSFont.Weight = font?.fontDescriptor.symbolicTraits.contains(.bold) == true ? .bold : .regular
            attributes[.font] = NSFont.systemFont(ofSize: value, weight: weight)
        }
    }

    func toggleBold() {
        let weight: NSFont.Weight = bold ? .regular : .bold
        change { attributes in
            let size = (attributes[.font] as? NSFont)?.pointSize ?? ReportTextStyles.defaultSize
            attributes[.font] = NSFont.systemFont(ofSize: size, weight: weight)
        }
    }

    func toggleUnderline() {
        let turnOn = !underline
        change { $0[.underlineStyle] = turnOn ? NSUnderlineStyle.single.rawValue : nil }
    }

    func setInk(_ color: NSColor) { change { $0[.foregroundColor] = color } }
    func setHighlight(_ color: NSColor?) { change { $0[.backgroundColor] = color } }
    func reset() { change { $0 = ReportTextStyles.defaults } }

    private func change(_ transform: (inout [NSAttributedString.Key: Any]) -> Void) {
        guard let editor, let storage = editor.textStorage else { return }
        let range = editor.selectedRange()
        guard range.location <= storage.length, range.length <= storage.length - range.location else { return }
        if range.length == 0 {
            var typing = editor.typingAttributes
            transform(&typing)
            editor.typingAttributes = typing
        } else {
            editor.breakUndoCoalescing()
            guard editor.shouldChangeText(in: range, replacementString: nil) else { return }
            let old = storage.attributedSubstring(from: range)
            storage.beginEditing()
            old.enumerateAttributes(in: NSRange(location: 0, length: old.length)) { attributes, subrange, _ in
                var updated = attributes
                transform(&updated)
                let absolute = NSRange(location: range.location + subrange.location, length: subrange.length)
                storage.setAttributes(updated, range: absolute)
            }
            storage.endEditing()
            editor.didChangeText()
            editor.setSelectedRange(range)
        }
        focus(editor)
    }
}

struct ReportFormattingBar: View {
    @ObservedObject var formatting: ReportFormatting

    var body: some View {
        HStack(spacing: 10) {
            Menu {
                ForEach([9, 10, 11, 12, 13, 14, 15, 16, 18, 20, 22, 24, 28, 32, 36, 42, 48, 56, 64, 72], id: \.self) { size in
                    Button("\(size) 点") { formatting.setSize(CGFloat(size)) }
                }
            } label: {
                Text("\(Int(formatting.size))").monospacedDigit()
            }
            .frame(width: 56).help("字号").accessibilityIdentifier("reportSize")
            Button(action: formatting.toggleBold) {
                Image(systemName: "bold").frame(width: 17)
                    .foregroundStyle(formatting.bold ? MacTheme.accent : Color.primary)
            }
            .help("加粗").accessibilityLabel("加粗").accessibilityIdentifier("reportBold")
            Button(action: formatting.toggleUnderline) {
                Image(systemName: "underline").frame(width: 17)
                    .foregroundStyle(formatting.underline ? MacTheme.accent : Color.primary)
            }
            .help("下划线").accessibilityLabel("下划线").accessibilityIdentifier("reportUnderline")
            Divider().frame(height: 16)
            ColorPicker("文字颜色", selection: Binding(
                get: { Color(nsColor: formatting.ink) },
                set: { formatting.setInk(NSColor($0)) }
            ), supportsOpacity: false)
            .labelsHidden().help("文字颜色").accessibilityIdentifier("reportColor")
            Button {
                formatting.setHighlight(formatting.highlighted ? nil : formatting.highlight)
            } label: {
                Image(systemName: "highlighter")
                    .foregroundStyle(formatting.highlighted ? MacTheme.accent : Color.primary)
            }
            .help(formatting.highlighted ? "取消高亮" : "添加高亮")
            .accessibilityLabel("高亮").accessibilityIdentifier("reportHighlight")
            ColorPicker("高亮颜色", selection: Binding(
                get: { Color(nsColor: formatting.highlight) },
                set: { formatting.setHighlight(NSColor($0)) }
            ), supportsOpacity: false)
            .labelsHidden().help("高亮颜色").accessibilityIdentifier("reportHighlightColor")
            Button(action: formatting.reset) {
                Image(systemName: "textformat").frame(width: 17)
            }
            .help("清除格式").accessibilityLabel("清除格式").accessibilityIdentifier("reportReset")
        }
        .buttonStyle(.borderless)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct RichReportEditor: NSViewRepresentable {
    @Binding var text: String
    @Binding var styles: Data?
    let formatting: ReportFormatting
    let identifier: String

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        guard let view = scroll.documentView as? NSTextView else { return scroll }
        scroll.borderType = .bezelBorder
        scroll.autohidesScrollers = true
        view.isRichText = true
        view.allowsUndo = true
        view.importsGraphics = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.textContainerInset = NSSize(width: 3, height: 4)
        view.setAccessibilityIdentifier(identifier)
        context.coordinator.load(view)
        view.delegate = context.coordinator
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        guard let view = scroll.documentView as? NSTextView, !view.hasMarkedText() else { return }
        view.setAccessibilityIdentifier(identifier)
        if view.string != text || coordinator.lastStyles != styles {
            coordinator.load(view)
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: RichReportEditor
        var lastStyles: Data?
        private var loading = false

        init(_ parent: RichReportEditor) { self.parent = parent }

        func load(_ view: NSTextView) {
            loading = true
            defer { loading = false }
            lastStyles = parent.styles
            view.textStorage?.setAttributedString(ReportTextStyles.attributed(parent.text, styles: lastStyles))
            view.typingAttributes = ReportTextStyles.defaults
        }

        func textDidChange(_ notification: Notification) {
            guard !loading, let view = notification.object as? NSTextView, let storage = view.textStorage else { return }
            lastStyles = ReportTextStyles.encode(storage)
            parent.text = storage.string
            parent.styles = lastStyles
            parent.formatting.focus(view)
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard !loading, let view = notification.object as? NSTextView,
                  view.window?.firstResponder === view else { return }
            parent.formatting.focus(view)
        }

        func textDidBeginEditing(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            parent.formatting.focus(view)
        }
    }
}
#endif
