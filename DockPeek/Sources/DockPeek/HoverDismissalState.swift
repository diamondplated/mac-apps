import Foundation

/// Keeps the Dock-to-preview crossing forgiving without treating empty space as hover.
struct HoverDismissalState {
    /// Heading off past the preview, away from the Dock, is leaving for good: the
    /// preview must not sit on the window the pointer is on its way to.
    static let farSideGrace: TimeInterval = 0.12
    /// Overshooting the edge by less than this still gets the full grace period.
    static let farSideMargin: CGFloat = 24
    /// How far the pointer may drift before a held preview counts as left.
    static let holdRadius: CGFloat = 8

    private var departedAt: TimeInterval?
    private var held: CGPoint?
    private let gracePeriod: TimeInterval

    init(gracePeriod: TimeInterval = 0.6) {
        self.gracePeriod = gracePeriod
    }

    mutating func shouldDismiss(
        pointer: CGPoint,
        dockFrame: CGRect?,
        previewFrame: CGRect?,
        now: TimeInterval
    ) -> Bool {
        if dockFrame?.contains(pointer) == true || previewFrame?.contains(pointer) == true {
            departedAt = nil
            // The preview may still be shrinking; only moving on ends the hold.
            if !isHeld(at: pointer) { held = nil }
            return false
        }
        if isHeld(at: pointer) {
            departedAt = nil
            return false
        }

        guard let departedAt else {
            self.departedAt = now
            return false
        }

        // Repeated movement outside must not push the deadline back.
        let isLeavingForGood = held == nil && Self.isPastFarSide(pointer, dockFrame: dockFrame, previewFrame: previewFrame)
        return now - departedAt >= (isLeavingForGood ? min(Self.farSideGrace, gracePeriod) : gracePeriod)
    }

    /// The preview is about to shrink under a pointer that has just used one of its
    /// controls. Stay open until the pointer moves, then give it the full grace period
    /// to come back.
    mutating func hold(at pointer: CGPoint) {
        departedAt = nil
        held = pointer
    }

    private func isHeld(at pointer: CGPoint) -> Bool {
        held.map { hypot(pointer.x - $0.x, pointer.y - $0.y) <= Self.holdRadius } ?? false
    }

    mutating func reset() {
        departedAt = nil
        held = nil
    }

    /// Whether the pointer is beyond the edge of the preview that faces away from the Dock.
    static func isPastFarSide(_ pointer: CGPoint, dockFrame: CGRect?, previewFrame: CGRect?) -> Bool {
        guard let dock = dockFrame, let preview = previewFrame else { return false }
        if preview.minY >= dock.maxY { return pointer.y > preview.maxY + farSideMargin }
        if preview.minX >= dock.maxX { return pointer.x > preview.maxX + farSideMargin }
        if preview.maxX <= dock.minX { return pointer.x < preview.minX - farSideMargin }
        return false
    }
}

/// Whether a hovered Dock icon's preview may appear yet. Its windows are read as soon as
/// the pointer arrives, so the short wait is usually over by the time they are ready.
enum HoverIntent {
    enum Verdict: Equatable { case show, wait(TimeInterval), drop }

    static let dwell: TimeInterval = 0.15

    /// - A preview that is already up follows the pointer from icon to icon at once.
    /// - Otherwise the pointer must rest on the icon; brushing past it opens nothing.
    static func verdict(previewIsShowing: Bool, pointerIsOnIcon: Bool, hoveredFor: TimeInterval) -> Verdict {
        if previewIsShowing { return .show }
        guard pointerIsOnIcon else { return .drop }
        return hoveredFor >= dwell ? .show : .wait(dwell - hoveredFor)
    }
}
