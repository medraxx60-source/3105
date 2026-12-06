import SwiftUI

enum InterfacePreviewTheme {
    static let neon = Color(red: 0.66, green: 1.00, blue: 0.00)
    static let silver = Color(red: 0.78, green: 0.80, blue: 0.83)
    static let background = Color(red: 0.025, green: 0.030, blue: 0.035)
    static let panel = Color(red: 0.075, green: 0.085, blue: 0.095)
    static let elevated = Color(red: 0.11, green: 0.12, blue: 0.13)
    static let muted = Color(red: 0.62, green: 0.66, blue: 0.70)
}

struct InterfacePreviewView: View {
    @State private var selection = 0

    var body: some View {
        TabView(selection: $selection) {
            SourcesPreviewView()
                .tabItem { Label("Sources", systemImage: "shippingbox.fill") }
                .tag(0)
            InstalledPreviewView()
                .tabItem { Label("Installed", systemImage: "tray.full.fill") }
                .tag(1)
            FilesPreviewView()
                .tabItem { Label("Files", systemImage: "folder.fill") }
                .tag(2)
        }
        .toolbarBackground(InterfacePreviewTheme.background, for: .tabBar)
        .toolbarBackground(.visible, for: .tabBar)
        .background(InterfacePreviewTheme.background.ignoresSafeArea())
    }
}

private struct SourcesPreviewView: View {
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    PreviewHeader(eyebrow: "REPOSITORY NETWORK", title: "Sources", symbol: "dot.radiowaves.left.and.right")
                    PreviewCard {
                        HStack(spacing: 14) {
                            PreviewIcon(symbol: "shippingbox.fill")
                            VStack(alignment: .leading, spacing: 5) {
                                Text("Community Repository").font(.headline).foregroundStyle(.white)
                                Text("community.example • 128 packages").font(.caption).foregroundStyle(InterfacePreviewTheme.muted)
                            }
                            Spacer()
                            Image(systemName: "checkmark.seal.fill").foregroundStyle(InterfacePreviewTheme.neon)
                        }
                    }
                    PreviewSectionTitle(title: "NETWORK STATUS", detail: "ONLINE")
                    PreviewCard {
                        HStack(spacing: 10) {
                            Circle().fill(InterfacePreviewTheme.neon).frame(width: 8, height: 8)
                            Text("Repository index is ready").font(.subheadline).foregroundStyle(.white)
                            Spacer()
                            Text("SYNCED").font(.system(size: 10, weight: .bold, design: .rounded)).foregroundStyle(InterfacePreviewTheme.neon)
                        }
                    }
                }
                .padding(18)
            }
            .background(InterfacePreviewTheme.background)
            .navigationTitle("3105")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

private struct InstalledPreviewView: View {
    private let items: [(String, String, String)] = [
        ("Aurora Interface Pack", "Version 2.4 • Active", "square.stack.3d.up.fill"),
        ("Neon Widget Set", "Version 1.8 • Active", "square.grid.2x2.fill"),
        ("Graphite Icons", "Version 1.2 • Active", "app.dashed")
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    PreviewHeader(eyebrow: "LOCAL LIBRARY", title: "Installed", symbol: "tray.full.fill")
                    PreviewSectionTitle(title: "YOUR COLLECTION", detail: "03 ITEMS")
                    VStack(spacing: 10) {
                        ForEach(items, id: \ .0) { item in
                            PreviewCard {
                                HStack(spacing: 13) {
                                    PreviewIcon(symbol: item.2)
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(item.0).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                                        Text(item.1).font(.caption).foregroundStyle(InterfacePreviewTheme.muted)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(InterfacePreviewTheme.silver.opacity(0.7))
                                }
                            }
                        }
                    }
                }
                .padding(18)
            }
            .background(InterfacePreviewTheme.background)
            .navigationTitle("3105")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

private struct FilesPreviewView: View {
    private let items: [(String, String, String)] = [
        ("Applications", "Folder • 18 items", "square.grid.2x2.fill"),
        ("Documents", "Folder • 6 items", "doc.text.fill"),
        ("Media", "Folder • 12 items", "photo.fill"),
        ("System Resources", "Folder • 4 items", "externaldrive.fill")
    ]

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack {
                    Image(systemName: "externaldrive.fill").foregroundStyle(InterfacePreviewTheme.neon)
                    Text("PREVIEW WORKSPACE").font(.caption.weight(.bold)).tracking(1.1).foregroundStyle(InterfacePreviewTheme.silver)
                    Spacer()
                    Image(systemName: "square.on.square").foregroundStyle(InterfacePreviewTheme.silver)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 13)
                .background(InterfacePreviewTheme.panel)

                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        PreviewHeader(eyebrow: "FILE BROWSER", title: "Files", symbol: "folder.fill")
                        PreviewSectionTitle(title: "WORKSPACE", detail: "04 FOLDERS")
                        VStack(spacing: 6) {
                            ForEach(items, id: \.0) { item in
                                HStack(spacing: 12) {
                                    PreviewIcon(symbol: item.2, size: 38)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(item.0).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                                        Text(item.1).font(.caption).foregroundStyle(InterfacePreviewTheme.muted)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right").font(.caption2.weight(.bold)).foregroundStyle(InterfacePreviewTheme.silver.opacity(0.55))
                                }
                                .padding(11)
                                .background(InterfacePreviewTheme.panel, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).stroke(InterfacePreviewTheme.silver.opacity(0.12), lineWidth: 0.7))
                            }
                        }
                    }
                    .padding(18)
                }
            }
            .background(InterfacePreviewTheme.background)
            .navigationTitle("3105")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

private struct PreviewHeader: View {
    let eyebrow: String
    let title: String
    let symbol: String

    var body: some View {
        HStack(alignment: .center, spacing: 13) {
            PreviewIcon(symbol: symbol, size: 46)
            VStack(alignment: .leading, spacing: 4) {
                Text(eyebrow).font(.system(size: 9, weight: .bold, design: .rounded)).tracking(1.4).foregroundStyle(InterfacePreviewTheme.neon)
                Text(title).font(.system(size: 28, weight: .bold, design: .rounded)).foregroundStyle(.white)
            }
            Spacer()
            Image(systemName: "line.3.horizontal.decrease").foregroundStyle(InterfacePreviewTheme.silver).padding(10).background(InterfacePreviewTheme.panel, in: Circle())
        }
        .padding(.vertical, 7)
    }
}

private struct PreviewSectionTitle: View {
    let title: String
    let detail: String

    var body: some View {
        HStack {
            Text(title).font(.system(size: 10, weight: .bold, design: .rounded)).tracking(1.2).foregroundStyle(InterfacePreviewTheme.silver)
            Spacer()
            Text(detail).font(.system(size: 9, weight: .bold, design: .monospaced)).tracking(0.8).foregroundStyle(InterfacePreviewTheme.muted)
        }
        .padding(.top, 5)
    }
}

private struct PreviewCard<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(14)
            .background(InterfacePreviewTheme.panel, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(LinearGradient(colors: [InterfacePreviewTheme.silver.opacity(0.23), InterfacePreviewTheme.neon.opacity(0.12)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.8)
            }
    }
}

private struct PreviewIcon: View {
    let symbol: String
    var size: CGFloat = 42

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.39, weight: .semibold))
            .foregroundStyle(InterfacePreviewTheme.neon)
            .frame(width: size, height: size)
            .background(InterfacePreviewTheme.neon.opacity(0.11), in: RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous).stroke(InterfacePreviewTheme.neon.opacity(0.23), lineWidth: 0.7))
    }
}
