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

struct ReportColorHSB: Equatable {
    var hue: CGFloat
    var saturation: CGFloat
    var brightness: CGFloat

    init(hue: CGFloat, saturation: CGFloat, brightness: CGFloat) {
        self.hue = ((hue.truncatingRemainder(dividingBy: 1)) + 1).truncatingRemainder(dividingBy: 1)
        self.saturation = min(1, max(0, saturation))
        self.brightness = min(1, max(0, brightness))
    }

    init(_ color: NSColor) {
        let rgb = color.usingColorSpace(.sRGB) ?? NSColor(srgbRed: 1, green: 0.88, blue: 0.43, alpha: 1)
        let r = min(1, max(0, rgb.redComponent))
        let g = min(1, max(0, rgb.greenComponent))
        let b = min(1, max(0, rgb.blueComponent))
        let maxC = max(r, max(g, b))
        let minC = min(r, min(g, b))
        let delta = maxC - minC
        brightness = maxC
        saturation = maxC == 0 ? 0 : delta / maxC
        if delta == 0 {
            hue = 0
        } else if maxC == r {
            var value = (g - b) / delta
            if value < 0 { value += 6 }
            hue = value / 6
        } else if maxC == g {
            hue = ((b - r) / delta + 2) / 6
        } else {
            hue = ((r - g) / delta + 4) / 6
        }
    }

    var nsColor: NSColor {
        let h = ((hue.truncatingRemainder(dividingBy: 1)) + 1).truncatingRemainder(dividingBy: 1)
        let s = min(1, max(0, saturation))
        let v = min(1, max(0, brightness))
        let sector = Int(floor(h * 6)) % 6
        let fraction = h * 6 - floor(h * 6)
        let p = v * (1 - s)
        let q = v * (1 - fraction * s)
        let t = v * (1 - (1 - fraction) * s)
        let (r, g, b): (CGFloat, CGFloat, CGFloat)
        switch sector {
        case 0: (r, g, b) = (v, t, p)
        case 1: (r, g, b) = (q, v, p)
        case 2: (r, g, b) = (p, v, t)
        case 3: (r, g, b) = (p, q, v)
        case 4: (r, g, b) = (t, p, v)
        default: (r, g, b) = (v, p, q)
        }
        return NSColor(srgbRed: r, green: g, blue: b, alpha: 1)
    }

    var hexString: String {
        guard let rgb = ReportTextStyles.RGB(nsColor) else { return "#000000" }
        return String(format: "#%02X%02X%02X", rgb.red, rgb.green, rgb.blue)
    }
}

enum ReportBrush: Equatable {
    case ink
    case highlight
    case clearHighlight

    var hint: String {
        switch self {
        case .ink: return "框选即变色"
        case .highlight: return "框选即高亮"
        case .clearHighlight: return "框选/点按取消高亮"
        }
    }
}

@MainActor
final class ReportFormatting: ObservableObject {
    static let defaultInk = NSColor(srgbRed: 0.78, green: 0.16, blue: 0.16, alpha: 1)
    static let defaultHighlight = NSColor(srgbRed: 1, green: 0.88, blue: 0.43, alpha: 1)

    static let inkPresets: [(name: String, color: NSColor)] = [
        ("朱红", NSColor(srgbRed: 0.78, green: 0.16, blue: 0.16, alpha: 1)),
        ("墨绿", NSColor(srgbRed: 0.05, green: 0.35, blue: 0.28, alpha: 1)),
        ("深蓝", NSColor(srgbRed: 0.11, green: 0.34, blue: 0.72, alpha: 1)),
        ("琥珀", NSColor(srgbRed: 0.77, green: 0.35, blue: 0.07, alpha: 1)),
        ("靛紫", NSColor(srgbRed: 0.42, green: 0.25, blue: 0.63, alpha: 1)),
        ("玫红", NSColor(srgbRed: 0.72, green: 0.16, blue: 0.42, alpha: 1)),
        ("深灰", NSColor(srgbRed: 0.35, green: 0.35, blue: 0.37, alpha: 1)),
        ("墨黑", NSColor(srgbRed: 0.11, green: 0.11, blue: 0.12, alpha: 1))
    ]

    static let highlightPresets: [(name: String, color: NSColor)] = [
        ("柔黄", NSColor(srgbRed: 1.00, green: 0.88, blue: 0.43, alpha: 1)),
        ("浅绿", NSColor(srgbRed: 0.72, green: 0.94, blue: 0.76, alpha: 1)),
        ("浅蓝", NSColor(srgbRed: 0.74, green: 0.89, blue: 1.00, alpha: 1)),
        ("浅粉", NSColor(srgbRed: 1.00, green: 0.79, blue: 0.85, alpha: 1)),
        ("浅橙", NSColor(srgbRed: 1.00, green: 0.84, blue: 0.65, alpha: 1)),
        ("浅紫", NSColor(srgbRed: 0.87, green: 0.80, blue: 1.00, alpha: 1)),
        ("薄荷", NSColor(srgbRed: 0.72, green: 0.95, blue: 0.90, alpha: 1)),
        ("暖灰", NSColor(srgbRed: 0.90, green: 0.90, blue: 0.92, alpha: 1))
    ]

    private weak var editor: NSTextView?
    @Published private(set) var size = ReportTextStyles.defaultSize
    @Published private(set) var bold = false
    @Published private(set) var underline = false
    @Published private(set) var ink = ReportFormatting.defaultInk
    @Published private(set) var highlight = ReportFormatting.defaultHighlight
    @Published private(set) var highlighted = false
    @Published private(set) var brush: ReportBrush?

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
        highlighted = attributes[.backgroundColor] is NSColor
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

    func setInk(_ color: NSColor) {
        ink = color
        change { $0[.foregroundColor] = color }
    }

    func setHighlight(_ color: NSColor?) {
        if let color { highlight = color }
        change { $0[.backgroundColor] = color }
    }

    func confirmInk(_ color: NSColor) {
        ink = color
        brush = .ink
        applyToActiveSelectionIfPresent(resetInkTyping: true) { $0[.foregroundColor] = color }
    }

    func confirmHighlight(_ color: NSColor) {
        highlight = color
        brush = .highlight
        applyToActiveSelectionIfPresent(clearBackgroundTyping: true) { $0[.backgroundColor] = color }
    }

    func resetInkToDefault() {
        if brush == .ink { brush = nil }
        guard let editor, isActivelyFocused(editor) else { return }
        let range = editor.selectedRange()
        if range.length > 0 {
            applyToRange(range, in: editor, collapseSelection: false) { $0[.foregroundColor] = NSColor.labelColor }
        } else {
            var typing = editor.typingAttributes
            typing[.foregroundColor] = NSColor.labelColor
            editor.typingAttributes = typing
            focus(editor)
        }
    }

    func quickClearHighlight() {
        if let editor, isActivelyFocused(editor), editor.selectedRange().length > 0 {
            applyToRange(editor.selectedRange(), in: editor, collapseSelection: true, clearBackgroundTyping: true) {
                $0[.backgroundColor] = nil
            }
            if brush == .clearHighlight { brush = nil }
            return
        }
        brush = brush == .clearHighlight ? nil : .clearHighlight
    }

    @discardableResult
    func stopBrush() -> Bool {
        guard brush != nil else { return false }
        brush = nil
        return true
    }

    func reset() {
        change { $0 = ReportTextStyles.defaults }
    }

    func clearHighlight(in range: NSRange, of view: NSTextView) {
        editor = view
        applyToRange(range, in: view, collapseSelection: true, clearBackgroundTyping: true) {
            $0[.backgroundColor] = nil
        }
    }

    func handlePointerSelectionFinished(in view: NSTextView, at point: NSPoint) {
        editor = view
        guard let brush else {
            focus(view)
            return
        }
        let range = view.selectedRange()
        switch brush {
        case .ink:
            guard range.length > 0 else {
                focus(view)
                return
            }
            let target = Self.trimmedBrushRange(range, in: view.string as NSString)
            let color = ink
            applyToRange(target, in: view, collapseSelection: true, resetInkTyping: true) {
                $0[.foregroundColor] = color
            }
        case .highlight:
            guard range.length > 0 else {
                focus(view)
                return
            }
            let target = Self.trimmedBrushRange(range, in: view.string as NSString)
            let color = highlight
            applyToRange(target, in: view, collapseSelection: true, clearBackgroundTyping: true) {
                $0[.backgroundColor] = color
            }
        case .clearHighlight:
            if range.length > 0 {
                applyToRange(range, in: view, collapseSelection: true, clearBackgroundTyping: true) {
                    $0[.backgroundColor] = nil
                }
            } else if let run = Self.highlightedRun(at: point, in: view) {
                applyToRange(run, in: view, collapseSelection: true, clearBackgroundTyping: true) {
                    $0[.backgroundColor] = nil
                }
            } else {
                focus(view)
            }
        }
    }

    static func highlightedRun(at point: NSPoint, in view: NSTextView) -> NSRange? {
        guard let storage = view.textStorage, storage.length > 0,
              let layoutManager = view.layoutManager,
              let container = view.textContainer else { return nil }
        layoutManager.ensureLayout(for: container)
        let containerPoint = NSPoint(
            x: point.x - view.textContainerOrigin.x,
            y: point.y - view.textContainerOrigin.y
        )
        var fraction: CGFloat = 0
        let glyphIndex = layoutManager.glyphIndex(for: containerPoint, in: container,
                                                  fractionOfDistanceThroughGlyph: &fraction)
        guard glyphIndex < layoutManager.numberOfGlyphs else { return nil }
        let glyphRect = layoutManager.boundingRect(forGlyphRange: NSRange(location: glyphIndex, length: 1),
                                                   in: container)
        guard glyphRect.insetBy(dx: -2, dy: -2).contains(containerPoint) else { return nil }
        let charIndex = layoutManager.characterIndexForGlyph(at: glyphIndex)
        return contiguousHighlightRange(around: charIndex, in: storage)
    }

    static func trimmedBrushRange(_ range: NSRange, in text: NSString) -> NSRange {
        guard range.location <= text.length, range.length > 0,
              range.length <= text.length - range.location else { return range }
        var length = range.length
        while length > 1 {
            let codeUnit = text.character(at: range.location + length - 1)
            if codeUnit == 0x000A || codeUnit == 0x000D {
                length -= 1
            } else {
                break
            }
        }
        return NSRange(location: range.location, length: length)
    }

    static func contiguousHighlightRange(around index: Int, in storage: NSTextStorage) -> NSRange? {
        guard index >= 0, index < storage.length,
              storage.attribute(.backgroundColor, at: index, effectiveRange: nil) != nil else { return nil }
        var start = index
        while start > 0, storage.attribute(.backgroundColor, at: start - 1, effectiveRange: nil) != nil {
            start -= 1
        }
        var end = index + 1
        while end < storage.length, storage.attribute(.backgroundColor, at: end, effectiveRange: nil) != nil {
            end += 1
        }
        return NSRange(location: start, length: end - start)
    }

    private func isActivelyFocused(_ view: NSTextView) -> Bool {
        guard let window = view.window else { return true }
        return window.firstResponder === view
    }

    private func applyToActiveSelectionIfPresent(clearBackgroundTyping: Bool = false,
                                                 resetInkTyping: Bool = false,
                                                 _ transform: (inout [NSAttributedString.Key: Any]) -> Void) {
        guard let editor, isActivelyFocused(editor) else { return }
        let range = editor.selectedRange()
        guard range.length > 0 else { return }
        applyToRange(range, in: editor, collapseSelection: true,
                     clearBackgroundTyping: clearBackgroundTyping,
                     resetInkTyping: resetInkTyping, transform)
    }

    private func applyToRange(_ range: NSRange, in view: NSTextView, collapseSelection: Bool,
                              clearBackgroundTyping: Bool = false, resetInkTyping: Bool = false,
                              _ transform: (inout [NSAttributedString.Key: Any]) -> Void) {
        guard let storage = view.textStorage,
              range.location <= storage.length,
              range.length > 0,
              range.length <= storage.length - range.location else { return }
        view.breakUndoCoalescing()
        guard view.shouldChangeText(in: range, replacementString: nil) else { return }
        let old = storage.attributedSubstring(from: range)
        storage.beginEditing()
        old.enumerateAttributes(in: NSRange(location: 0, length: old.length)) { attributes, subrange, _ in
            var updated = attributes
            transform(&updated)
            let absolute = NSRange(location: range.location + subrange.location, length: subrange.length)
            storage.setAttributes(updated, range: absolute)
        }
        storage.endEditing()
        view.didChangeText()
        if collapseSelection {
            view.setSelectedRange(NSRange(location: NSMaxRange(range), length: 0))
            if clearBackgroundTyping || resetInkTyping {
                var typing = view.typingAttributes
                if clearBackgroundTyping { typing[.backgroundColor] = nil }
                if resetInkTyping { typing[.foregroundColor] = NSColor.labelColor }
                view.typingAttributes = typing
            }
        } else {
            view.setSelectedRange(range)
        }
        if let layoutManager = view.layoutManager, let container = view.textContainer {
            let full = NSRange(location: 0, length: storage.length)
            layoutManager.invalidateDisplay(forCharacterRange: full)
            layoutManager.ensureLayout(for: container)
        }
        view.needsDisplay = true
        focus(view)
    }

    private func change(_ transform: (inout [NSAttributedString.Key: Any]) -> Void) {
        guard let editor, let storage = editor.textStorage else { return }
        let range = editor.selectedRange()
        guard range.location <= storage.length, range.length <= storage.length - range.location else { return }
        if range.length == 0 {
            var typing = editor.typingAttributes
            transform(&typing)
            editor.typingAttributes = typing
            focus(editor)
        } else {
            applyToRange(range, in: editor, collapseSelection: false, transform)
        }
    }
}

private struct ColorWheelView: View {
    @Binding var hue: CGFloat
    @Binding var saturation: CGFloat
    @Binding var brightness: CGFloat
    let size: CGFloat

    private static let spectrum: [Color] = (0...12).map { step in
        Color(nsColor: ReportColorHSB(hue: CGFloat(step) / 12, saturation: 1, brightness: 1).nsColor)
    }

    var body: some View {
        let radius = size / 2
        let angle = hue * 2 * .pi
        let markerX = radius + cos(angle) * saturation * radius
        let markerY = radius + sin(angle) * saturation * radius
        let selected = ReportColorHSB(hue: hue, saturation: saturation, brightness: brightness).nsColor
        let shade = min(0.72, max(0.0, 1.0 - Double(brightness)))

        ZStack {
            Circle()
                .fill(AngularGradient(gradient: Gradient(colors: Self.spectrum), center: .center))
                .overlay(
                    RadialGradient(gradient: Gradient(colors: [.white, .white.opacity(0)]),
                                   center: .center, startRadius: 0, endRadius: radius)
                        .clipShape(Circle())
                )
                .overlay(
                    Circle()
                        .fill(Color.black.opacity(shade))
                )
                .overlay(
                    Circle()
                        .stroke(Color.primary.opacity(0.14), lineWidth: 1)
                )
            Circle()
                .fill(Color(nsColor: selected))
                .frame(width: 14, height: 14)
                .overlay(Circle().stroke(Color.white, lineWidth: 2))
                .shadow(color: Color.black.opacity(0.35), radius: 2, y: 1)
                .position(x: markerX, y: markerY)
                .allowsHitTesting(false)
        }
        .frame(width: size, height: size)
        .contentShape(Circle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    let dx = value.location.x - radius
                    let dy = value.location.y - radius
                    var theta = atan2(dy, dx)
                    if theta < 0 { theta += 2 * .pi }
                    hue = theta / (2 * .pi)
                    saturation = min(1, hypot(dx, dy) / radius)
                    if brightness < 0.08 { brightness = 0.85 }
                }
        )
        .accessibilityIdentifier("colorWheel")
    }
}

private struct ReportColorPopover: View {
    enum Mode {
        case ink
        case highlight

        var title: String {
            switch self {
            case .ink: return "文字颜色"
            case .highlight: return "高亮颜色"
            }
        }

        var guidance: String {
            switch self {
            case .ink: return "确认后框选文字即可改变文字颜色"
            case .highlight: return "确认后框选文字即可添加背景高亮"
            }
        }

        @MainActor
        var presets: [(name: String, color: NSColor)] {
            switch self {
            case .ink: return ReportFormatting.inkPresets
            case .highlight: return ReportFormatting.highlightPresets
            }
        }
    }

    let mode: Mode
    let onConfirm: (NSColor) -> Void
    let onReset: () -> Void
    let onCancel: () -> Void

    @State private var hsb: ReportColorHSB

    init(mode: Mode, initialColor: NSColor, onConfirm: @escaping (NSColor) -> Void,
         onReset: @escaping () -> Void, onCancel: @escaping () -> Void) {
        self.mode = mode
        self.onConfirm = onConfirm
        self.onReset = onReset
        self.onCancel = onCancel
        _hsb = State(initialValue: ReportColorHSB(initialColor))
    }

    var body: some View {
        let previewColor = hsb.nsColor
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text(mode.title).font(.headline)
                Spacer()
                if mode == .highlight {
                    Text("示例文字")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.primary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color(nsColor: previewColor), in: RoundedRectangle(cornerRadius: 4))
                } else {
                    Text("示例文字")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color(nsColor: previewColor))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                }
            }
            HStack {
                Spacer()
                ColorWheelView(hue: $hsb.hue, saturation: $hsb.saturation,
                               brightness: $hsb.brightness, size: 158)
                    .padding(4)
                Spacer()
            }
            HStack(spacing: 8) {
                Image(systemName: "sun.max")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Slider(value: $hsb.brightness, in: 0.05...1.0)
                    .accessibilityIdentifier("colorBrightness")
                Text(hsb.hexString)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .frame(width: 58, alignment: .trailing)
            }
            HStack(spacing: 7) {
                ForEach(Array(mode.presets.enumerated()), id: \.offset) { index, preset in
                    let presetRGB = ReportTextStyles.RGB(preset.color)
                    let selected = presetRGB == ReportTextStyles.RGB(previewColor)
                    Button {
                        hsb = ReportColorHSB(preset.color)
                    } label: {
                        Circle()
                            .fill(Color(nsColor: preset.color))
                            .frame(width: 20, height: 20)
                            .overlay(
                                Circle()
                                    .stroke(selected ? MacTheme.accent : Color.primary.opacity(0.18),
                                            lineWidth: selected ? 2 : 0.8)
                            )
                    }
                    .buttonStyle(.plain)
                    .help(preset.name)
                    .accessibilityLabel(preset.name)
                    .accessibilityIdentifier("colorPreset-\(index)")
                }
            }
            Text(mode.guidance)
                .font(.caption)
                .foregroundStyle(.secondary)
            Divider()
            HStack(spacing: 8) {
                Button(mode == .highlight ? "取消高亮" : "默认色") {
                    onReset()
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier(mode == .highlight ? "popoverClearHighlight" : "popoverDefaultColor")
                Spacer()
                Button("取消") { onCancel() }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("colorPickerCancel")
                Button("确认") { onConfirm(previewColor) }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("colorPickerConfirm")
            }
        }
        .padding(14)
        .frame(width: 244)
    }
}

struct ReportFormattingBar: View {
    @ObservedObject var formatting: ReportFormatting
    @State private var showingInkPopover = false
    @State private var showingHighlightPopover = false

    var body: some View {
        HStack(spacing: 8) {
            Menu {
                ForEach([9, 10, 11, 12, 13, 14, 15, 16, 18, 20, 22, 24, 28, 32, 36, 42, 48, 56, 64, 72], id: \.self) { size in
                    Button("\(size) 点") { formatting.setSize(CGFloat(size)) }
                }
            } label: {
                Text("\(Int(formatting.size))").monospacedDigit()
            }
            .frame(width: 50).help("字号").accessibilityIdentifier("reportSize")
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
            Button {
                showingHighlightPopover = false
                showingInkPopover.toggle()
            } label: {
                VStack(spacing: 1) {
                    Text("A")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(formatting.brush == .ink ? MacTheme.accent : Color.primary)
                    RoundedRectangle(cornerRadius: 1)
                        .fill(Color(nsColor: formatting.ink))
                        .frame(width: 15, height: 3)
                        .overlay(RoundedRectangle(cornerRadius: 1).stroke(Color.primary.opacity(0.18), lineWidth: 0.5))
                }
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(formatting.brush == .ink ? MacTheme.accent.opacity(0.14) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 5))
            }
            .help("选择文字颜色，确认后框选文字即可变色")
            .accessibilityLabel("文字颜色")
            .accessibilityIdentifier("reportColor")
            .popover(isPresented: $showingInkPopover, arrowEdge: .bottom) {
                ReportColorPopover(
                    mode: .ink,
                    initialColor: formatting.ink,
                    onConfirm: { color in
                        showingInkPopover = false
                        formatting.confirmInk(color)
                    },
                    onReset: {
                        showingInkPopover = false
                        formatting.resetInkToDefault()
                    },
                    onCancel: { showingInkPopover = false }
                )
            }
            Button {
                showingInkPopover = false
                showingHighlightPopover.toggle()
            } label: {
                VStack(spacing: 1) {
                    Image(systemName: "highlighter")
                        .font(.system(size: 12))
                        .foregroundStyle(formatting.brush == .highlight ? MacTheme.accent : Color.primary)
                    RoundedRectangle(cornerRadius: 1)
                        .fill(Color(nsColor: formatting.highlight))
                        .frame(width: 15, height: 3)
                        .overlay(RoundedRectangle(cornerRadius: 1).stroke(Color.primary.opacity(0.18), lineWidth: 0.5))
                }
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(formatting.brush == .highlight ? MacTheme.accent.opacity(0.14) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 5))
            }
            .help("选择高亮颜色，确认后框选文字即可高亮")
            .accessibilityLabel("高亮")
            .accessibilityIdentifier("reportHighlight")
            .popover(isPresented: $showingHighlightPopover, arrowEdge: .bottom) {
                ReportColorPopover(
                    mode: .highlight,
                    initialColor: formatting.highlight,
                    onConfirm: { color in
                        showingHighlightPopover = false
                        formatting.confirmHighlight(color)
                    },
                    onReset: {
                        showingHighlightPopover = false
                        formatting.quickClearHighlight()
                    },
                    onCancel: { showingHighlightPopover = false }
                )
            }
            Button {
                showingInkPopover = false
                showingHighlightPopover = false
                formatting.quickClearHighlight()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "nosign")
                        .font(.system(size: 11))
                    Text("取消高亮")
                        .font(.system(size: 12))
                        .fixedSize()
                }
                .foregroundStyle(formatting.brush == .clearHighlight ? MacTheme.accent : Color.primary)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(formatting.brush == .clearHighlight ? MacTheme.accent.opacity(0.14) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 5))
            }
            .help("已选中文字时立即取消高亮；未选中时框选或点按高亮文字即可清除")
            .accessibilityLabel("取消高亮")
            .accessibilityIdentifier("reportClearHighlight")
            Button(action: formatting.reset) {
                Image(systemName: "textformat").frame(width: 17)
            }
            .help("清除格式").accessibilityLabel("清除格式").accessibilityIdentifier("reportReset")
            if let brush = formatting.brush {
                Button {
                    formatting.stopBrush()
                } label: {
                    HStack(spacing: 5) {
                        if brush != .clearHighlight {
                            Circle()
                                .fill(Color(nsColor: brush == .highlight ? formatting.highlight : formatting.ink))
                                .frame(width: 8, height: 8)
                                .overlay(Circle().stroke(Color.primary.opacity(0.25), lineWidth: 0.5))
                        }
                        Text(brush.hint)
                            .font(.system(size: 11, weight: .medium))
                            .fixedSize()
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .semibold))
                    }
                    .foregroundStyle(MacTheme.accent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(MacTheme.accent.opacity(0.12), in: Capsule())
                }
                .help("退出当前刷选模式（也可按 Esc）")
                .accessibilityLabel("退出刷选模式")
                .accessibilityIdentifier("reportBrushStatus")
            }
        }
        .buttonStyle(.borderless)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

final class ReportTextView: NSTextView {
    var onPointerSelectionFinished: (@MainActor (ReportTextView, NSPoint) -> Void)?
    var onCancelBrush: (@MainActor () -> Bool)?
    var onQuickClearHighlight: (@MainActor (ReportTextView, NSRange) -> Void)?
    var hasActiveBrush: (@MainActor () -> Bool)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        if hasActiveBrush?() == true { return true }
        return super.acceptsFirstMouse(for: event)
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        super.mouseDown(with: event)
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.onPointerSelectionFinished?(self, point)
        }
    }

    override func cancelOperation(_ sender: Any?) {
        if onCancelBrush?() == true { return }
        super.cancelOperation(sender)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let base = super.menu(for: event) ?? NSMenu()
        let point = convert(event.locationInWindow, from: nil)
        var added: [NSMenuItem] = []
        if let range = removableHighlightRange(at: point) {
            let item = NSMenuItem(title: "取消高亮", action: #selector(contextClearHighlight(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = NSValue(range: range)
            added.append(item)
        }
        if hasActiveBrush?() == true {
            let item = NSMenuItem(title: "退出着色模式", action: #selector(contextStopBrush(_:)), keyEquivalent: "")
            item.target = self
            added.append(item)
        }
        if !added.isEmpty {
            base.insertItem(.separator(), at: 0)
            for item in added.reversed() {
                base.insertItem(item, at: 0)
            }
        }
        return base
    }

    private func removableHighlightRange(at point: NSPoint) -> NSRange? {
        guard let storage = textStorage, storage.length > 0 else { return nil }
        let selected = selectedRange()
        if selected.length > 0, selected.location + selected.length <= storage.length {
            var hasHighlight = false
            storage.enumerateAttribute(.backgroundColor, in: selected) { value, _, stop in
                if value != nil {
                    hasHighlight = true
                    stop.pointee = true
                }
            }
            if hasHighlight { return selected }
        }
        return ReportFormatting.highlightedRun(at: point, in: self)
    }

    @objc private func contextClearHighlight(_ sender: NSMenuItem) {
        guard let range = (sender.representedObject as? NSValue)?.rangeValue else { return }
        onQuickClearHighlight?(self, range)
    }

    @objc private func contextStopBrush(_ sender: NSMenuItem) {
        _ = onCancelBrush?()
    }
}

private final class ReportTextScrollView: NSScrollView {
    override func layout() {
        super.layout()
        guard let textView = documentView as? NSTextView else { return }
        let size = contentSize
        guard size.width > 0, size.height > 0 else { return }
        if abs(textView.minSize.height - size.height) > 0.5 {
            textView.minSize = NSSize(width: 0, height: size.height)
        }
        if abs(textView.frame.width - size.width) > 0.5 || textView.frame.height + 0.5 < size.height {
            textView.setFrameSize(NSSize(width: size.width, height: max(textView.frame.height, size.height)))
        }
    }
}

struct RichReportEditor: NSViewRepresentable {
    @Binding var text: String
    @Binding var styles: Data?
    let formatting: ReportFormatting
    let identifier: String

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = ReportTextScrollView()
        scroll.borderType = .bezelBorder
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.drawsBackground = true
        scroll.backgroundColor = .textBackgroundColor

        let storage = NSTextStorage()
        let layoutManager = NSLayoutManager()
        storage.addLayoutManager(layoutManager)
        let container = NSTextContainer(size: NSSize(width: 100, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layoutManager.addTextContainer(container)

        let view = ReportTextView(frame: NSRect(x: 0, y: 0, width: 100, height: 40), textContainer: container)
        view.minSize = NSSize(width: 0, height: 0)
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]
        view.drawsBackground = true
        view.backgroundColor = .textBackgroundColor
        view.isEditable = true
        view.isSelectable = true
        view.isRichText = true
        view.usesFontPanel = false
        view.allowsUndo = true
        view.importsGraphics = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.textContainerInset = NSSize(width: 3, height: 4)
        view.setAccessibilityIdentifier(identifier)

        let coordinator = context.coordinator
        view.onPointerSelectionFinished = { [weak coordinator] textView, point in
            coordinator?.parent.formatting.handlePointerSelectionFinished(in: textView, at: point)
        }
        view.onCancelBrush = { [weak coordinator] in
            coordinator?.parent.formatting.stopBrush() ?? false
        }
        view.onQuickClearHighlight = { [weak coordinator] textView, range in
            coordinator?.parent.formatting.clearHighlight(in: range, of: textView)
        }
        view.hasActiveBrush = { [weak coordinator] in
            coordinator?.parent.formatting.brush != nil
        }

        scroll.documentView = view
        coordinator.load(view)
        view.delegate = coordinator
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
