import SwiftUI

struct LoginView: View {
    @EnvironmentObject private var state: AppState
    @FocusState private var focus: Field?

    /// Set when presented as a sheet over the main window (Switch Source).
    var onCancel: (() -> Void)? = nil

    private enum Field: Hashable { case name, server, username, password, m3uURL, m3uText }

    var body: some View {
        ZStack {
            background

            ScrollView {
                VStack(spacing: Theme.Space.jumboPlus) {
                    header
                    card
                    footnote
                }
                .frame(maxWidth: 440)
                .padding(.vertical, Theme.Space.hugePlus)
                .frame(maxWidth: .infinity)
            }
        }
        .onAppear { setInitialFocus() }
        .task {
            // The window isn't key yet when onAppear runs, so focus would be lost.
            try? await Task.sleep(nanoseconds: 350_000_000)
            if focus == nil { setInitialFocus() }
        }
    }

    // MARK: Pieces

    private var background: some View {
        ZStack {
            Theme.background
            RadialGradient(
                colors: [Theme.accent.opacity(0.16), .clear],
                center: .init(x: 0.25, y: 0.05),
                startRadius: 10,
                endRadius: 620
            )
            RadialGradient(
                colors: [Theme.loginGlow, .clear],
                center: .init(x: 0.9, y: 0.95),
                startRadius: 10,
                endRadius: 560
            )
            Theme.Cinematic.Scrim.loginVignette.gradient
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .ignoresSafeArea()
    }

    private var header: some View {
        VStack(spacing: Theme.Space.xl) {
            ZStack {
                RoundedRectangle(cornerRadius: Theme.Radius.xxxl, style: .continuous)
                    .fill(Theme.accentGradient)
                    .frame(width: 60, height: 60)
                    .themeShadow(.accentGlow)
                Image(systemName: "play.tv.fill")
                    .font(.system(size: Theme.TextSize.hero, weight: .bold))
                    .foregroundStyle(Theme.onAccent)
            }

            VStack(spacing: Theme.Space.xs) {
                Text("Xtream Player")
                    .font(.system(size: Theme.TextSize.displayWide, weight: .heavy, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
                Text(state.sourceKind == .m3u
                     ? "Connect to an M3U playlist"
                     : "Sign in with the details from your IPTV provider")
                    .font(.system(size: Theme.TextSize.control))
                    .foregroundStyle(Theme.textSecondary)
            }
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xxl) {
            Picker("Source", selection: $state.sourceKind) {
                ForEach(SourceKind.allCases) { source in
                    Text(source.title).tag(source)
                }
            }
            .pickerStyle(.segmented)

            fieldLabel("Source Name")
            FieldShell(icon: "tag") {
                TextField(
                    state.sourceKind == .m3u ? "e.g. Living Room M3U" : "e.g. Home Xtream",
                    text: $state.sourceName
                )
                .textFieldStyle(.plain)
                .font(.system(size: Theme.TextSize.subhead))
                .focused($focus, equals: .name)
                .accessibilityLabel("Source name")
                .onSubmit { focus = state.sourceKind == .m3u ? .m3uURL : .server }
            }

            switch state.sourceKind {
            case .xtream: xtreamFields
            case .m3u: m3uFields
            }

            if let error = state.loginError {
                HStack(alignment: .top, spacing: Theme.Space.smPlus) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: Theme.TextSize.body))
                        .foregroundStyle(Theme.warning)
                    Text(error)
                        .font(.system(size: Theme.TextSize.row))
                        .foregroundStyle(Theme.warning)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, Theme.Space.tiny)
            }

            Button(action: submit) {
                HStack(spacing: Theme.Space.md) {
                    if state.isLoggingIn {
                        ProgressView()
                            .controlSize(.small)
                            .tint(Theme.onAccent)
                    }
                    Text(state.isLoggingIn ? "Connecting…" : "Connect")
                        .font(.system(size: Theme.TextSize.subhead, weight: .semibold))
                    if !state.isLoggingIn {
                        Image(systemName: "arrow.right")
                            .font(.system(size: Theme.TextSize.body, weight: .bold))
                    }
                }
                .foregroundStyle(Theme.onAccent)
                .frame(maxWidth: .infinity)
                .padding(.vertical, Theme.Space.lg)
                .background(
                    RoundedRectangle(cornerRadius: Theme.Radius.mdPlus, style: .continuous)
                        .fill(Theme.accentGradient)
                )
                .opacity(state.isLoggingIn ? 0.75 : 1)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(state.isLoggingIn)
            .padding(.top, Theme.Space.xs)

            Toggle(
                state.sourceKind == .m3u
                    ? "Remember this playlist on this Mac"
                    : "Remember credentials on this Mac",
                isOn: $state.rememberPassword
            )
            .toggleStyle(.checkbox)
            .font(.system(size: Theme.TextSize.row))
            .foregroundStyle(Theme.textSecondary)
            .padding(.top, Theme.Space.tiny)

            if let onCancel {
                Button("Cancel", action: onCancel)
                    .buttonStyle(.plain)
                    .focusEffectDisabled(true)
                    .font(.system(size: Theme.TextSize.row))
                    .foregroundStyle(Theme.textSecondary)
                    .frame(maxWidth: .infinity)
                    .padding(.top, Theme.Space.tiny)
            }
        }
        .padding(Theme.Space.jumbo)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.xxxl, style: .continuous)
                .fill(Theme.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.xxxl, style: .continuous)
                .stroke(Theme.stroke)
        )
        .themeShadow(.panel)
    }

    private var xtreamFields: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xxl) {
            fieldLabel("Server")
            FieldShell(icon: "globe") {
                TextField("http://example.com:8080", text: $state.server)
                    .textFieldStyle(.plain)
                    .font(.system(size: Theme.TextSize.subhead))
                    .textContentType(.URL)
                    .focused($focus, equals: .server)
                    .accessibilityLabel("Server address")
                    .onSubmit { focus = .username }
            }

            fieldLabel("Username")
            FieldShell(icon: "person") {
                TextField("username", text: $state.username)
                    .textFieldStyle(.plain)
                    .font(.system(size: Theme.TextSize.subhead))
                    .textContentType(.username)
                    .focused($focus, equals: .username)
                    .accessibilityLabel("Username")
                    .onSubmit { focus = .password }
            }

            fieldLabel("Password")
            FieldShell(icon: "key") {
                SecureField("password", text: $state.password)
                    .textFieldStyle(.plain)
                    .font(.system(size: Theme.TextSize.subhead))
                    .textContentType(.password)
                    .focused($focus, equals: .password)
                    .accessibilityLabel("Password")
                    .onSubmit { submit() }
            }
        }
    }

    private var m3uFields: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xl) {
            fieldLabel("Playlist URL")
            FieldShell(icon: "link") {
                TextField("https://example.com/playlist.m3u8", text: $state.m3uURL)
                    .textFieldStyle(.plain)
                    .font(.system(size: Theme.TextSize.subhead))
                    .textContentType(.URL)
                    .focused($focus, equals: .m3uURL)
                    .accessibilityLabel("Playlist URL")
                    .onSubmit { focus = .m3uText }
            }

            HStack(spacing: Theme.Space.lg) {
                Rectangle().fill(Theme.stroke).frame(height: 1)
                Text("OR PASTE")
                    .font(.system(size: Theme.TextSize.caption, weight: .semibold))
                    .foregroundStyle(Theme.textTertiary)
                Rectangle().fill(Theme.stroke).frame(height: 1)
            }
            .padding(.vertical, Theme.Space.tiny)

            fieldLabel("M3U Content")
            TextEditor(text: $state.m3uText)
                .font(.system(size: Theme.TextSize.row, design: .monospaced))
                .scrollContentBackground(.hidden)
                .focused($focus, equals: .m3uText)
                .accessibilityLabel("M3U playlist content")
                .frame(height: 118)
                .padding(Theme.Space.sm)
                .background(
                    RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
                        .fill(Theme.fillControl)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
                        .stroke(Theme.stroke)
                )

            Text("Paste the whole playlist, including #EXTM3U and #EXTINF lines. M3U sources provide Live TV only.")
                .font(.system(size: Theme.TextSize.metaPlus))
                .foregroundStyle(Theme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var footnote: some View {
        VStack(spacing: Theme.Space.xsPlus) {
            if state.sourceKind == .m3u {
                Text("The playlist is read on this Mac. Channel URLs go straight to VLC — nothing is sent anywhere else.")
            } else {
                Text("Your credentials go straight to your provider — nothing is sent anywhere else.")
                Text("The address is usually the same one you use in other IPTV apps, e.g. http://host:8080")
            }
        }
        .font(.system(size: Theme.TextSize.metaPlus))
        .foregroundStyle(Theme.textTertiary)
        .multilineTextAlignment(.center)
    }

    private func fieldLabel(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.system(size: Theme.TextSize.captionPlus, weight: .semibold))
            .tracking(1.1)
            .foregroundStyle(Theme.textTertiary)
            .padding(.horizontal, Theme.Space.hairline)
    }

    private func setInitialFocus() {
        if state.sourceName.trimmingCharacters(in: .whitespaces).isEmpty {
            focus = .name
            return
        }
        switch state.sourceKind {
        case .xtream:
            focus = state.server.isEmpty ? .server : .username
        case .m3u:
            focus = state.m3uURL.isEmpty ? .m3uURL : .m3uText
        }
    }

    private func submit() {
        focus = nil
        switch state.sourceKind {
        case .xtream:
            Task { await state.login() }
        case .m3u:
            Task { await state.loginM3U(url: state.m3uURL, text: state.m3uText) }
        }
    }
}

/// Text field container with a leading symbol.
private struct FieldShell<Content: View>: View {
    let icon: String
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: Theme.Space.lg) {
            Image(systemName: icon)
                .font(.system(size: Theme.TextSize.control, weight: .semibold))
                .foregroundStyle(Theme.textTertiary)
                .frame(width: 16)
            content
                .foregroundStyle(Theme.textPrimary)
        }
        .padding(.horizontal, Theme.Space.xl)
        .padding(.vertical, Theme.Space.mdPlus)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
                .fill(Theme.fillControl)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
                .stroke(Theme.stroke)
        )
    }
}
