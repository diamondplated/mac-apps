import Cocoa
import SwiftUI

final class TrackingContainerView: NSView {
    var onMouseEntered: (() -> Void)?
    var onMouseMoved: (() -> Void)?
    var onMouseExited: (() -> Void)?
    
    private var trackingAreaRef: NSTrackingArea?
    
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }
    
    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        onMouseEntered?()
    }
    
    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        onMouseMoved?()
    }
    
    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        onMouseExited?()
    }
}

public class PreviewPanel: NSPanel {
    private var hostingView: NSHostingView<AnyView>?
    private var containerView: TrackingContainerView?
    private var presentationID = UUID()
    let live = PreviewLiveState()
    /// Where the pointer is. Tests stand in for it, so they never move the real one.
    var pointerLocation: () -> NSPoint = { NSEvent.mouseLocation }
    /// On screen and not on its way out.
    private(set) var isShowing = false
    /// What is on the cards, and what they do.
    private(set) var windows: [WindowInfo]?
    private(set) var actions: PreviewActions?
    
    public var onMouseEntered: (() -> Void)?
    public var onMouseMoved: (() -> Void)?
    public var onMouseExited: (() -> Void)?
    
    public init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 200),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        
        self.isOpaque = false
        self.backgroundColor = .clear
        self.level = .popUpMenu
        // The window shadow follows the card's rounded shape and is never clipped by the panel.
        self.hasShadow = true
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        self.isReleasedWhenClosed = false
        self.alphaValue = 0.0
        self.acceptsMouseMovedEvents = true
    }
    
    public override var canBecomeKey: Bool {
        return false
    }
    
    public override var canBecomeMain: Bool {
        return false
    }
    
    /// `keepsPlace` is for a preview whose contents changed under the pointer: its cards
    /// stay where they were instead of re-centring over the Dock icon.
    func show(
        dockItem: HoveredDockItem,
        windows: [WindowInfo],
        actions: PreviewActions = PreviewActions(),
        keepsPlace: Bool = false
    ) {
        guard !windows.isEmpty else {
            hide()
            return
        }

        // An older fade-out must not order out a newly shown preview.
        presentationID = UUID()
        isShowing = true
        ignoresMouseEvents = false
        self.windows = windows
        self.actions = actions
        
        let screen = DockObserver.screen(for: dockItem.frame.origin)
        let layout = PreviewLayout(windows: windows, availableSize: CGSize(
            width: screen.visibleFrame.width - 60,
            height: screen.visibleFrame.height - 32
        ))
        
        let view = PreviewView(
            appName: dockItem.title,
            appIcon: dockItem.icon,
            windows: windows,
            tabListHeight: layout.tabListHeight,
            live: live,
            actions: actions
        )
        
        // Calculate appropriate size
        let panelSize = layout.size
        
        // Content changes while a preview is showing update in place so the panel
        // can animate to its new size instead of being rebuilt.
        let wasShowing = isVisible && alphaValue > 0 && hostingView != nil
        if let hosting = hostingView, wasShowing {
            hosting.rootView = AnyView(view)
        } else {
            let container = TrackingContainerView(frame: NSRect(origin: .zero, size: panelSize))
            container.onMouseEntered = { [weak self] in
                self?.onMouseEntered?()
            }
            container.onMouseMoved = { [weak self] in
                self?.onMouseMoved?()
            }
            container.onMouseExited = { [weak self] in
                self?.onMouseExited?()
            }

            let hosting = NSHostingView(rootView: AnyView(view))
            hosting.frame = container.bounds
            hosting.autoresizingMask = [.width, .height]
            container.addSubview(hosting)

            self.contentView = container
            self.containerView = container
            self.hostingView = hosting
        }

        let origin = wasShowing && keepsPlace
            ? PreviewPlacement.origin(
                keeping: self.frame, pointer: pointerLocation(), size: panelSize,
                dockFrame: dockItem.frame, orientation: dockItem.orientation, visibleFrame: screen.visibleFrame
            )
            : PreviewPlacement.origin(
                size: panelSize, dockFrame: dockItem.frame, orientation: dockItem.orientation, visibleFrame: screen.visibleFrame
            )
        let frame = NSRect(origin: origin, size: panelSize)
        if wasShowing && self.frame != frame {
            let duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.2
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = duration
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                self.animator().setFrame(frame, display: true)
            }, completionHandler: { [weak self] in self?.invalidateShadow() })
        } else {
            self.setFrame(frame, display: true)
            self.orderFront(nil)
        }
        // Recompute the shadow once SwiftUI has drawn the new content.
        DispatchQueue.main.async { [weak self] in self?.invalidateShadow() }

        NSAnimationContext.runAnimationGroup { context in
            context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.15
            self.animator().alphaValue = 1.0
        }
    }
    
    public func hide() {
        let dismissalID = UUID()
        presentationID = dismissalID
        isShowing = false
        windows = nil
        actions = nil
        guard isVisible else { return }
        // A preview on its way out must not catch the click meant for the window behind it.
        ignoresMouseEvents = true
        // Fading from zero changes nothing, and macOS 27 may never call the completion for it;
        // an invisible panel left on screen would still swallow clicks over the Dock.
        guard alphaValue > 0 else {
            orderOut(nil)
            return
        }

        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.12
            self.animator().alphaValue = 0.0
        }, completionHandler: { [weak self] in
            guard let self = self, self.presentationID == dismissalID else { return }
            self.orderOut(nil)
        })
    }
}
