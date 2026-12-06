import SwiftUI

struct InterfacePreviewView: View {
    @State private var selectedSection: InterfacePreviewSection = .installed

    var body: some View {
        TabView(selection: $selectedSection) {
            InterfacePreviewInstalledView()
                .tabItem {
                    Label(
                        InterfacePreviewSection.installed.rawValue,
                        systemImage: InterfacePreviewSection.installed.systemImage
                    )
                }
                .tag(InterfacePreviewSection.installed)

            InterfacePreviewFilesView()
                .tabItem {
                    Label(
                        InterfacePreviewSection.files.rawValue,
                        systemImage: InterfacePreviewSection.files.systemImage
                    )
                }
                .tag(InterfacePreviewSection.files)

            InterfacePreviewSearchView()
                .tabItem {
                    Label(
                        InterfacePreviewSection.search.rawValue,
                        systemImage: InterfacePreviewSection.search.systemImage
                    )
                }
                .tag(InterfacePreviewSection.search)
        }
        .tint(AppTheme.accent)
        .preferredColorScheme(.dark)
        .toolbarBackground(AppTheme.pageBackground, for: .tabBar)
        .toolbarBackground(.visible, for: .tabBar)
        .background(AppTheme.pageBackground)
    }
}

private struct InterfacePreviewInstalledView: View {
    @State private var searchText = ""

    private var filteredItems: [InterfacePreviewInstalledItem] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return InterfacePreviewData.installedItems }
        return InterfacePreviewData.installedItems.filter { item in
            item.name.localizedCaseInsensitiveContains(query)
                || item.author.localizedCaseInsensitiveContains(query)
                || item.summary.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                AppSearchField(
                    text: $searchText,
                    prompt: "Search installed",
                    clearLabel: "Clear search"
                )

                List(filteredItems) { item in
                    HStack(spacing: 12) {
                        AppRowIcon(systemName: "shippingbox.fill")

                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.name)
                                .font(.headline)
                            Text(item.author)
                                .font(.caption)
                                .foregroundStyle(AppTheme.mutedText)
                            Text(item.summary)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }

                        Spacer(minLength: 8)

                        Text(item.version)
                            .font(.caption.monospaced())
                            .foregroundStyle(AppTheme.accent)
                    }
                    .padding(.vertical, 4)
                }
                .listStyle(.insetGrouped)
                .scrollContentBackground(.hidden)
                .listRowBackground(AppTheme.cardBackground)
                .background(AppTheme.pageBackground)
            }
            .background(AppTheme.pageBackground)
            .navigationTitle(InterfacePreviewSection.installed.rawValue)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(AppTheme.pageBackground, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
        }
    }
}

private struct InterfacePreviewFilesView: View {
    @State private var searchText = ""

    private var filteredItems: [InterfacePreviewFileItem] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return InterfacePreviewData.fileItems }
        return InterfacePreviewData.fileItems.filter { item in
            item.name.localizedCaseInsensitiveContains(query)
                || item.detail.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                AppSearchField(
                    text: $searchText,
                    prompt: "Search files",
                    clearLabel: "Clear search"
                )

                List(filteredItems) { item in
                    HStack(spacing: 12) {
                        AppRowIcon(
                            systemName: item.isDirectory ? "folder.fill" : "doc.text.fill",
                            tint: item.isDirectory ? AppTheme.accent : AppTheme.silver
                        )

                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.name)
                                .font(.headline)
                            Text(item.detail)
                                .font(.caption)
                                .foregroundStyle(AppTheme.mutedText)
                        }

                        Spacer()

                        if item.isDirectory {
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .padding(.vertical, 4)
                }
                .listStyle(.insetGrouped)
                .scrollContentBackground(.hidden)
                .listRowBackground(AppTheme.cardBackground)
                .background(AppTheme.pageBackground)
            }
            .background(AppTheme.pageBackground)
            .navigationTitle(InterfacePreviewSection.files.rawValue)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(AppTheme.pageBackground, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
        }
    }
}

private struct InterfacePreviewSearchView: View {
    @State private var searchText = ""

    private var query: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var results: [InterfacePreviewSearchResult] {
        guard !query.isEmpty else { return [] }
        return InterfacePreviewData.searchResults.filter { result in
            result.name.localizedCaseInsensitiveContains(query)
                || result.category.localizedCaseInsensitiveContains(query)
                || result.detail.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                AppSearchField(
                    text: $searchText,
                    prompt: "Search interface preview",
                    clearLabel: "Clear search"
                )

                List {
                    if query.isEmpty {
                        InterfacePreviewEmptyState(
                            systemImage: "magnifyingglass",
                            title: "Search the preview",
                            message: "Search local sample data from Installed and Files."
                        )
                        .listRowSeparator(.hidden)
                    } else if results.isEmpty {
                        InterfacePreviewEmptyState(
                            systemImage: "questionmark.folder",
                            title: "No results",
                            message: "Try another local sample name."
                        )
                        .listRowSeparator(.hidden)
                    } else {
                        Section("Results") {
                            ForEach(results) { result in
                                HStack(spacing: 12) {
                                    AppRowIcon(
                                        systemName: result.systemImage,
                                        tint: result.category == "Installed"
                                            ? AppTheme.accent
                                            : AppTheme.silver
                                    )

                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(result.name)
                                            .font(.headline)
                                        Text(result.category)
                                            .font(.caption)
                                            .foregroundStyle(AppTheme.mutedText)
                                        Text(result.detail)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .padding(.vertical, 4)
                            }
                        }
                    }
                }
                .listStyle(.insetGrouped)
                .scrollContentBackground(.hidden)
                .listRowBackground(AppTheme.cardBackground)
                .background(AppTheme.pageBackground)
            }
            .background(AppTheme.pageBackground)
            .navigationTitle(InterfacePreviewSection.search.rawValue)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(AppTheme.pageBackground, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
        }
    }
}

private struct InterfacePreviewEmptyState: View {
    let systemImage: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.system(size: AppTheme.emptyIconSize, weight: .light))
                .foregroundStyle(AppTheme.accent)
            Text(title)
                .font(.headline)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 64)
    }
}
