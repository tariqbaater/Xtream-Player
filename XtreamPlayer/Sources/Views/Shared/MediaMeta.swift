import SwiftUI

/// One line of facts under a hero title, in Apple TV's order: release year,
/// star rating, runtime, a hairline, then genres.
struct MediaMetaRow: View {
    var year: Int?
    var rating: Double?
    var runtime: String?
    var certification: String?
    var genres: String?
    var foreground: Color = .white.opacity(0.92)

    private var hasLeadingFacts: Bool {
        year != nil || (rating ?? 0) > 0 || runtime != nil || certification != nil
    }

    var body: some View {
        HStack(spacing: Theme.Space.xl) {
            if let year {
                fact(icon: "calendar", text: String(year))
            }
            if let rating, rating > 0 {
                HStack(spacing: Theme.Space.xsPlus) {
                    Image(systemName: "star.fill")
                        .font(.system(size: Theme.TextSize.meta, weight: .semibold))
                        .foregroundStyle(Theme.rating)
                    Text(Self.ratingText(rating))
                        .monospacedDigit()
                }
            }
            if let runtime {
                fact(icon: "clock", text: runtime)
            }
            if let certification, !certification.isEmpty {
                Text(certification)
                    .font(.system(size: Theme.TextSize.meta, weight: .semibold))
                    .padding(.horizontal, Theme.Space.xsPlus)
                    .padding(.vertical, Theme.Space.hairline)
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.Radius.xxs, style: .continuous)
                            .stroke(foreground.opacity(0.45), lineWidth: 1)
                    )
            }
            if hasLeadingFacts, let genres, !genres.isEmpty {
                Rectangle()
                    .fill(foreground.opacity(0.22))
                    .frame(width: 1, height: 15)
                Text(genres)
                    .lineLimit(1)
            } else if let genres, !genres.isEmpty, !hasLeadingFacts {
                Text(genres)
                    .lineLimit(1)
            }
        }
        .font(.system(size: Theme.TextSize.control, weight: .medium))
        .foregroundStyle(foreground)
        .accessibilityElement(children: .combine)
    }

    private func fact(icon: String, text: String) -> some View {
        HStack(spacing: Theme.Space.xsPlus) {
            Image(systemName: icon)
                .font(.system(size: Theme.TextSize.meta, weight: .regular))
                .foregroundStyle(foreground.opacity(0.7))
            Text(text)
                .monospacedDigit()
        }
    }

    private static func ratingText(_ value: Double) -> String {
        value == value.rounded()
            ? String(format: "%.0f", value)
            : String(format: "%.1f", value)
    }
}

/// Plot with a "More" disclosure, like Apple TV. The button only appears when
/// the collapsed text would actually be clipped: a character-count guess showed
/// More on short plots that already fitted.
struct ExpandablePlot: View {
    let text: String
    var foreground: Color = .white.opacity(0.88)
    var accent: Color = Theme.accentSoft
    var collapsedLines = 3
    var maxWidth: CGFloat = 620

    @State private var expanded = false
    @State private var width: CGFloat = 0

    private var isClipped: Bool {
        guard width > 0 else { return false }
        return Self.lineCount(text: text, width: width, fontSize: Theme.TextSize.row) > collapsedLines
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xsPlus) {
            Text(text)
                .font(.system(size: Theme.TextSize.row))
                .foregroundStyle(foreground)
                .lineLimit(expanded ? nil : collapsedLines)
                .frame(maxWidth: maxWidth, alignment: .leading)

            if isClipped {
                Button {
                    withAnimation(.easeOut(duration: 0.16)) { expanded.toggle() }
                } label: {
                    HStack(spacing: Theme.Space.tiny) {
                        Text(expanded ? "Less" : "More")
                        Image(systemName: expanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: Theme.TextSize.micro, weight: .bold))
                    }
                    .font(.system(size: Theme.TextSize.control, weight: .semibold))
                    .foregroundStyle(accent)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(expanded ? "Show less" : "Show more")
            }
        }
        // Width of the laid-out copy, used to measure the wrapped line count.
        .background(
            GeometryReader { proxy in
                Color.clear
                    .onAppear { width = proxy.size.width }
                    .onChange(of: proxy.size.width) { _, newWidth in width = newWidth }
            }
        )
    }

    /// Wrapped line count for the same font and width SwiftUI uses. AppKit
    /// gives an exact answer; SwiftUI's own text does not expose one.
    private static func lineCount(text: String, width: CGFloat, fontSize: CGFloat) -> Int {
        let font = NSFont.systemFont(ofSize: fontSize)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .paragraphStyle: paragraph,
        ]
        let bounds = (text as NSString).boundingRect(
            with: NSSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: attributes
        )
        let lineHeight = font.ascender - font.descender + font.leading
        guard lineHeight > 0 else { return 0 }
        return Int((bounds.height / lineHeight).rounded(.up))
    }
}

/// Continue-watching state on a hero: a thin bar plus the watched percentage.
struct WatchedProgress: View {
    let progress: Double
    var foreground: Color = Theme.textSecondary

    var body: some View {
        HStack(spacing: Theme.Space.md) {
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.25))
                Capsule()
                    .fill(Theme.accent)
                    .frame(width: max(6, 150 * min(max(progress, 0), 1)))
            }
            .frame(width: 150, height: 5)

            Text("Watched: \(Int((min(max(progress, 0), 1) * 100).rounded()))%")
                .font(.system(size: Theme.TextSize.metaPlus))
                .foregroundStyle(foreground)
                .monospacedDigit()
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Watched \(Int((min(max(progress, 0), 1) * 100).rounded())) percent")
    }
}

/// Shared look for the primary and secondary hero actions.
struct MediaActionLabel: View {
    let icon: String
    let title: String
    var prominent = false

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
    }

    var body: some View {
        HStack(spacing: Theme.Space.sm) {
            if !icon.isEmpty {
                Image(systemName: icon)
                    .font(.system(size: Theme.TextSize.control, weight: .bold))
            }
            Text(title)
                .font(.system(size: Theme.TextSize.control, weight: .semibold))
        }
        .foregroundStyle(prominent ? Theme.onAccent : Color.white.opacity(0.92))
        .padding(.horizontal, Theme.Space.xxxlPlus)
        .frame(height: 36)
        .background(
            shape.fill(prominent ? Theme.accent : Color.white.opacity(0.12))
        )
        .overlay(
            shape.stroke(prominent ? .clear : Color.white.opacity(0.14), lineWidth: 0.5)
        )
        .contentShape(shape)
    }
}

/// Normalises provider runtimes ("99", "01:39:00", "1h 39m") to "1h 39m".
enum RuntimeText {
    static func label(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else { return nil }

        if trimmed.allSatisfy(\.isNumber), let minutes = Int(trimmed) {
            return label(minutes: minutes)
        }

        let parts = trimmed.split(separator: ":").compactMap { Int($0) }
        if parts.count == 3 {
            return label(minutes: parts[0] * 60 + parts[1])
        }
        if parts.count == 2 {
            return label(minutes: parts[0] * 60 + parts[1])
        }
        return trimmed
    }

    private static func label(minutes: Int) -> String {
        guard minutes > 0 else { return "" }
        if minutes < 60 { return "\(minutes)m" }
        let hours = minutes / 60
        let rest = minutes % 60
        return rest == 0 ? "\(hours)h" : "\(hours)h \(rest)m"
    }
}

/// Provider genres arrive as one comma- or pipe-separated string; Apple shows
/// the first couple, not the whole taxonomy.
enum GenreText {
    static func summary(_ raw: String?, limit: Int = 2) -> String? {
        guard let raw else { return nil }
        let names = raw
            .split(whereSeparator: { $0 == "," || $0 == "|" })
            .compactMap { String($0).trimmingCharacters(in: .whitespaces).nonEmpty }
        guard !names.isEmpty else { return nil }
        return names.prefix(limit).joined(separator: ", ")
    }
}
