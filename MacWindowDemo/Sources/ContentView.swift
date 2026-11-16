import SwiftUI

struct ContentView: View {
    @State private var selection = "Home"

    private let sections = ["Home", "Live", "Movies", "Series", "Favorites", "Settings"]
    private let cards = Array(1...24)

    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                sidebar
                Divider().opacity(0.25)
                content
            }
            .overlay(alignment: .topTrailing) {
                Text("\(Int(geo.size.width)) × \(Int(geo.size.height))")
                    .font(.system(.caption, design: .monospaced))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.black.opacity(0.55), in: Capsule())
                    .overlay(Capsule().stroke(.white.opacity(0.15)))
                    .padding(16)
            }
        }
        .frame(minWidth: 640, minHeight: 420)
        .background(Color(white: 0.07))
        .preferredColorScheme(.dark)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("VAR")
                .font(.system(size: 22, weight: .heavy, design: .rounded))
                .foregroundStyle(.red)
                .padding(.horizontal, 16)
                .padding(.top, 18)
                .padding(.bottom, 10)

            ForEach(sections, id: \.self) { name in
                Button {
                    selection = name
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: icon(for: name))
                            .frame(width: 18)
                        Text(name)
                        Spacer()
                    }
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(selection == name ? .white : .white.opacity(0.62))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(
                        RoundedRectangle(cornerRadius: 7)
                            .fill(selection == name ? .white.opacity(0.10) : .clear)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 8)
            }
            Spacer()
        }
        .frame(width: 200)
        .background(Color(white: 0.10))
    }

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text(selection)
                        .font(.system(size: 24, weight: .bold))
                    Spacer()
                }

                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 170, maximum: 260), spacing: 14)],
                    spacing: 14
                ) {
                    ForEach(cards, id: \.self) { i in
                        card(i)
                    }
                }
            }
            .padding(20)
        }
    }

    private func card(_ i: Int) -> some View {
        RoundedRectangle(cornerRadius: 12)
            .fill(
                LinearGradient(
                    colors: palette[i % palette.count],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .aspectRatio(16 / 10, contentMode: .fit)
            .overlay(alignment: .bottomLeading) {
                Text("Item \(i)")
                    .font(.system(size: 12, weight: .semibold))
                    .padding(8)
                    .background(.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 6))
                    .padding(8)
            }
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(.white.opacity(0.08))
            )
    }

    private let palette: [[Color]] = [
        [.red.opacity(0.75), .orange.opacity(0.55)],
        [.blue.opacity(0.7), .purple.opacity(0.55)],
        [.teal.opacity(0.7), .green.opacity(0.5)],
        [.pink.opacity(0.65), .red.opacity(0.5)],
        [.indigo.opacity(0.7), .cyan.opacity(0.45)],
        [.orange.opacity(0.7), .yellow.opacity(0.45)]
    ]

    private func icon(for name: String) -> String {
        switch name {
        case "Home": return "house.fill"
        case "Live": return "dot.radiowaves.left.and.right"
        case "Movies": return "film.fill"
        case "Series": return "rectangle.stack.fill"
        case "Favorites": return "heart.fill"
        default: return "gearshape.fill"
        }
    }
}
