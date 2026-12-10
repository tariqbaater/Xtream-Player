import SwiftUI
import AppKit

/// AppKit-side bookkeeping for a custom dropdown. A local event monitor closes
/// the panel on outside clicks and on Escape; the panel itself does not need
/// to know which other dropdowns are open.
private final class DropdownController: ObservableObject {
    @Published var isOpen = false
    var overTrigger = false
    var overPanel = false
    private var monitor: Any?

    @MainActor
    func installMonitor() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .keyDown]
        ) { [weak self] event in
            guard let self else { return event }
            if event.type == .keyDown {
                // Escape closes the open panel and is consumed, so it cannot
                // also dismiss a sheet or clear a search field behind it.
                if event.keyCode == 53 {
                    self.isOpen = false
                    return nil
                }
                return event
            }
            if !self.overTrigger && !self.overPanel {
                self.isOpen = false
            }
            return event
        }
    }

    @MainActor
    func removeMonitor() {
        guard let monitor else { return }
        NSEvent.removeMonitor(monitor)
        self.monitor = nil
    }
}

/// Dark, in-app replacement for SwiftUI's native `Menu`. The panel is drawn
/// as an overlay, so opening it never resizes the top bar, and it carries a
/// higher z-index than its siblings so it can cover the search field and the
/// reload button instead of sliding underneath them.
struct DropdownMenu<Label: View, Content: View>: View {
    @StateObject private var controller = DropdownController()

    private let alignment: Alignment
    /// Distance from the trigger's top edge to the panel's top edge. Keeping
    /// the panel below the toolbar row means it never covers neighbouring
    /// buttons, while the caller still gets a small visual gap.
    private let panelTopOffset: CGFloat
    /// For triggers near the bottom of a panel: pushes the popover above the
    /// trigger instead of letting it run off the window.
    private let panelBottomOffset: CGFloat
    private let label: (Bool, Bool) -> Label
    private let content: (@escaping () -> Void) -> Content

    init(
        alignment: Alignment = .topTrailing,
        panelTopOffset: CGFloat = 32,
        panelBottomOffset: CGFloat = 0,
        @ViewBuilder label: @escaping (Bool, Bool) -> Label,
        @ViewBuilder content: @escaping (@escaping () -> Void) -> Content
    ) {
        self.alignment = alignment
        self.panelTopOffset = panelTopOffset
        self.panelBottomOffset = panelBottomOffset
        self.label = label
        self.content = content
    }

    var body: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.12)) {
                controller.isOpen.toggle()
            }
        } label: {
            label(controller.overTrigger, controller.isOpen)
        }
        .buttonStyle(DropdownTriggerStyle())
        .accessibilityHint("Press Return to open")
        .onHover { hovering in
            controller.overTrigger = hovering
        }
        .overlay(alignment: alignment) {
            if controller.isOpen {
                VStack(alignment: .leading, spacing: 0) {
                    content { close() }
                }
                .padding(Theme.Space.sm)
                .background(
                    RoundedRectangle(cornerRadius: Theme.Radius.xl, style: .continuous)
                        .fill(Theme.menuSurface)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.xl, style: .continuous)
                        .stroke(Theme.menuStroke, lineWidth: 0.5)
                )
                .themeShadow(.dropdown)
                .fixedSize()
                .padding(.top, panelTopOffset)
                .padding(.bottom, panelBottomOffset)
                .onHover { hovering in
                    controller.overPanel = hovering
                }
                .transition(.opacity.combined(with: .scale(0.97, anchor: .top)))
                .accessibilityElement(children: .contain)
            }
        }
        .zIndex(controller.isOpen ? 100 : 0)
        .onChange(of: controller.isOpen) { _, open in
            if open {
                controller.installMonitor()
            } else {
                controller.overPanel = false
                controller.removeMonitor()
            }
        }
        .onDisappear {
            controller.removeMonitor()
        }
    }

    private func close() {
        withAnimation(.easeInOut(duration: 0.12)) {
            controller.isOpen = false
        }
    }
}

private struct DropdownTriggerStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.65 : 1)
    }
}

/// One selectable row inside a custom dropdown. Hover, keyboard focus,
/// selection and disabled states all share the same rounded surface so the
/// panel behaves like the rest of the app instead of a system menu.
struct DropdownRow: View {
    let title: String
    var icon: String? = nil
    var shortcut: String? = nil
    var selected = false
    var destructive = false
    var disabled = false
    let action: () -> Void

    @State private var hovering = false
    @State private var pressed = false
    @Environment(\.isFocused) private var focused: Bool

    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.Space.lg) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: Theme.TextSize.subhead, weight: .regular))
                        .foregroundStyle(
                            destructive
                                ? Theme.destructive
                                : (selected || hovering || focused ? Theme.textHover : Theme.textSecondary)
                        )
                        .frame(width: 18)
                }
                Text(title)
                    .font(.system(size: Theme.TextSize.subhead, weight: selected ? .medium : .regular))
                    .lineLimit(1)
                Spacer(minLength: Theme.Space.xl)
                if let shortcut {
                    Text(shortcut)
                        .font(.system(size: Theme.TextSize.meta, weight: .regular))
                        .foregroundStyle(Theme.textTertiary)
                        .monospacedDigit()
                }
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: Theme.TextSize.captionPlus, weight: .bold))
                        .foregroundStyle(Theme.accentSoft)
                }
            }
            .foregroundStyle(foreground)
            .padding(.horizontal, Theme.Space.lg)
            .frame(height: 30)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous)
                    .fill(background)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous)
                    .stroke(Theme.accent.opacity(0.55), lineWidth: focused ? 1 : 0)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(DropdownRowStyle(pressed: $pressed))
        .disabled(disabled)
        .focusable(true)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .opacity(disabled ? 0.4 : (pressed ? 0.75 : 1))
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    private var foreground: Color {
        if destructive {
            return hovering || pressed ? Theme.destructive.opacity(0.90) : Theme.destructive
        }
        if selected || hovering || focused {
            return Theme.textPrimary
        }
        return Theme.textHover
    }

    private var background: Color {
        if hovering || focused {
            return pressed ? Color.white.opacity(0.14) : Theme.menuHover
        }
        return .clear
    }
}

private struct DropdownRowStyle: ButtonStyle {
    @Binding var pressed: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .onChange(of: configuration.isPressed) { _, value in
                pressed = value
            }
    }
}

/// Toggle row for account settings. Toggling keeps the panel open so several
/// switches can be changed in one visit, matching the old native menu.
struct DropdownToggleRow: View {
    let title: String
    @Binding var isOn: Bool

    @State private var hovering = false
    @Environment(\.isFocused) private var focused: Bool

    var body: some View {
        Button {
            isOn.toggle()
        } label: {
            HStack(spacing: Theme.Space.lg) {
                Text(title)
                    .font(.system(size: Theme.TextSize.subhead))
                    .lineLimit(1)
                Spacer(minLength: Theme.Space.xl)
                if isOn {
                    Image(systemName: "checkmark")
                        .font(.system(size: Theme.TextSize.captionPlus, weight: .bold))
                        .foregroundStyle(Theme.accentSoft)
                }
            }
            .foregroundStyle(hovering || focused ? Theme.textPrimary : Theme.textHover)
            .padding(.horizontal, Theme.Space.lg)
            .frame(height: 30)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous)
                    .fill(hovering || focused ? Theme.menuHover : .clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(true)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .accessibilityLabel(title)
        .accessibilityValue(isOn ? "On" : "Off")
        .accessibilityAddTraits(isOn ? [.isSelected] : [])
    }
}

struct DropdownSeparator: View {
    var body: some View {
        Rectangle()
            .fill(Theme.menuStroke)
            .frame(height: 0.5)
            .padding(.horizontal, Theme.Space.lg)
            .padding(.vertical, Theme.Space.sm)
    }
}

struct DropdownHeader: View {
    let title: String
    let detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.tinyPlus) {
            Text(title)
                .font(.system(size: Theme.TextSize.subhead, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
            if let detail {
                Text(detail)
                    .font(.system(size: Theme.TextSize.metaPlus))
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, Theme.Space.lg)
        .padding(.vertical, Theme.Space.smPlus)
    }
}
