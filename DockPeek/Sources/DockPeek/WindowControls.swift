import ApplicationServices
import Foundation

/// The controls a window offers, read from its own title bar.
public struct WindowControls: Equatable, Sendable {
    public var canClose = false
    public var canMinimize = false
    public var canFullScreen = false
    public var isFullScreen = false

    public static let none = WindowControls()
    public static let all = WindowControls(canClose: true, canMinimize: true, canFullScreen: true)

    public init(canClose: Bool = false, canMinimize: Bool = false, canFullScreen: Bool = false, isFullScreen: Bool = false) {
        self.canClose = canClose
        self.canMinimize = canMinimize
        self.canFullScreen = canFullScreen
        self.isFullScreen = isFullScreen
    }

    var isEmpty: Bool { !canClose && !canMinimize && !canFullScreen }
}

/// Something a preview can do to a window without switching to it first.
enum WindowControl {
    case close
    case minimize
    case restore
    case fullScreen
    case closeTab(TabInfo)
}

enum WindowControlOutcome: Equatable {
    /// The app did it.
    case done
    /// The app took the request but the window or tab is still there, which usually means
    /// it is asking something ("Save changes?") that the user has to see.
    case needsAttention
    /// The app refused, or the window is already gone.
    case failed
}

/// Turns away a press that lands right after another one. The next card slides under the
/// pointer when one closes, so a double-click must not close two windows.
struct ControlThrottle {
    static let interval: TimeInterval = 0.35
    private var last: TimeInterval?

    mutating func admit(at now: TimeInterval) -> Bool {
        if let last, now - last < Self.interval { return false }
        last = now
        return true
    }

    /// The preview has just changed under the pointer.
    mutating func contentChanged(at now: TimeInterval) { last = now }
}

extension WindowService {
    private static func attribute(_ name: String, of element: AXUIElement) -> AnyObject? {
        // One hung app must not hold DockPeek up for the default six seconds.
        AXUIElementSetMessagingTimeout(element, 0.5)
        var value: AnyObject?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    private static func flag(_ name: String, of element: AXUIElement) -> Bool? {
        attribute(name, of: element) as? Bool
    }

    private static func set(_ name: String, _ value: Bool, on element: AXUIElement) -> Bool {
        AXUIElementSetMessagingTimeout(element, 0.5)
        return AXUIElementSetAttributeValue(element, name as CFString, value as CFBoolean) == .success
    }

    private static func press(_ element: AXUIElement) -> Bool {
        AXUIElementSetMessagingTimeout(element, 0.5)
        let result = AXUIElementPerformAction(element, kAXPressAction as CFString)
        // An app that shows a sheet or a dialog answers only once the user has dealt with it.
        return result == .success || result == .cannotComplete
    }

    /// Works a window's own control, then waits for the app to follow through.
    func perform(_ control: WindowControl, on window: WindowInfo) async -> WindowControlOutcome {
        guard let element = window.axElement else { return .failed }
        return await Task.detached(priority: .userInitiated) {
            await Self.perform(control, element: element, pid: window.pid)
        }.value
    }

    private static func perform(_ control: WindowControl, element: AXUIElement, pid: pid_t) async -> WindowControlOutcome {
        switch control {
        case .close:
            let tabs = TabService.tabs(in: element).compactMap(\.axElement).filter(isNativeTab)
            guard tabs.count > 1 else {
                guard pressCloseButton(of: element) else { return .failed }
                return await settled { !isOpen(element, pid: pid) }
            }
            // To AppKit each tab is a window, and closing it closes only that tab. The next one
            // then comes forward in the same place as a window of its own.
            var front = element
            for remaining in (0..<tabs.count).reversed() {
                let known = openWindows(of: pid) ?? []
                let place = topEdge(of: front)
                guard pressCloseButton(of: front) else { return .failed }
                let outcome = await settled { !isOpen(front, pid: pid) }
                guard outcome == .done, remaining > 0 else { return outcome }
                var next: AXUIElement?
                _ = await settled {
                    next = openWindows(of: pid)?.first { !known.contains($0) && topEdge(of: $0) == place }
                    return next != nil
                }
                guard let next else { return .needsAttention }
                front = next
            }
            return .done
        case .minimize, .restore:
            var target = false
            if case .minimize = control { target = true }
            guard set(kAXMinimizedAttribute, target, on: element) else { return .failed }
            return await settled { flag(kAXMinimizedAttribute, of: element) == target }
        case .fullScreen:
            let target = !(flag("AXFullScreen", of: element) ?? false)
            guard set("AXFullScreen", target, on: element) else { return .failed }
            // The Space change takes over from here.
            return .done
        case .closeTab(let tab):
            guard let tabElement = tab.axElement, let button = TabService.closeButton(of: tab) else { return .failed }
            guard isNativeTab(tabElement) else {
                guard press(button) else { return .failed }
                return await settled { isGone(tabElement) }
            }
            // macOS 27 accepts a press on a native tab's own close button and then ignores
            // it. Bring the tab to the front of its window and close it from there.
            let previous = TabService.tabs(in: element).first(where: \.isSelected)
            guard TabService.select(tab),
                  await settled({ isFront(tabElement) }) == .done,
                  let front = frontWindow(holding: tabElement, pid: pid),
                  pressCloseButton(of: front) else { return .failed }
            let outcome = await settled { isGone(tabElement) }
            if outcome == .done, let previous, previous.axElement != tabElement { TabService.select(previous) }
            return outcome
        }
    }

    // MARK: - Native tabs

    /// AppKit's own window tabs, whose strip hangs directly off the window. Browsers draw
    /// their own, much deeper; for those the window's close button closes everything.
    private static func isNativeTab(_ tab: AXUIElement) -> Bool {
        guard let group = attribute(kAXParentAttribute, of: tab), CFGetTypeID(group) == AXUIElementGetTypeID(),
              let owner = attribute(kAXParentAttribute, of: group as! AXUIElement), CFGetTypeID(owner) == AXUIElementGetTypeID()
        else { return false }
        return attribute(kAXRoleAttribute, of: group as! AXUIElement) as? String == kAXTabGroupRole
            && attribute(kAXRoleAttribute, of: owner as! AXUIElement) as? String == kAXWindowRole
    }

    private static func isFront(_ tab: AXUIElement) -> Bool {
        (attribute(kAXValueAttribute, of: tab) as? NSNumber)?.boolValue ?? false
    }

    /// The window now showing for this tab's group: each native tab brings its own.
    private static func frontWindow(holding tab: AXUIElement, pid: pid_t) -> AXUIElement? {
        openWindows(of: pid)?.first { TabService.tabs(in: $0).contains { $0.axElement == tab } }
    }

    /// Where a window's top edge is. Its height changes when the tab strip comes and goes.
    private static func topEdge(of window: AXUIElement) -> CGRect? {
        guard let position = attribute(kAXPositionAttribute, of: window), let size = attribute(kAXSizeAttribute, of: window) else { return nil }
        var frame = CGRect.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &frame.origin), AXValueGetValue(size as! AXValue, .cgSize, &frame.size) else { return nil }
        frame.size.height = 0
        return frame
    }

    // MARK: - Reading back

    private static func pressCloseButton(of window: AXUIElement) -> Bool {
        guard let button = attribute(kAXCloseButtonAttribute, of: window) else { return false }
        return press(button as! AXUIElement)
    }

    /// Only a definite answer counts; a busy app that does not reply still has its tab.
    private static func isGone(_ element: AXUIElement) -> Bool {
        AXUIElementSetMessagingTimeout(element, 0.5)
        var value: AnyObject?
        return AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &value) == .invalidUIElement
    }

    private static func openWindows(of pid: pid_t) -> [AXUIElement]? {
        attribute(kAXWindowsAttribute, of: AXUIElementCreateApplication(pid)) as? [AXUIElement]
    }

    private static func isOpen(_ element: AXUIElement, pid: pid_t) -> Bool {
        // No answer from a running app is not the same as its window being gone.
        guard let windows = openWindows(of: pid) else { return kill(pid, 0) == 0 }
        return windows.contains { CFEqual($0, element) }
    }

    /// Polls for up to `limit`: apps animate a window closing or minimizing.
    private static func settled(limit: TimeInterval = 1.2, _ isDone: () -> Bool) async -> WindowControlOutcome {
        let deadline = ProcessInfo.processInfo.systemUptime + limit
        while true {
            if isDone() { return .done }
            guard ProcessInfo.processInfo.systemUptime < deadline else { return .needsAttention }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
    }
}
