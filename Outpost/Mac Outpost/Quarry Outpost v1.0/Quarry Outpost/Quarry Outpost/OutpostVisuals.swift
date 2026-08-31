import AppKit
import SwiftUI

enum OutpostPalette {
    static let accent = Color(red: 0.49, green: 0.35, blue: 0.76)
    static let accentSoft = accent.opacity(0.15)
    static let warning = Color(red: 0.88, green: 0.46, blue: 0.28)
    static let surface = Color(nsColor: .windowBackgroundColor)
    static let raised = Color.primary.opacity(0.04)
    static let sunken = Color.primary.opacity(0.075)
    static let line = Color.primary.opacity(0.11)
    static let secondary = Color.primary.opacity(0.62)
    static let tertiary = Color.primary.opacity(0.40)
}

@MainActor
enum OutpostIcon {
    static var image: NSImage {
        guard let url = Bundle.main.url(forResource: "Outpost", withExtension: "icns"),
              let image = NSImage(contentsOf: url) else {
            return NSApplication.shared.applicationIconImage
        }
        return image
    }
}

struct OutpostAppIcon: View {
    var size: CGFloat

    var body: some View {
        Image(nsImage: OutpostIcon.image)
            .resizable()
            .interpolation(.high)
            .scaledToFit()
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct ModelMark: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.08))
        path.addLine(to: CGPoint(x: rect.maxX - rect.width * 0.12, y: rect.minY + rect.height * 0.30))
        path.addLine(to: CGPoint(x: rect.maxX - rect.width * 0.12, y: rect.maxY - rect.height * 0.30))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY - rect.height * 0.08))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.12, y: rect.maxY - rect.height * 0.30))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.12, y: rect.minY + rect.height * 0.30))
        path.closeSubpath()
        return path
    }
}

struct OutpostCard<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(OutpostPalette.raised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(OutpostPalette.line, lineWidth: 1))
    }
}

enum OutpostButtonKind { case primary, secondary, quiet, destructive }

struct OutpostButtonStyle: ButtonStyle {
    var kind: OutpostButtonKind

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(foreground)
            .padding(.horizontal, kind == .quiet ? 8 : 12)
            .padding(.vertical, 6)
            .background(background(configuration.isPressed), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay {
                if kind == .secondary || kind == .destructive {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(kind == .destructive ? OutpostPalette.warning.opacity(0.35) : OutpostPalette.line, lineWidth: 1)
                }
            }
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.82 : 1)
    }

    private var foreground: Color {
        switch kind {
        case .primary: return .white
        case .destructive: return OutpostPalette.warning
        case .secondary, .quiet: return .primary
        }
    }

    private func background(_ pressed: Bool) -> Color {
        switch kind {
        case .primary: return OutpostPalette.accent.opacity(pressed ? 0.82 : 1)
        case .secondary: return OutpostPalette.raised
        case .quiet: return pressed ? OutpostPalette.sunken : .clear
        case .destructive: return OutpostPalette.warning.opacity(pressed ? 0.16 : 0.08)
        }
    }
}

extension Button {
    func outpostButton(_ kind: OutpostButtonKind) -> some View {
        buttonStyle(OutpostButtonStyle(kind: kind))
    }
}

struct OutpostField: ViewModifier {
    func body(content: Content) -> some View {
        content
            .textFieldStyle(.plain)
            .font(.system(size: 12))
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(OutpostPalette.sunken, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(OutpostPalette.line, lineWidth: 1))
    }
}

extension View {
    func outpostField() -> some View { modifier(OutpostField()) }
}
