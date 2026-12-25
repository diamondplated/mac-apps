import SwiftUI
import Cocoa

struct PreviewLayout {
    static let baseHeight: CGFloat = 224
    static let tabHeaderHeight: CGFloat = 34
    static let tabRowHeight: CGFloat = 32
    let size: CGSize
    let tabListHeight: CGFloat

    static func contentWidth(for window: WindowInfo) -> CGFloat {
        window.tabs.isEmpty ? 210 : 270
    }

    init(windows: [WindowInfo], availableSize: CGSize) {
        let maximumTabs = windows.map { $0.tabs.count }.max() ?? 0
        tabListHeight = min(
            CGFloat(min(maximumTabs, 5)) * Self.tabRowHeight,
            max(0, availableSize.height - Self.baseHeight - Self.tabHeaderHeight)
        )
        let width = windows.reduce(CGFloat(24)) { $0 + Self.contentWidth(for: $1) + 12 }
            + CGFloat(max(0, windows.count - 1)) * 12
        size = CGSize(
            width: min(max(width, 240), availableSize.width),
            height: min(Self.baseHeight + (maximumTabs > 0 ? Self.tabHeaderHeight + tabListHeight : 0), availableSize.height)
        )
    }
}

/// The suite's corner-radius scale: 6 for controls, 10 for cards, 14 for panels.
enum PreviewRadius {
    static let control: CGFloat = 6
    static let card: CGFloat = 10
    static let panel: CGFloat = 14
}

func roundedShape(_ radius: CGFloat) -> RoundedRectangle {
    RoundedRectangle(cornerRadius: radius, style: .continuous)
}

/// Short ease for anything that appears, disappears or changes state on hover.
func hoverEase(_ reduceMotion: Bool) -> Animation? {
    reduceMotion ? nil : .easeOut(duration: 0.15)
}

/// What a preview's cards can do. Everything defaults to nothing, for rendering tests.
struct PreviewActions {
    var select: (WindowInfo) -> Void = { _ in }
    var control: (WindowControl, WindowInfo) -> Void = { _, _ in }
    var selectTab: (TabInfo, WindowInfo) -> Void = { _, _ in }
    /// Asked when the pointer reaches a tab, not for every tab up front.
    var canCloseTab: (TabInfo) async -> Bool = { _ in false }
}

/// What changes while a preview is open, without its windows being read again.
final class PreviewLiveState: ObservableObject {
    @Published var images: [CGWindowID: NSImage] = [:]
    /// Windows whose app is still acting on a control.
    @Published var busy = Set<CGWindowID>()

    func reset() {
        images = [:]
        busy = []
    }
}

struct PreviewView: View {
    let appName: String
    let appIcon: NSImage?
    let windows: [WindowInfo]
    let actions: PreviewActions
    @ObservedObject var live: PreviewLiveState
    private let tabListHeight: CGFloat
    private let pinnedHover: CGWindowID?
    @State private var hoveredWindowID: CGWindowID?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// `pinnedHover` draws one card as if the pointer were on it, for rendering tests.
    init(
        appName: String,
        appIcon: NSImage?,
        windows: [WindowInfo],
        tabListHeight: CGFloat = 160,
        live: PreviewLiveState = PreviewLiveState(),
        actions: PreviewActions = PreviewActions(),
        pinnedHover: CGWindowID? = nil
    ) {
        self.appName = appName
        self.appIcon = appIcon
        self.windows = windows
        self.tabListHeight = tabListHeight
        self.live = live
        self.actions = actions
        self.pinnedHover = pinnedHover
    }

    private var countLabel: String {
        let tabs = windows.reduce(0) { $0 + $1.tabs.count }
        let windowCount = "\(windows.count) window\(windows.count == 1 ? "" : "s")"
        return tabs > 0 ? "\(windowCount) · \(tabs) tab\(tabs == 1 ? "" : "s")" : windowCount
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                if let icon = appIcon {
                    Image(nsImage: icon)
                        .resizable()
                        .frame(width: 20, height: 20)
                }
                Text(appName)
                    .font(.headline)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(countLabel)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize()
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)

            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(windows) { win in
                        windowCard(for: win)
                            .transition(.scale(scale: 0.85).combined(with: .opacity))
                    }
                }
                .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: windows.map(\.id))
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
            }
        }
        .floatingPanelSurface()
    }

    private func windowCard(for win: WindowInfo) -> some View {
        let isHovered = (pinnedHover ?? hoveredWindowID) == win.id
        let isBusy = live.busy.contains(win.id)
        let width = PreviewLayout.contentWidth(for: win)
        let title = win.title.isEmpty ? appName : win.title

        return VStack(spacing: 6) {
            ZStack(alignment: .topLeading) {
                Button { actions.select(win) } label: {
                    VStack(spacing: 6) {
                        WindowThumbnail(thumbnail: live.images[win.id] ?? win.thumbnail, appIcon: win.appIcon, isMinimized: win.isMinimized)
                            .frame(width: width, height: 135)
                            .overlay(
                                roundedShape(PreviewRadius.control)
                                    .strokeBorder(isHovered ? Color.accentColor : Color(nsColor: .separatorColor), lineWidth: isHovered ? 2 : 1)
                            )
                        Text(title)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(isHovered ? .primary : .secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .frame(width: width - 10)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Show window: \(title)")

                if !win.controls.isEmpty {
                    WindowLights(controls: win.controls, isMinimized: win.isMinimized, onControl: { actions.control($0, win) }, startsHovered: pinnedHover == win.id)
                        .padding(6)
                        .opacity(isHovered ? 1 : 0)
                        .allowsHitTesting(isHovered)
                        .accessibilityHidden(!isHovered)
                }
            }

            if !win.tabs.isEmpty {
                VStack(spacing: 6) {
                    Divider()
                    HStack {
                        Text("\(win.tabs.count) open tab\(win.tabs.count == 1 ? "" : "s")")
                        Spacer()
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                    .frame(height: 14)
                    ScrollView(.vertical) {
                        LazyVStack(spacing: 0) {
                            ForEach(win.tabs, id: \.rowID) { tab in
                                TabRow(
                                    tab: tab,
                                    canClose: { await actions.canCloseTab(tab) },
                                    onSelect: { actions.selectTab(tab, win) },
                                    onClose: { actions.control(.closeTab(tab), win) }
                                )
                            }
                        }
                    }
                    .frame(height: min(CGFloat(win.tabs.count) * PreviewLayout.tabRowHeight, tabListHeight))
                }
                .frame(width: width)
            }
        }
        .padding(6)
        .background(
            roundedShape(PreviewRadius.card)
                .fill(Color.primary.opacity(isHovered ? 0.08 : 0))
        )
        .opacity(isBusy ? 0.45 : 1)
        .allowsHitTesting(!isBusy)
        .animation(hoverEase(reduceMotion), value: isHovered)
        .animation(hoverEase(reduceMotion), value: isBusy)
        .onHover { hovering in
            if hovering {
                hoveredWindowID = win.id
            } else if hoveredWindowID == win.id {
                hoveredWindowID = nil
            }
        }
    }
}

private struct TabRow: View {
    let tab: TabInfo
    let canClose: () async -> Bool
    let onSelect: () -> Void
    let onClose: () -> Void
    @State private var isHovered = false
    @State private var showsClose = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var fill: Color {
        if isHovered { return Color.primary.opacity(0.08) }
        return tab.isSelected ? Color.accentColor.opacity(0.14) : Color.clear
    }

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 7) {
                // Only the active tab carries a mark; the rest align with it.
                Image(systemName: "checkmark")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                    .opacity(tab.isSelected ? 1 : 0)
                    .frame(width: 14)
                Text(tab.title)
                    .font(.subheadline.weight(tab.isSelected ? .semibold : .regular))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: showsClose ? 22 : 0)
            }
            .padding(.horizontal, 7)
            .frame(height: PreviewLayout.tabRowHeight)
            .background(fill, in: roundedShape(PreviewRadius.control))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(tab.fullTitle)
        .accessibilityLabel(tab.fullTitle)
        .accessibilityValue(tab.isSelected ? "Active tab" : "")
        .overlay(alignment: .trailing) {
            if showsClose {
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 26, height: PreviewLayout.tabRowHeight)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Close tab")
                .accessibilityLabel("Close tab \(tab.title)")
            }
        }
        .animation(hoverEase(reduceMotion), value: isHovered)
        .onHover { isHovered = $0 }
        .task(id: isHovered) {
            guard isHovered else {
                showsClose = false
                return
            }
            let closes = await canClose()
            if !Task.isCancelled { showsClose = closes }
        }
    }
}
