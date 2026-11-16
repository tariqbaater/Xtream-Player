import SwiftUI

enum Theme {
    static let background = Color(red: 0.043, green: 0.047, blue: 0.058)
    static let surface = Color(red: 0.070, green: 0.077, blue: 0.093)
    static let surfaceRaised = Color(red: 0.110, green: 0.120, blue: 0.145)
    static let stroke = Color.white.opacity(0.08)
    static let textPrimary = Color.white.opacity(0.94)
    static let textSecondary = Color.white.opacity(0.55)
    static let textTertiary = Color.white.opacity(0.35)
    static let accent = Color(red: 0.93, green: 0.28, blue: 0.24)
    static let accentSoft = Color(red: 0.98, green: 0.56, blue: 0.28)

    static var accentGradient: LinearGradient {
        LinearGradient(colors: [accent, accentSoft], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

// MARK: - Remote images

struct RemoteImage: View {
    let url: URL?
    var contentMode: ContentMode = .fill

    var body: some View {
        AsyncImage(
            url: url,
            transaction: Transaction(animation: .easeOut(duration: 0.18))
        ) { phase in
            switch phase {
            case .success(let image):
                image
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            case .failure:
                placeholder(loading: false)
            case .empty:
                placeholder(loading: true)
            @unknown default:
                placeholder(loading: false)
            }
        }
        .clipped()
    }

    private func placeholder(loading: Bool) -> some View {
        ZStack {
            LinearGradient(
                colors: [Theme.surfaceRaised, Theme.surface],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            if loading {
                ProgressView()
                    .controlSize(.small)
                    .tint(Theme.textTertiary)
            } else {
                Image(systemName: "photo")
                    .font(.system(size: 20, weight: .light))
                    .foregroundStyle(Theme.textTertiary)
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
        VStack(spacing: 12) {
            if spinner {
                ProgressView()
                    .controlSize(.large)
                    .tint(Theme.textSecondary)
                    .padding(.bottom, 2)
            } else if let icon {
                Image(systemName: icon)
                    .font(.system(size: 34, weight: .light))
                    .foregroundStyle(Theme.textTertiary)
            }

            Text(title)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)

            Text(message)
                .font(.system(size: 12))
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)

            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 7)
                    .background(Theme.accentGradient, in: Capsule())
                    .padding(.top, 4)
            }
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
