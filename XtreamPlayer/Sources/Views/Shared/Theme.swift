import AppKit
import SwiftUI

/// Single source of truth for the app's visual language. The palette follows
/// Apple's dark, screen-first language: one action blue, near-black surfaces,
/// quiet separators, and scrims that exist only to keep text legible over
/// artwork. Views should name roles here rather than repeat raw numbers.
enum Theme {
    // MARK: Core palette

    /// #1D1C1F — window and content backdrop.
    static let background = Color(red: 0.11373, green: 0.10980, blue: 0.12157)
    static let surface = Color(red: 0.070, green: 0.077, blue: 0.093)
    static let surfaceRaised = Color(red: 0.110, green: 0.120, blue: 0.145)
    /// Finder-style browser split: the sidebar reads one step darker than the
    /// content pane, so the traffic lights sit on a clearly defined panel.
    static let sidebarSurface = Color(red: 0.105, green: 0.107, blue: 0.113)
    /// Matches the window backdrop so artwork sits on one continuous dark field.
    static let browserSurface = Color(red: 0.11373, green: 0.10980, blue: 0.12157)
    static let sidebarSelection = Color.white.opacity(0.11)
    static let sidebarHover = Color.white.opacity(0.055)
    /// Apple Action Blue. Used for focus, selection, progress and primary CTAs.
    static let accent = Color(red: 0, green: 0.40, blue: 0.80)
    /// Dark-mode lift of the same blue for text and outlines over artwork.
    static let accentSoft = Color(red: 0.10, green: 0.51, blue: 0.95)
    static let accentPressed = Color(red: 0, green: 0.31, blue: 0.64)
    /// Semantic live/error red. Kept separate from the interaction colour.
    static let live = Color(red: 0.95, green: 0.30, blue: 0.26)
    /// Non-destructive warning amber (EPG staleness, sign-in retries).
    static let warning = Color(red: 0.98, green: 0.62, blue: 0.20)

    // MARK: Text

    /// #EFFFF1 — warm white for titles and primary copy.
    static let textPrimary = Color(red: 0.93725, green: 1.0, blue: 0.94510)
    static let textSecondary = Color.white.opacity(0.55)
    /// 0.35 on this background is below WCAG AA for small text; 0.58 keeps the
    /// quiet hierarchy while staying legible at 10–11 pt.
    static let textTertiary = Color.white.opacity(0.58)
    /// Text on a hovered row that has not been selected.
    static let textHover = Color.white.opacity(0.85)
    /// Foreground on an accent-filled button.
    static let onAccent = Color.white

    // MARK: Borders

    static let stroke = Color.white.opacity(0.08)
    /// Control outlines, slider tracks and quiet filled circles/capsules.
    static let overlayStrong = Color.white.opacity(0.12)
    /// Focus rings and pressed controls.
    static let overlayStronger = Color.white.opacity(0.14)
    /// Hovered control outlines.
    static let overlayEmphasis = Color.white.opacity(0.20)

    // MARK: Fills

    static let fillSubtle = Color.white.opacity(0.03)
    static let fillQuiet = Color.white.opacity(0.05)
    static let fillControl = Color.white.opacity(0.055)
    static let fillCapsule = Color.white.opacity(0.06)
    static let fillHoverQuiet = Color.white.opacity(0.07)
    static let fillHover = Color.white.opacity(0.09)
    static let fillSelected = Color.white.opacity(0.10)
    /// Hit-tested spacer that must remain invisible.
    static let fillInvisible = Color.black.opacity(0.001)
    /// Track behind progress and playback fills.
    static let progressTrack = Color.white.opacity(0.22)

    // MARK: Semantic

    /// Healthy connection / live indicator.
    static let success = Color(red: 0.30, green: 0.85, blue: 0.50)
    /// Favorites: a light pinkish red so a kept title reads as a heart.
    static let favorite = Color(red: 1.00, green: 0.45, blue: 0.55)
    /// Ratings keep their warm gold, independent of the favorite accent.
    static let rating = Color(red: 0.98, green: 0.82, blue: 0.31)
    /// Destructive actions and error emphasis.
    static let danger = Color(red: 0.95, green: 0.55, blue: 0.45)
    /// Apple's system red for destructive menu rows and alert actions. Kept
    /// apart from `danger`, which is the warmer error tint.
    static let destructive = Color(red: 0.99, green: 0.30, blue: 0.25)
    /// Dark veil behind sheets and over artwork.
    static let scrim = Color.black.opacity(0.35)
    /// Stronger veil behind the command palette.
    static let scrimStrong = Color.black.opacity(0.55)
    /// Cool wash behind the sign-in panel.
    static let loginGlow = Color(red: 0.20, green: 0.35, blue: 0.70).opacity(0.14)

    // MARK: Menus

    /// Popover surface. Menus read a step lighter than the window, the way
    /// macOS and Apple's own apps present a floating menu over dark content.
    static let menuSurface = Color(red: 0.173, green: 0.173, blue: 0.184)
    static let menuStroke = Color.white.opacity(0.08)
    static let menuHover = Color.white.opacity(0.09)

    // MARK: Gradients

    /// A value type, so one instance can be shared by every progress bar and
    /// hovered card instead of rebuilding it in each hot body.
    static let accentGradient = LinearGradient(
        colors: [accent, accentSoft], startPoint: .topLeading, endPoint: .bottomTrailing
    )

    /// Cinematic browse tokens. Focus is expressed with gentle scale and a
    /// restrained blue outline; scrims are functional overlays over artwork,
    /// never decoration for their own sake.
    enum Cinematic {
        static let focusScale: CGFloat = 1.04
        static let focusStroke = accentSoft.opacity(0.90)
        static let focusGlow = accent.opacity(0.24)

        static let scrimBadge = Color.black.opacity(0.66)
        static let scrimControl = Color.black.opacity(0.55)
        static let scrimPanel = Color.black.opacity(0.82)
        static let textOnArtwork = Color.white.opacity(0.92)

        /// Near-black Apple TV-style tiles, a step above the app background.
        static let tile = Color(red: 0.153, green: 0.153, blue: 0.161)
        static let tileRaised = Color(red: 0.165, green: 0.165, blue: 0.173)
        static let tileDeep = Color(red: 0.145, green: 0.145, blue: 0.153)

        /// Apple TV-style translucent surfaces. The material supplies blur and
        /// vibrancy; the tint keeps it cinematic over bright artwork and video.
        enum Glass {
            case subtle
            case control
            case panel

            var material: Material {
                switch self {
                case .subtle: return .ultraThinMaterial
                case .control: return .thinMaterial
                case .panel: return .regularMaterial
                }
            }

            var tint: Color {
                switch self {
                case .subtle: return Color.black.opacity(0.10)
                case .control: return Color.black.opacity(0.22)
                case .panel: return Color.black.opacity(0.42)
                }
            }

            var stroke: Color {
                switch self {
                case .subtle: return Color.white.opacity(0.09)
                case .control: return Color.white.opacity(0.15)
                case .panel: return Color.white.opacity(0.18)
                }
            }

            var highlight: LinearGradient {
                LinearGradient(
                    colors: [Color.white.opacity(0.10), .clear],
                    startPoint: .top,
                    endPoint: .center
                )
            }
        }

        enum Scrim {
            case card
            case preview
            case playerTop
            case playerBottom
            case loginVignette

            var gradient: LinearGradient {
                switch self {
                case .card:
                    return LinearGradient(
                        colors: [.clear, Color.black.opacity(0.72)],
                        startPoint: .top, endPoint: .bottom
                    )
                case .preview:
                    return LinearGradient(
                        colors: [Color.black.opacity(0.52), .clear, .clear, Color.black.opacity(0.62)],
                        startPoint: .top, endPoint: .bottom
                    )
                case .playerTop:
                    return LinearGradient(
                        colors: [Color.black.opacity(0.76), .clear],
                        startPoint: .top, endPoint: .bottom
                    )
                case .playerBottom:
                    return LinearGradient(
                        colors: [.clear, Color.black.opacity(0.84)],
                        startPoint: .top, endPoint: .bottom
                    )
                case .loginVignette:
                    return LinearGradient(
                        colors: [.clear, Color.black.opacity(0.32)],
                        startPoint: .top, endPoint: .bottom
                    )
                }
            }
        }
    }

    // MARK: Scales

    enum Radius {
        static let xxs: CGFloat = 2
        static let xs: CGFloat = 4
        static let xsPlus: CGFloat = 5
        static let sm: CGFloat = 6
        static let smPlus: CGFloat = 7
        static let md: CGFloat = 8
        static let mdPlus: CGFloat = 9
        static let lg: CGFloat = 10
        static let xl: CGFloat = 12
        static let xxl: CGFloat = 14
        static let xxxl: CGFloat = 16
    }

    /// Exact spacing steps already in use. These are intentionally not
    /// normalised yet — collapsing near-duplicates (6/7/8/9, 12/14/16) changes
    /// real layouts and needs side-by-side visual QA. Keeping the scale here
    /// makes the duplication visible and gives views one place to tune it.
    enum Space {
        static let hairline: CGFloat = 1
        static let tiny: CGFloat = 2
        static let tinyPlus: CGFloat = 3
        static let xs: CGFloat = 4
        static let xsPlus: CGFloat = 5
        static let sm: CGFloat = 6
        static let smPlus: CGFloat = 7
        static let md: CGFloat = 8
        static let mdPlus: CGFloat = 9
        static let lg: CGFloat = 10
        static let lgPlus: CGFloat = 11
        static let xl: CGFloat = 12
        static let xlPlus: CGFloat = 13
        static let xxl: CGFloat = 14
        static let xxlPlus: CGFloat = 16
        static let xxxl: CGFloat = 18
        static let xxxlPlus: CGFloat = 20
        static let jumbo: CGFloat = 22
        static let jumboPlus: CGFloat = 26
        static let huge: CGFloat = 40
        static let hugePlus: CGFloat = 60
        static let massive: CGFloat = 96
    }

    /// Exact sizes already in use. A later pass can reduce the number of steps
    /// once there is time for side-by-side visual QA.
    enum TextSize {
        static let micro: CGFloat = 8
        static let microPlus: CGFloat = 8.5
        static let caption: CGFloat = 9
        static let captionPlus: CGFloat = 9.5
        static let meta: CGFloat = 10
        static let metaPlus: CGFloat = 10.5
        static let body: CGFloat = 11
        static let row: CGFloat = 11.5
        static let control: CGFloat = 12
        static let controlPlus: CGFloat = 12.5
        static let subhead: CGFloat = 13
        static let headline: CGFloat = 14
        static let titleSmall: CGFloat = 15
        static let title: CGFloat = 16
        static let titleLarge: CGFloat = 17
        static let displaySmall: CGFloat = 18
        static let displayCompact: CGFloat = 19
        static let display: CGFloat = 20
        static let displayLarge: CGFloat = 22
        static let displayWide: CGFloat = 24
        static let hero: CGFloat = 26
        static let heroLarge: CGFloat = 28
        static let emptyStateIcon: CGFloat = 34
    }

    /// Shared frame for the info, episode and trailer pop-ups. Keeping one size
    /// means moving between them never resizes the dialog under the pointer.
    enum Dialog {
        static let width: CGFloat = 760
        static let height: CGFloat = 600
        static let messageWidth: CGFloat = 420
    }

    /// AppKit counterparts for controls that are not SwiftUI views.
    enum AppKitColors {
        static let textHover = NSColor.white.withAlphaComponent(0.85)
        static let success = NSColor(red: 0.30, green: 0.85, blue: 0.50, alpha: 1)
    }

    /// Named shadow recipes used by panels, controls and the player overlay.
    enum Shadow {
        case dropdown
        case accentGlow
        case panel
        case card
        case cardHover
        case cardRest
        case focus
        case hero
        case floating
        case modal

        var color: Color {
            switch self {
            case .dropdown: return Color.black.opacity(0.55)
            case .accentGlow: return Theme.accent.opacity(0.45)
            case .panel: return Color.black.opacity(0.35)
            case .card: return Color.black.opacity(0.35)
            case .cardHover: return Color.black.opacity(0.5)
            case .cardRest: return Color.black.opacity(0.2)
            case .focus: return Theme.Cinematic.focusGlow
            case .hero: return Color.black.opacity(0.55)
            case .floating: return Color.black.opacity(0.45)
            case .modal: return Color.black.opacity(0.5)
            }
        }

        var radius: CGFloat {
            switch self {
            case .dropdown: return 16
            case .accentGlow: return 18
            case .panel: return 30
            case .card: return 14
            case .cardHover: return 12
            case .cardRest: return 5
            case .focus: return 24
            case .hero: return 28
            case .floating: return 18
            case .modal: return 30
            }
        }

        var y: CGFloat {
            switch self {
            case .dropdown, .floating: return 8
            case .accentGlow, .card, .cardHover: return 6
            case .panel: return 14
            case .modal: return 12
            case .cardRest: return 3
            case .focus, .hero: return 10
            }
        }
    }
}

extension View {
    /// Applies one of the app's named shadow recipes.
    func themeShadow(_ style: Theme.Shadow) -> some View {
        shadow(color: style.color, radius: style.radius, y: style.y)
    }

    /// Functional legibility scrim over artwork or video. It never receives
    /// input and never appears in the accessibility tree.
    func themeArtworkScrim(_ style: Theme.Cinematic.Scrim) -> some View {
        overlay {
            style.gradient
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    /// Frosted, translucent surface with a quiet top-edge highlight. Use this
    /// for controls and panels that need depth without competing with video.
    @ViewBuilder
    func themeGlass<S: Shape>(_ style: Theme.Cinematic.Glass, shape: S) -> some View {
        background {
            ZStack {
                shape.fill(style.material)
                shape.fill(style.tint)
                shape.fill(style.highlight)
                shape.stroke(style.stroke, lineWidth: 0.5)
            }
        }
    }
}

// MARK: - Empty / error state

struct StateView: View {
    let icon: String?
    let title: String
    let message: String
    var actionTitle: String? = nil
    var spinner = false
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: Theme.Space.xl) {
            if spinner {
                ProgressView()
                    .controlSize(.large)
                    .tint(Theme.textSecondary)
                    .padding(.bottom, Theme.Space.tiny)
            } else if let icon {
                Image(systemName: icon)
                    .font(.system(size: Theme.TextSize.emptyStateIcon, weight: .light))
                    .foregroundStyle(Theme.textTertiary)
            }

            Text(title)
                .font(.system(size: Theme.TextSize.title, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)

            Text(message)
                .font(.system(size: Theme.TextSize.control))
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: Theme.Dialog.messageWidth)

            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(DialogPrimaryButtonStyle())
                    .padding(.top, Theme.Space.xs)
            }
        }
        .padding(Theme.Space.huge)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
