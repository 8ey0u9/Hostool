import SwiftUI

extension View {
    func hostoolCardSurface(fillOpacity: Double = 0.8) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return background(shape.fill(Color(nsColor: .controlBackgroundColor).opacity(fillOpacity)))
            .overlay(shape.strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
            .clipShape(shape)
    }
}

/// Finder 风格工具栏按钮：图标在上，文字在下。
struct FinderActionButton: View {
    @Environment(\.isEnabled) private var isEnabled

    let title: LocalizedStringKey
    let systemImage: String
    var isProminent = false
    let action: () -> Void

    @State private var isHovered = false

    private var foreground: Color {
        guard isEnabled else { return Color.secondary.opacity(0.45) }
        return isProminent ? .white : .primary
    }

    private var backgroundFill: Color {
        guard isEnabled else { return Color.primary.opacity(0.03) }
        if isProminent {
            return isHovered ? Color.accentColor.opacity(0.88) : Color.accentColor
        }
        return Color.primary.opacity(isHovered ? 0.09 : 0.045)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: systemImage)
                    .font(.system(size: 15, weight: .medium))
                    .frame(height: 18)
                Text(title)
                    .font(.system(size: 10.5, weight: .medium))
            }
            .foregroundStyle(foreground)
            .frame(width: 50, height: 44)
            .background(shape.fill(backgroundFill))
            .overlay(shape.strokeBorder(isProminent && isEnabled ? Color.clear : Color.primary.opacity(0.06), lineWidth: 1))
            .contentShape(Rectangle())
            .animation(.easeOut(duration: 0.14), value: isHovered)
            .onHover { isHovered = $0 }
        }
        .buttonStyle(PressScaleButtonStyle())
    }
}

private struct PressScaleButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

struct PopoverMenuButton: View {
    @Environment(\.isEnabled) private var isEnabled

    let title: Text
    let systemImage: String
    var isDestructive = false
    let action: () -> Void

    @State private var isHovered = false

    private var foreground: Color {
        guard isEnabled else { return Color.secondary.opacity(0.4) }
        if isHovered { return .white }
        return isDestructive ? .red : .primary
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: systemImage)
                    .frame(width: 16)
                title
                    .lineLimit(1)
                Spacer()
            }
            .font(.system(size: 12.5))
            .foregroundStyle(foreground)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isHovered && isEnabled ? (isDestructive ? Color.red : Color.accentColor) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}
