import SwiftUI

/// Shared chrome for the app's sheets and alerts.
///
/// Apple's dark dialogs read as one surface: a quiet title block, a hairline
/// rule, and a footer where the primary action is the only saturated element.
/// Every dialog in the app uses these pieces so a sheet opened from the account
/// menu looks like the one opened from the command palette.
enum Dialog {
    static let alertWidth: CGFloat = 340
    static let corner: CGFloat = 12
}

// MARK: - Header

struct DialogHeader: View {
    let title: String
    var subtitle: String? = nil
    var onClose: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Space.lg) {
            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                Text(title)
                    .font(.system(size: Theme.TextSize.titleLarge, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: Theme.TextSize.metaPlus))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(subtitle)
                }
            }

            Spacer(minLength: Theme.Space.md)

            if let onClose {
                DialogCloseButton(action: onClose)
            }
        }
        .padding(.horizontal, Theme.Space.xxxlPlus)
        .padding(.top, Theme.Space.xxl)
        .padding(.bottom, Theme.Space.xxl)
    }
}

struct DialogCloseButton: View {
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: Theme.TextSize.caption, weight: .bold))
                .foregroundStyle(hovering ? Theme.textPrimary : Theme.textTertiary)
                .frame(width: 24, height: 24)
                .background(
                    Circle().fill(hovering ? Theme.fillHover : Theme.fillControl)
                )
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .focusEffectDisabled(true)
        .help("Close")
        .accessibilityLabel("Close")
    }
}

// MARK: - Buttons

/// Apple fills only the default action. Secondary actions stay text-only, so
/// the eye has one obvious target per dialog.
struct DialogPrimaryButtonStyle: ButtonStyle {
    var isEnabled = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: Theme.TextSize.row, weight: .semibold))
            .foregroundStyle(Theme.onAccent)
            .padding(.horizontal, Theme.Space.xxxlPlus)
            .frame(height: 28)
            .background(
                Capsule().fill(
                    isEnabled
                        ? (configuration.isPressed ? Theme.accentPressed : Theme.accent)
                        : Theme.fillHover
                )
            )
            .opacity(isEnabled ? 1 : 0.55)
            .contentShape(Capsule())
    }
}

struct DialogTextButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: Theme.TextSize.row, weight: .medium))
            .foregroundStyle(configuration.isPressed ? Theme.textPrimary : Theme.textSecondary)
            .padding(.horizontal, Theme.Space.lg)
            .frame(height: 28)
            .background(
                Capsule().fill(configuration.isPressed ? Theme.fillHover : .clear)
            )
            .contentShape(Capsule())
    }
}

// MARK: - Alert

enum DialogActionRole {
    case standard
    case destructive
}

/// macOS-shaped alert: app icon, bold title, message, then a footer with the
/// cancel action beside the default one.
struct AppAlertCard: View {
    let title: String
    var message: String? = nil
    /// Non-nil turns the card into a prompt with a single text field.
    var fieldPrompt: String? = nil
    var fieldText: Binding<String>? = nil
    let primaryTitle: String
    var role: DialogActionRole = .standard
    let onPrimary: () -> Void
    let secondaryTitle: String
    let onSecondary: () -> Void

    @FocusState private var fieldFocused: Bool

    private var primaryColor: Color {
        role == .destructive ? Theme.destructive : Theme.accent
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: Theme.Space.xl) {
                ZStack {
                    RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
                        .fill(Theme.accent)
                    Image(systemName: "play.tv.fill")
                        .font(.system(size: Theme.TextSize.headline, weight: .bold))
                        .foregroundStyle(Theme.onAccent)
                }
                .frame(width: 38, height: 38)

                VStack(alignment: .leading, spacing: Theme.Space.xs) {
                    Text(title)
                        .font(.system(size: Theme.TextSize.subhead, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)

                    if let message, !message.isEmpty {
                        Text(message)
                            .font(.system(size: Theme.TextSize.metaPlus))
                            .foregroundStyle(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if let fieldText {
                        TextField(fieldPrompt ?? "", text: fieldText)
                            .textFieldStyle(.plain)
                            .font(.system(size: Theme.TextSize.control))
                            .foregroundStyle(Theme.textPrimary)
                            .padding(.horizontal, Theme.Space.md)
                            .frame(height: 26)
                            .background(
                                RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous)
                                    .fill(Theme.fillControl)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous)
                                    .stroke(fieldFocused ? Theme.accentSoft : Theme.stroke, lineWidth: 1)
                            )
                            .focused($fieldFocused)
                            .padding(.top, Theme.Space.xs)
                    }
                }
            }
            .padding(Theme.Space.xxl)

            Rectangle()
                .fill(Theme.stroke)
                .frame(height: 0.5)

            HStack(spacing: Theme.Space.xs) {
                Spacer(minLength: 0)
                Button(secondaryTitle, action: onSecondary)
                    .buttonStyle(DialogTextButtonStyle())
                    .keyboardShortcut(.cancelAction)

                Button(primaryTitle, action: onPrimary)
                    .buttonStyle(alertButtonStyle)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, Theme.Space.mdPlus)
            .padding(.vertical, Theme.Space.sm)
        }
        .frame(width: Dialog.alertWidth)
        .themeGlass(
            .panel,
            shape: RoundedRectangle(cornerRadius: Dialog.corner, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Dialog.corner, style: .continuous)
                .stroke(Theme.overlayStrong, lineWidth: 0.5)
        )
        .themeShadow(.modal)
        .onAppear {
            guard fieldText != nil else { return }
            DispatchQueue.main.async { fieldFocused = true }
        }
    }

    private var alertButtonStyle: DialogAlertButtonStyle {
        DialogAlertButtonStyle(color: primaryColor)
    }
}

private struct DialogAlertButtonStyle: ButtonStyle {
    let color: Color

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: Theme.TextSize.row, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, Theme.Space.xl)
            .frame(height: 26)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous)
                    .fill(configuration.isPressed ? Theme.fillHover : .clear)
            )
            .contentShape(Rectangle())
    }
}

// MARK: - Presentation

extension View {
    /// Themed replacement for `.alert` / `.confirmationDialog`. The dialog is an
    /// overlay, so it keeps the app's material and type instead of the system's
    /// light-mode panel.
    func appAlert(
        _ title: String,
        message: String? = nil,
        fieldPrompt: String? = nil,
        fieldText: Binding<String>? = nil,
        isPresented: Binding<Bool>,
        primaryTitle: String,
        role: DialogActionRole = .standard,
        secondaryTitle: String = "Cancel",
        onPrimary: @escaping () -> Void
    ) -> some View {
        overlay {
            if isPresented.wrappedValue {
                ZStack {
                    Color.black.opacity(0.42)
                        .ignoresSafeArea()
                        .contentShape(Rectangle())
                        .onTapGesture { isPresented.wrappedValue = false }
                        .accessibilityHidden(true)

                    AppAlertCard(
                        title: title,
                        message: message,
                        fieldPrompt: fieldPrompt,
                        fieldText: fieldText,
                        primaryTitle: primaryTitle,
                        role: role,
                        onPrimary: {
                            isPresented.wrappedValue = false
                            onPrimary()
                        },
                        secondaryTitle: secondaryTitle,
                        onSecondary: { isPresented.wrappedValue = false }
                    )
                    .transition(.opacity.combined(with: .scale(scale: 0.97)))
                }
                .accessibilityAddTraits(.isModal)
            }
        }
        .animation(.easeOut(duration: 0.14), value: isPresented.wrappedValue)
    }
}
