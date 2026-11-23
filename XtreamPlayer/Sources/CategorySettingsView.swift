import SwiftUI

/// Chooses which provider folders the browsing UI shows. Hidden folders are
/// filtered from the sidebar, the recommendation feed, search, favorites and
/// Continue Watching, and the choice survives reloads and relaunches.
struct CategorySettingsView: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var section: AppState.Section
    @State private var query = ""

    init(initialSection: AppState.Section) {
        _section = State(initialValue: initialSection)
    }

    private var allCategories: [Category] {
        state.allCategories(for: section)
    }

    private var visibleCount: Int {
        allCategories.reduce(0) { total, category in
            total + (state.isCategoryVisible(category.id, in: section) ? 1 : 0)
        }
    }

    private var filteredCategories: [Category] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return allCategories }
        return allCategories.filter { $0.name.localizedCaseInsensitiveContains(text) }
    }

    private var unit: String {
        section == .live ? "channel" : "title"
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(Theme.stroke)
            sectionPicker
            filterRow
            Divider().overlay(Theme.stroke)
            categoryList
            Divider().overlay(Theme.stroke)
            footer
        }
        .frame(width: 560, height: 620)
        .background(Theme.background)
        .preferredColorScheme(.dark)
        .onChange(of: section) { _, _ in
            query = ""
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Categories")
                    .font(.system(size: Theme.TextSize.displayLarge, weight: .bold))
                    .foregroundStyle(Theme.textPrimary)
                Text("Pick the folders you want to see. Hidden folders also stay out of search and recommendations.")
                    .font(.system(size: Theme.TextSize.row))
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 12)

            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: Theme.TextSize.displaySmall))
                    .foregroundStyle(Theme.textTertiary)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Close")
            .accessibilityLabel("Close")
        }
        .padding(20)
    }

    private var sectionPicker: some View {
        Picker("Section", selection: $section) {
            ForEach(AppState.Section.allCases) { section in
                Text(section.title).tag(section)
            }
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, 20)
        .padding(.top, 14)
    }

    private var filterRow: some View {
        VStack(spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: Theme.TextSize.body, weight: .semibold))
                    .foregroundStyle(Theme.textTertiary)

                TextField("Filter categories", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: Theme.TextSize.control))
                    .foregroundStyle(Theme.textPrimary)

                if !query.isEmpty {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: Theme.TextSize.body))
                            .foregroundStyle(Theme.textTertiary)
                    }
                    .buttonStyle(.plain)
                    .help("Clear filter")
                    .accessibilityLabel("Clear filter")
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
                    .fill(Theme.surfaceRaised)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
                    .stroke(Theme.stroke)
            )

            HStack(spacing: 8) {
                Text("\(visibleCount) of \(allCategories.count) shown")
                    .font(.system(size: Theme.TextSize.metaPlus, design: .monospaced))
                    .foregroundStyle(Theme.textTertiary)

                Spacer()

                Button("Show All") {
                    state.showAllCategories(in: section)
                }
                .buttonStyle(.plain)
                .font(.system(size: Theme.TextSize.metaPlus, weight: .medium))
                .foregroundStyle(visibleCount == allCategories.count ? Theme.textTertiary : Theme.accentSoft)
                .disabled(visibleCount == allCategories.count)

                Text("·")
                    .font(.system(size: Theme.TextSize.metaPlus))
                    .foregroundStyle(Theme.textTertiary)

                Button("Hide All") {
                    state.hideAllCategories(in: section)
                }
                .buttonStyle(.plain)
                .font(.system(size: Theme.TextSize.metaPlus, weight: .medium))
                .foregroundStyle(visibleCount == 0 ? Theme.textTertiary : Theme.textSecondary)
                .disabled(visibleCount == 0)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    @ViewBuilder
    private var categoryList: some View {
        if allCategories.isEmpty {
            VStack(spacing: 10) {
                if state.isLoading(section) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Loading \(section.title)…")
                } else {
                    Image(systemName: "folder")
                        .font(.system(size: Theme.TextSize.heroLarge, weight: .light))
                        .foregroundStyle(Theme.textTertiary)
                    Text("No categories yet")
                        .font(.system(size: Theme.TextSize.headline, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                    Text("Load \(section.title) first, then come back here.")
                        .font(.system(size: Theme.TextSize.row))
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if filteredCategories.isEmpty {
            Text("No categories match “\(query)”.")
                .font(.system(size: Theme.TextSize.control))
                .foregroundStyle(Theme.textSecondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(filteredCategories) { category in
                        categoryRow(category)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
        }
    }

    private func categoryRow(_ category: Category) -> some View {
        let visible = state.isCategoryVisible(category.id, in: section)
        let count = state.categoryCount(for: category.id, in: section)
        return HStack(spacing: 12) {
            Image(systemName: section == .live ? "dot.radiowaves.left.and.right" : "folder.fill")
                .font(.system(size: Theme.TextSize.body, weight: .semibold))
                .foregroundStyle(visible ? Theme.accentSoft : Theme.textTertiary)
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 2) {
                Text(category.name)
                    .font(.system(size: Theme.TextSize.controlPlus, weight: visible ? .medium : .regular))
                    .foregroundStyle(visible ? Theme.textPrimary : Theme.textTertiary)
                    .lineLimit(1)

                Text("\(count) \(unit)\(count == 1 ? "" : "s")")
                    .font(.system(size: Theme.TextSize.meta, design: .monospaced))
                    .foregroundStyle(Theme.textTertiary)
            }

            Spacer(minLength: 8)

            Toggle("Show \(category.name)", isOn: Binding(
                get: { state.isCategoryVisible(category.id, in: section) },
                set: { state.setCategory(category.id, visible: $0, in: section) }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.smPlus, style: .continuous)
                .fill(visible ? Theme.surfaceRaised.opacity(0.55) : .clear)
        )
        .contentShape(Rectangle())
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Text("Hidden folders stay hidden after a reload.")
                .font(.system(size: Theme.TextSize.meta))
                .foregroundStyle(Theme.textTertiary)
            Spacer()
            Button("Done") {
                dismiss()
            }
            .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }
}
