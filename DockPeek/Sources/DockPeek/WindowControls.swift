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
            let tabs = TabService.tabs(in: element).filter { $0.axElement.map(hangsOffItsWindow) ?? false }
            let others = openWindows(of: pid) ?? []
            let place = topEdge(of: element)
            guard pressCloseButton(of: element) else { return .failed }
            var outcome = await settled { !isOpen(element, pid: pid) }
            // To AppKit each tab is a window, and closing it closes only that tab. The next
            // one then comes forward as a window of its own; anything else that opens is not ours.
            let elements = Set(tabs.compactMap(\.axElement))
            func newcomer() -> AXUIElement? {
                guard let place else { return nil }
                return openWindows(of: pid)?.first { !others.contains($0) && topEdge(of: $0) == place }
            }
            var closed = tabs.isEmpty ? 0 : 1
            while outcome == .done, closed < tabs.count {
                var next: AXUIElement?
                _ = await settled(limit: 0.6) {
                    next = frontWindow(holding: elements, pid: pid)
                    if next == nil, closed == tabs.count - 1 {
                        // The last one has no strip any more: know it by its place and title.
                        next = newcomer().flatMap { window in
                            let title = attribute(kAXTitleAttribute, of: window) as? String
                            return tabs.contains { $0.fullTitle == title } ? window : nil
                        }
                    }
                    return next != nil
                }
                guard let front = next else {
                    // Tabs the app draws itself went with the window. A window in its place that
                    // cannot be told for certain is left for the user to look at.
                    return newcomer() == nil ? .done : .needsAttention
                }
                guard pressCloseButton(of: front) else { return .failed }
                outcome = await settled { !isOpen(front, pid: pid) }
                closed += 1
            }
            return outcome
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
            guard press(button) else { return .failed }
            guard hangsOffItsWindow(tabElement) else { return await settled { isGone(tabElement) } }
            // macOS 27 accepts that press on a native tab and then ignores it. Such a tab is
            // a window of its own once it is in front, and that window's button works.
            if await settled(limit: 0.25, { isGone(tabElement) }) == .done { return .done }
            guard let native = await bringForward(tab, pid: pid) else { return await settled { isGone(tabElement) } }
            guard pressCloseButton(of: native.window) else { return .failed }
            let outcome = await settled { isGone(tabElement) }
            if outcome == .done, let previous = native.previous { TabService.select(previous) }
            return outcome
        }
    }

    // MARK: - Native tabs

    /// AppKit hangs its window tabs directly off the window; browsers draw theirs much
    /// deeper. Some apps draw their own just as shallow, so this alone proves nothing.
    private static func hangsOffItsWindow(_ tab: AXUIElement) -> Bool {
        guard let group = attribute(kAXParentAttribute, of: tab), CFGetTypeID(group) == AXUIElementGetTypeID(),
              let owner = attribute(kAXParentAttribute, of: group as! AXUIElement), CFGetTypeID(owner) == AXUIElementGetTypeID()
        else { return false }
        return attribute(kAXRoleAttribute, of: group as! AXUIElement) as? String == kAXTabGroupRole
            && attribute(kAXRoleAttribute, of: owner as! AXUIElement) as? String == kAXWindowRole
    }

    /// Selects a tab and returns the window it brought with it, plus the tab to go back to.
    /// Nil unless changing tabs changed the window: only AppKit's own tabs do that, and for
    /// any others the window's close button would take every tab with it.
    private static func bringForward(_ tab: TabInfo, pid: pid_t) async -> (window: AXUIElement, previous: TabInfo?)? {
        guard let element = tab.axElement, let start = frontWindow(holding: [element], pid: pid) else { return nil }
        let strip = TabService.tabs(in: start)
        if let previous = strip.first(where: { $0.isSelected && $0.axElement != element }) {
            if let own = await window(afterSelecting: tab, insteadOf: start, pid: pid) { return (own, previous) }
            TabService.select(previous)
            return nil
        }
        // The front tab proves nothing by itself, so step to a neighbour and back.
        guard let other = strip.first(where: { $0.axElement != element }) else { return nil }
        guard let neighbour = await window(afterSelecting: other, insteadOf: start, pid: pid),
              let own = await window(afterSelecting: tab, insteadOf: neighbour, pid: pid) else {
            TabService.select(tab)
            return nil
        }
        return (own, nil)
    }

    /// The window holding a tab once it is in front, or nil if that is still the one before.
    private static func window(afterSelecting tab: TabInfo, insteadOf before: AXUIElement, pid: pid_t) async -> AXUIElement? {
        guard let element = tab.axElement, TabService.select(tab), await settled({ isFront(element) }) == .done else { return nil }
        var found: AXUIElement?
        _ = await settled(limit: 0.5) {
            found = frontWindow(holding: [element], pid: pid)
            return found != nil && found != before
        }
        return found == before ? nil : found
    }

    private static func isFront(_ tab: AXUIElement) -> Bool {
        (attribute(kAXValueAttribute, of: tab) as? NSNumber)?.boolValue ?? false
    }

    private static func frontWindow(holding tabs: Set<AXUIElement>, pid: pid_t) -> AXUIElement? {
        openWindows(of: pid)?.first { TabService.tabs(in: $0).contains { $0.axElement.map(tabs.contains) ?? false } }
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
