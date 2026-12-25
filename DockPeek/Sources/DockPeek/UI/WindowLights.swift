import SwiftUI

/// Close, minimize and full screen, as on the window itself. Shown over a thumbnail
/// while the pointer is on its card.
struct WindowLights: View {
    let controls: WindowControls
    let isMinimized: Bool
    let onControl: (WindowControl) -> Void
    var startsHovered = false
    @State private var isHovered = false

    private struct Light: Identifiable {
        let id: String
        let symbol: String
        let color: Color
        let control: WindowControl
    }

    private var lights: [Light] {
        var lights: [Light] = []
        if controls.canClose {
            lights.append(Light(id: "Close window", symbol: "xmark", color: Color(red: 1, green: 0.373, blue: 0.341), control: .close))
        }
        let yellow = Color(red: 0.996, green: 0.737, blue: 0.18)
        if isMinimized {
            lights.append(Light(id: "Restore window", symbol: "arrow.up", color: yellow, control: .restore))
        } else if controls.canMinimize && !controls.isFullScreen {
            lights.append(Light(id: "Minimize window", symbol: "minus", color: yellow, control: .minimize))
        }
        if controls.canFullScreen {
            let symbol = controls.isFullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right"
            lights.append(Light(
                id: controls.isFullScreen ? "Leave full screen" : "Enter full screen", symbol: symbol,
                color: Color(red: 0.157, green: 0.784, blue: 0.251), control: .fullScreen
            ))
        }
        return lights
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(lights) { light in
                Button { onControl(light.control) } label: {
                    Circle()
                        .fill(light.color)
                        .overlay(Circle().strokeBorder(.black.opacity(0.18), lineWidth: 0.5))
                        .overlay(
                            Image(systemName: light.symbol)
                                .font(.system(size: 7.5, weight: .heavy))
                                .foregroundStyle(.black.opacity(0.6))
                                .opacity(isHovered || startsHovered ? 1 : 0)
                        )
                        .frame(width: 14, height: 14)
                        // The dot is small; the target around it is not.
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(light.id)
                .accessibilityLabel(light.id)
            }
        }
        .padding(.horizontal, 3)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1))
        .onHover { isHovered = $0 }
    }
}

extension EnvironmentValues {
    /// Glass is composited by the window server, so a view drawn into a bitmap has none.
    /// Rendering tests ask for plain material instead.
    @Entry var usesPlainPanelSurface = false
}

/// The floating panels' surface: Liquid Glass where macOS has it, material before that.
/// The window draws the shadow, so nothing here is clipped by the panel bounds.
private struct FloatingPanelSurface: ViewModifier {
    @Environment(\.usesPlainPanelSurface) private var usesPlainSurface

    func body(content: Content) -> some View {
        let shape = roundedShape(PreviewRadius.panel)
        if #available(macOS 26.0, *), !usesPlainSurface {
            content.clipShape(shape).glassEffect(.regular, in: shape)
        } else {
            content.background(
                shape.fill(.regularMaterial)
                    .overlay(shape.strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1))
            )
            .clipShape(shape)
        }
    }
}

extension View {
    func floatingPanelSurface() -> some View { modifier(FloatingPanelSurface()) }
}
