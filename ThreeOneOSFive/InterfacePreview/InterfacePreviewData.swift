import Foundation

enum InterfacePreviewSection: String, CaseIterable, Hashable, Identifiable {
    case installed = "Installed"
    case files = "Files"
    case search = "Search"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .installed: return "tray.full.fill"
        case .files: return "folder.fill"
        case .search: return "magnifyingglass"
        }
    }
}

struct InterfacePreviewInstalledItem: Identifiable {
    let id: String
    let name: String
    let author: String
    let version: String
    let summary: String
}

struct InterfacePreviewFileItem: Identifiable {
    let id: String
    let name: String
    let detail: String
    let isDirectory: Bool
}

struct InterfacePreviewSearchResult: Identifiable {
    let id: String
    let name: String
    let category: String
    let detail: String
    let systemImage: String
}

enum InterfacePreviewData {
    static let installedItems = [
        InterfacePreviewInstalledItem(
            id: "neon-dashboard",
            name: "Neon Dashboard",
            author: "3105 Preview",
            version: "1.4.0",
            summary: "A local interface preview package."
        ),
        InterfacePreviewInstalledItem(
            id: "graphite-tools",
            name: "Graphite Tools",
            author: "3105 Preview",
            version: "2.1.3",
            summary: "Sample installed content for layout testing."
        ),
        InterfacePreviewInstalledItem(
            id: "silver-widgets",
            name: "Silver Widgets",
            author: "3105 Preview",
            version: "0.9.8",
            summary: "A compact sample item for list states."
        )
    ]

    static let fileItems = [
        InterfacePreviewFileItem(
            id: "documents",
            name: "Documents",
            detail: "Folder",
            isDirectory: true
        ),
        InterfacePreviewFileItem(
            id: "preview-config",
            name: "preview-config.json",
            detail: "4 KB",
            isDirectory: false
        ),
        InterfacePreviewFileItem(
            id: "interface-notes",
            name: "interface-notes.txt",
            detail: "2 KB",
            isDirectory: false
        ),
        InterfacePreviewFileItem(
            id: "sample-assets",
            name: "Sample Assets",
            detail: "Folder",
            isDirectory: true
        )
    ]

    static let searchResults = [
        InterfacePreviewSearchResult(
            id: "search-installed",
            name: "Neon Dashboard",
            category: "Installed",
            detail: "Version 1.4.0",
            systemImage: "tray.full.fill"
        ),
        InterfacePreviewSearchResult(
            id: "search-config",
            name: "preview-config.json",
            category: "Files",
            detail: "4 KB",
            systemImage: "doc.text.fill"
        ),
        InterfacePreviewSearchResult(
            id: "search-assets",
            name: "Sample Assets",
            category: "Files",
            detail: "Folder",
            systemImage: "folder.fill"
        )
    ]
}
