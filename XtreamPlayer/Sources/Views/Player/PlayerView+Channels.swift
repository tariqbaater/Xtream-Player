import SwiftUI
import AppKit

extension PlayerView {
    // MARK: Live channels

    /// The list the player is stepping through, so another channel can be picked
    /// without leaving playback. Tapping a row switches the stream in place.
    var liveChannelPanel: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: Theme.Space.mdPlus) {
                    VStack(alignment: .leading, spacing: Theme.Space.tiny) {
                        Text(state.liveQueueTitle)
                            .font(.system(size: Theme.TextSize.subhead, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text(channelCountLabel)
                            .font(.system(size: Theme.TextSize.meta))
                            .foregroundStyle(.white.opacity(0.5))
                            .lineLimit(1)
                    }
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

                    channelSearchField

                    Button { showChannels = false } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: Theme.TextSize.meta, weight: .bold))
                            .foregroundStyle(.white.opacity(0.8))
                            .frame(width: 22, height: 22)
                            .themeGlass(.control, shape: Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help("Hide channels")
                    .accessibilityLabel("Hide channels")
                }
                .padding(Theme.Space.xxl)

                Divider().overlay(.white.opacity(0.1))

                ScrollViewReader { proxy in
                    ScrollView {
                        if filteredChannels.isEmpty && !channelSearch.isEmpty {
                            emptyChannelSearch
                        } else {
                            LazyVStack(spacing: Theme.Space.tiny) {
                                ForEach(filteredChannels) { channel in
                                    LiveChannelRow(
                                        channel: channel,
                                        selected: channel.id == item.itemID,
                                        selectedLabel: "Playing",
                                        onSelect: { state.playLive(channel) },
                                        onPlay: { state.playLive(channel) }
                                    )
                                    .id(channel.id)
                                }
                            }
                            .padding(Theme.Space.md)
                        }
                    }
                    .task {
                        // One tick for the lazy stack to exist before scrolling.
                        try? await Task.sleep(nanoseconds: 80_000_000)
                        proxy.scrollTo(item.itemID, anchor: .center)
                    }
                }
            }
            .frame(width: 340)
            .themeGlass(.panel, shape: Rectangle())
            .overlay(alignment: .trailing) { Divider().overlay(.white.opacity(0.1)) }
            .transition(.move(edge: .leading))
            Spacer()
        }
    }

    var filteredChannels: [CatalogItem] {
        let query = channelSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return state.liveQueue }
        return state.liveQueue.filter { $0.title.lowercased().contains(query) }
    }

    var channelCountLabel: String {
        let total = state.liveQueue.count
        guard !channelSearch.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return "\(total) channel\(total == 1 ? "" : "s")"
        }
        return "\(filteredChannels.count) of \(total) channels"
    }

    var channelSearchField: some View {
        HStack(spacing: Theme.Space.xsPlus) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: Theme.TextSize.caption, weight: .semibold))
                .foregroundStyle(.white.opacity(0.5))

            TextField("Search", text: $channelSearch)
                .textFieldStyle(.plain)
                .font(.system(size: Theme.TextSize.meta))
                .foregroundStyle(.white)
                .accessibilityLabel("Search channels")

            if !channelSearch.isEmpty {
                Button { channelSearch = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: Theme.TextSize.caption))
                        .foregroundStyle(.white.opacity(0.5))
                }
                .buttonStyle(.plain)
                .help("Clear search")
                .accessibilityLabel("Clear channel search")
            }
        }
        .padding(.horizontal, Theme.Space.smPlus)
        .padding(.vertical, Theme.Space.xsPlus)
        .frame(width: 150)
        .themeGlass(.control, shape: RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous)
                .stroke(Theme.stroke)
        )
    }

    var emptyChannelSearch: some View {
        VStack(spacing: Theme.Space.smPlus) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: Theme.TextSize.title, weight: .light))
                .foregroundStyle(.white.opacity(0.45))
            Text("No channel matches “\(channelSearch)”")
                .font(.system(size: Theme.TextSize.metaPlus))
                .foregroundStyle(.white.opacity(0.6))
                .multilineTextAlignment(.center)
            Button("Clear Search") { channelSearch = "" }
                .buttonStyle(.plain)
                .font(.system(size: Theme.TextSize.metaPlus, weight: .semibold))
                .foregroundStyle(Theme.accentSoft)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, Theme.Space.huge)
        .padding(.horizontal, Theme.Space.xl)
    }
}
