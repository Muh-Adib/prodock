import SwiftUI

enum ConcentricRadius {
    static let outer: CGFloat = 14
    static let inner: CGFloat = 8
    static let cardPadding: CGFloat = 6
    static let popoverOuter: CGFloat = 12
    static let popoverInner: CGFloat = 8
}

enum ModuleAccent {
    case drivesGuard
    case reposProjections
    case cacheArtifacts
    case contextRoadmap
    case healthLogs

    var color: Color {
        switch self {
        case .drivesGuard: return Color(red: 0.14, green: 0.54, blue: 0.88)
        case .reposProjections: return Color(red: 0.05, green: 0.62, blue: 0.64)
        case .cacheArtifacts: return Color(red: 0.86, green: 0.50, blue: 0.14)
        case .contextRoadmap: return Color(red: 0.16, green: 0.48, blue: 0.84)
        case .healthLogs: return Color(red: 0.14, green: 0.66, blue: 0.46)
        }
    }
}

struct AtmosphericBackground: View {
    let accent: Color
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color(nsColor: .windowBackgroundColor)
            RadialGradient(
                colors: [
                    accent.opacity(scheme == .dark ? 0.14 : 0.07),
                    Color.clear
                ],
                center: .topTrailing,
                startRadius: 20,
                endRadius: 520
            )
            .allowsHitTesting(false)
        }
        .ignoresSafeArea()
    }
}

struct CapsuleActionButtonStyle: ButtonStyle {
    var tint: Color = .accentColor

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(
                Capsule()
                    .fill(tint.opacity(configuration.isPressed ? 0.82 : 1.0))
            )
            .foregroundStyle(Color.white)
            .scaleEffect(configuration.isPressed ? 0.985 : 1.0)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

struct SecondaryCapsuleButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(
                Capsule()
                    .fill(Color(nsColor: .controlBackgroundColor).opacity(configuration.isPressed ? 0.7 : 1.0))
            )
            .overlay(
                Capsule()
                    .stroke(Color.primary.opacity(0.14), lineWidth: 1)
            )
            .foregroundStyle(Color.primary)
    }
}

@MainActor
final class HoverState: ObservableObject {
    @Published var isHovered: Bool = false
}

struct IconActionButton: View {
    let systemImage: String
    let activeImage: String?
    let isActive: Bool
    let tint: Color
    let tooltip: String
    let isDestructive: Bool
    let action: () -> Void

    @ObservedObject private var hover = HoverState()

    init(
        systemImage: String,
        activeImage: String? = nil,
        isActive: Bool = false,
        tint: Color = .primary,
        tooltip: String,
        isDestructive: Bool = false,
        action: @escaping () -> Void
    ) {
        self.systemImage = systemImage
        self.activeImage = activeImage
        self.isActive = isActive
        self.tint = tint
        self.tooltip = tooltip
        self.isDestructive = isDestructive
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: isActive ? (activeImage ?? systemImage) : systemImage)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 30, height: 30)
                .foregroundStyle(foregroundColor)
                .background(
                    RoundedRectangle(cornerRadius: ConcentricRadius.inner)
                        .fill(backgroundColor)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: ConcentricRadius.inner)
                        .stroke(Color.primary.opacity(hover.isHovered || isActive ? 0.14 : 0.06), lineWidth: 1)
                )
        }
        .buttonStyle(IconPressStyle())
        .onHover { hover.isHovered = $0 }
        .help(tooltip)
        .accessibilityLabel(tooltip)
    }

    private var foregroundColor: Color {
        if isDestructive { return .red }
        if isActive { return tint }
        return hover.isHovered ? .primary : .secondary
    }

    private var backgroundColor: Color {
        if isActive { return tint.opacity(0.15) }
        if isDestructive && hover.isHovered { return Color.red.opacity(0.12) }
        if hover.isHovered { return Color.primary.opacity(0.07) }
        return Color(nsColor: .controlBackgroundColor)
    }
}

struct IconPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct StatusPill: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .bold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(color.opacity(0.16)))
            .foregroundStyle(color)
    }
}

struct MetricTile: View {
    let title: String
    let value: String
    let subtitle: String
    let systemImage: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(tint)
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            Text(value)
                .font(.title3.weight(.semibold))
                .monospacedDigit()
            Text(subtitle)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: ConcentricRadius.popoverOuter)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: ConcentricRadius.popoverOuter)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }
}
