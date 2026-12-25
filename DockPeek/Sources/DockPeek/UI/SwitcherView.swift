import SwiftUI
import Cocoa

/// What the switcher panel shows. Thumbnails fill in as captures arrive.
final class SwitcherModel: ObservableObject {
    @Published var entries: [SwitcherEntry] = []
    @Published var highlight: Int?
    @Published var thumbnails: [CGWindowID: NSImage] = [:]
    /// Entries whose app is still acting on a control.
    @Published var busy = Set<String>()
    @Published var columns = 1
}

struct SwitcherView: View {
    @ObservedObject var model: SwitcherModel
    let layout: SwitcherLayout
    let onSelect: (Int) -> Void
    var onControl: (WindowControl, SwitcherEntry) -> Void = { _, _ in }
    /// Draws one card as if the pointer were on it, for rendering tests.
    var pinnedHover: String?
    @State private var hoveredID: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVGrid(
                    columns: Array(repeating: GridItem(.fixed(SwitcherLayout.cardSize.width), spacing: SwitcherLayout.spacing), count: layout.columns),
                    spacing: SwitcherLayout.spacing
                ) {
                    ForEach(Array(model.entries.enumerated()), id: \.element.id) { index, entry in
                        Button { onSelect(index) } label: {
                            SwitcherCard(
                                entry: entry,
                                thumbnail: model.thumbnails[entry.candidate.id],
                                isHighlighted: model.highlight == index
                            )
                        }
                        .buttonStyle(.plain)
                        .overlay(alignment: .topLeading) {
                            if (pinnedHover ?? hoveredID) == entry.id, !entry.controls.isEmpty {
                                WindowLights(
                                    controls: entry.controls, isMinimized: entry.candidate.isMinimized,
                                    onControl: { onControl($0, entry) }, startsHovered: pinnedHover == entry.id
                                )
                                .padding(SwitcherLayout.cardPadding + 6)
                                .transition(.opacity)
                            }
                        }
                        .opacity(model.busy.contains(entry.id) ? 0.45 : 1)
                        .animation(hoverEase(reduceMotion), value: hoveredID)
                        .onHover { hovering in
                            if hovering { hoveredID = entry.id } else if hoveredID == entry.id { hoveredID = nil }
                        }
                        .id(index)
                    }
                }
                .padding(SwitcherLayout.inset)
            }
            .scrollDisabled(!layout.scrolls)
            .scrollIndicators(layout.scrolls ? .automatic : .hidden)
            .onAppear {
                // After the first layout pass; scrolling during it is ignored.
                guard layout.scrolls, let highlight = model.highlight else { return }
                DispatchQueue.main.async { proxy.scrollTo(highlight, anchor: .center) }
            }
            .onChange(of: model.highlight) { _, highlight in
                guard layout.scrolls, let highlight else { return }
                withAnimation(hoverEase(reduceMotion)) { proxy.scrollTo(highlight) }
            }
        }
        .frame(width: layout.size.width, height: layout.size.height)
        .floatingPanelSurface()
    }
}

private struct SwitcherCard: View {
    let entry: SwitcherEntry
    let thumbnail: NSImage?
    let isHighlighted: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 6) {
            WindowThumbnail(thumbnail: thumbnail, appIcon: entry.appIcon, isMinimized: entry.candidate.isMinimized, iconSize: 56, showsNoPreviewLabel: false)
                .frame(width: SwitcherLayout.thumbnailSize.width, height: SwitcherLayout.thumbnailSize.height)
                .overlay(
                    roundedShape(PreviewRadius.control)
                        .strokeBorder(isHighlighted ? Color.accentColor : Color(nsColor: .separatorColor), lineWidth: isHighlighted ? 3 : 1)
                )
            HStack(spacing: 6) {
                if let icon = entry.appIcon {
                    Image(nsImage: icon).resizable().frame(width: 18, height: 18)
                }
                Text(entry.title)
                    .font(.subheadline.weight(isHighlighted ? .semibold : .medium))
                    .foregroundStyle(isHighlighted ? .primary : .secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
            }
            .frame(width: SwitcherLayout.thumbnailSize.width, height: SwitcherLayout.titleHeight)
        }
        .padding(SwitcherLayout.cardPadding)
        .background(
            roundedShape(PreviewRadius.card)
                .fill(isHighlighted ? Color.accentColor.opacity(0.22) : Color.clear)
        )
        .contentShape(roundedShape(PreviewRadius.card))
        .animation(hoverEase(reduceMotion), value: isHighlighted)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(entry.appName), \(entry.title)")
        .accessibilityAddTraits(isHighlighted ? .isSelected : [])
    }
}
