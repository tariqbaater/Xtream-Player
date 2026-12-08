import SwiftUI
import AppKit

/// Marks the pointer as resting on a control bar, which holds the auto-hide
/// off. Applied per bar rather than to the whole overlay: a container that
/// fills the player would report "hovering" everywhere.
struct ChromePointerTracking: ViewModifier {
    @Binding var hovering: Bool
    @Binding var lastActivity: Date

    func body(content: Content) -> some View {
        content.onHover { inside in
            hovering = inside
            if inside { lastActivity = Date() }
        }
    }
}

extension View {
    func trackingChromePointer(
        _ hovering: Binding<Bool>,
        lastActivity: Binding<Date>
    ) -> some View {
        modifier(ChromePointerTracking(hovering: hovering, lastActivity: lastActivity))
    }
}
