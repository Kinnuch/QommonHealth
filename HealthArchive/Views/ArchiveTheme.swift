import SwiftUI
import UIKit

enum ArchiveTheme {
    private static func color(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(uiColor: UIColor { traits in
            let rgb = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat((rgb >> 16) & 255) / 255,
                           green: CGFloat((rgb >> 8) & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        })
    }

    static let paper = color(0xF9FAF6, 0x141B19)
    static let ink = color(0x152F29, 0xE8F3EA)
    static let secondaryInk = color(0x50665D, 0xABC0B6)
    static let accent = color(0x155848, 0x9ADEBA)
    static let mint = color(0xE1EDDF, 0x233B32)
    static let rule = color(0xCBD7CE, 0x3A4B43)
    static let onAccent = color(0xFFFFFF, 0x0A3025)
}

struct ArchiveWordmark: View {
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "cross.case")
                .font(.system(size: 21, weight: .medium))
            Text(verbatim: "QommonHealth")
                .font(.system(.headline, design: .rounded).weight(.semibold))
        }
        .foregroundStyle(ArchiveTheme.accent)
        .accessibilityElement(children: .combine)
    }
}

struct ArchiveActionStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: 52)
            .foregroundStyle(ArchiveTheme.onAccent)
            .background(ArchiveTheme.accent, in: RoundedRectangle(cornerRadius: 14))
            .opacity(configuration.isPressed ? 0.82 : 1)
    }
}

/// A folded report with one continuous pulse line. All strokes scale together.
struct ReportDrawing: View {
    var body: some View {
        Canvas { graphics, size in
            let scale = min(size.width / 154, size.height / 136)
            graphics.translateBy(x: (size.width - 154 * scale) / 2, y: (size.height - 136 * scale) / 2)
            graphics.scaleBy(x: scale, y: scale)
            func path(_ points: [CGPoint], closed: Bool = false) -> Path {
                Path { p in
                    guard let start = points.first else { return }
                    p.move(to: start)
                    for point in points.dropFirst() { p.addLine(to: point) }
                    if closed { p.closeSubpath() }
                }
            }
            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
            let pen = StrokeStyle(lineWidth: 2.3, lineCap: .round, lineJoin: .round)
            func draw(_ points: [CGPoint], closed: Bool = false, fill: Color? = nil) {
                let shape = path(points, closed: closed)
                if let fill { graphics.fill(shape, with: .color(fill)) }
                graphics.stroke(shape, with: .color(ArchiveTheme.accent), style: pen)
            }
            draw([point(16,35), point(80,15), point(104,102), point(41,122)], closed: true, fill: ArchiveTheme.mint)
            draw([point(44,19), point(100,13), point(123,30), point(132,111), point(54,120)], closed: true, fill: ArchiveTheme.paper)
            draw([point(100,13), point(102,33), point(123,30)])
            draw([point(59,42), point(81,39)])
            draw([point(62,51), point(88,48)])
            draw([point(46,82), point(68,79), point(75,68), point(83,89), point(91,60), point(99,76), point(137,71)])
            draw([point(68,103), point(93,100)])
        }
        .accessibilityHidden(true)
    }
}

struct ArchiveNavigation<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        if #available(macCatalyst 16.0, iOS 16.0, *) {
            NavigationStack { content() }
        } else {
            NavigationView { content() }
                .navigationViewStyle(.stack)
        }
    }
}

struct ArchiveAdaptiveRow<Content: View>: View {
    var spacing: CGFloat = 8
    var verticalSpacing: CGFloat = 0
    @ViewBuilder var content: () -> Content
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if #available(macCatalyst 16.0, iOS 16.0, *) {
            ViewThatFits(in: .horizontal) {
                horizontal
                vertical
            }
        } else if typeSize.isAccessibilitySize {
            vertical
        } else {
            horizontal
        }
    }

    private var horizontal: some View { HStack(spacing: spacing) { content() } }
    private var vertical: some View { VStack(alignment: .leading, spacing: verticalSpacing) { content() } }
}
