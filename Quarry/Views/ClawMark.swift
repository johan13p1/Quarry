import SwiftUI

/// Das freigestellte OpenClaw-Zeichen neben „OPENCLAW“ in der Seitenleiste.
struct ClawMark: View {
    var size: CGFloat = Theme.openClawMarkSize

    var body: some View {
        Image("OpenClawLogo")
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

#Preview {
    HStack(spacing: 12) {
        ClawMark(size: 13)
        ClawMark(size: 26)
        ClawMark(size: 52)
    }
    .padding(30)
    .background(Theme.surface)
}
