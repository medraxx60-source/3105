import SwiftUI
import UIKit

private enum MainNavigationTab: String, CaseIterable {
    case patch = "Patch"
    case channels = "Canais"
    case account = "Conta"

    var icon: String {
        switch self {
        case .patch: return "square.stack.3d.up"
        case .channels: return "megaphone.fill"
        case .account: return "person.crop.circle"
        }
    }
}

struct ContentView: View {
    @Environment(\.appLanguage) private var language
    @EnvironmentObject private var patchDraftCoordinator: PatchDraftCoordinator
    @EnvironmentObject private var patchStore: PatchProjectStore
    @EnvironmentObject private var repositoryStore: PackageRepositoryStore
    @State private var tabNavigation: AppTabNavigationState
    @State private var selectedMainTab: MainNavigationTab = .patch
    @State private var showSettings = false
    @State private var showLogs = false

    init() {
#if targetEnvironment(simulator)
        let arguments = ProcessInfo.processInfo.arguments
        let initialTab = arguments.contains("--simulate-files-tab") ? 4 : 3
        _tabNavigation = State(initialValue: AppTabNavigationState(selectedTab: initialTab))
#else
        _tabNavigation = State(initialValue: AppTabNavigationState())
#endif
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            Group {
                switch selectedMainTab {
                case .patch:
                    PatchProjectsView(onOpenSettings: openSettings, onOpenLogs: openLogs)
                case .channels:
                    OfficialChannelsView()
                case .account:
                    AccountOverviewView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            floatingNavigation
                .padding(.horizontal, 24)
                .padding(.bottom, 8)
        }
        .tint(AppTheme.accent)
        .preferredColorScheme(.dark)
        .imageScale(.small)
        .onChange(of: patchDraftCoordinator.request?.id) { requestID in
            if requestID != nil { selectPatchTab() }
        }
        .onChange(of: patchDraftCoordinator.importRequest?.id) { requestID in
            if requestID != nil { selectPatchTab() }
        }
        .sheet(isPresented: $showSettings) { SettingsView() }
        .sheet(isPresented: $showLogs) { LogView() }
        .patchStorePresentation(patchStore)
        .repositoryStorePresentation(repositoryStore, patchStore: patchStore)
    }

    private var floatingNavigation: some View {
        HStack(spacing: 0) {
            navigationButton(.patch)
            navigationButton(.channels)
            navigationButton(.account)
        }
        .padding(6)
        .background(AppTheme.cardBackground.opacity(0.98), in: Capsule())
        .overlay(Capsule().stroke(AppTheme.silver.opacity(0.16), lineWidth: 0.8))
        .shadow(color: .black.opacity(0.32), radius: 18, x: 0, y: 7)
    }

    private func navigationButton(_ tab: MainNavigationTab) -> some View {
        let isSelected = selectedMainTab == tab
        return Button {
            withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                selectedMainTab = tab
            }
        } label: {
            VStack(spacing: 5) {
                Image(systemName: tab.icon)
                    .font(.system(size: 18, weight: .semibold))
                Text(tab.rawValue)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
            }
            .foregroundStyle(isSelected ? AppTheme.accent : AppTheme.mutedText)
            .frame(maxWidth: .infinity)
            .frame(height: 48)
            .background {
                if isSelected {
                    Capsule().fill(AppTheme.accent.opacity(0.10))
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func selectPatchTab() {
        withAnimation(.easeInOut(duration: 0.2)) {
            selectedMainTab = .patch
        }
    }

    private func openSettings() { showSettings = true }
    private func openLogs() { showLogs = true }
}

private struct OfficialChannelsView: View {
    private let channels: [(String, String, String)] = [
        ("Canal de avisos", "megaphone.fill", "https://whatsapp.com/channel/0029Vb9rgVIHrDZdkLsO2629"),
        ("Grupo aberto", "person.3.fill", "https://chat.whatsapp.com/IEVijYH87VyHFFsL9REsbG?s=cl&p=a&iam=2"),
        ("YouTube", "play.rectangle.fill", "https://youtube.com/channel/UCiB48zioc_yoFbNhieolz1g")
    ]

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Canais oficiais")
                            .font(.largeTitle.bold())
                            .foregroundStyle(.white)
                        Text("Acompanhe avisos, novidades e comunicados do FireSiX.")
                            .font(.subheadline)
                            .foregroundStyle(AppTheme.mutedText)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, 8)

                    ForEach(channels, id: \.0) { channel in
                        Link(destination: URL(string: channel.2)!) {
                            HStack(spacing: 14) {
                                Image(systemName: channel.1)
                                    .font(.system(size: 18, weight: .semibold))
                                    .foregroundStyle(AppTheme.accent)
                                    .frame(width: 44, height: 44)
                                    .background(AppTheme.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 13))
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(channel.0)
                                        .font(.headline)
                                        .foregroundStyle(.white)
                                    Text(channel.0 == "YouTube" ? "Inscreva-se no canal" : "Abrir canal oficial")
                                        .font(.caption)
                                        .foregroundStyle(AppTheme.mutedText)
                                }
                                Spacer()
                                Image(systemName: "arrow.up.right")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(AppTheme.mutedText)
                            }
                            .padding(16)
                            .background(AppTheme.cardBackground, in: RoundedRectangle(cornerRadius: 18))
                            .overlay(RoundedRectangle(cornerRadius: 18).stroke(AppTheme.silver.opacity(0.12), lineWidth: 0.8))
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 28)
                .padding(.bottom, 110)
            }
            .background(AppTheme.pageBackground.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
        }
    }
}

private struct AccountOverviewView: View {
    @EnvironmentObject private var licenseManager: LicenseManager
    @Environment(\.appLanguage) private var language

    private var supportStatus: (String, Color) {
        let version = AppInfo.versionTuple
        let supported = ExploitSupportPolicy.isSupported(
            major: version.major,
            minor: version.minor,
            patch: version.patch,
            build: AppInfo.osBuild
        )
        return (language.text(supported ? "device_status.supported" : "device_status.unsupported"),
                supported ? AppTheme.accent : .orange)
    }

    private func remainingTime(at date: Date) -> String {
        guard licenseManager.isLicensed else { return "INACTIVE" }
        guard let expiry = licenseManager.licenseExpiresAt else { return "ACTIVE" }
        let seconds = max(0, Int(expiry.timeIntervalSince(date)))
        return String(format: "%02dd %02dh %02dm", seconds / 86400, (seconds % 86400) / 3600, (seconds % 3600) / 60)
    }

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(spacing: 14) {
                        AppLogo(size: 58)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Minha conta")
                                .font(.title2.bold())
                                .foregroundStyle(.white)
                            Text("FireSiX")
                                .font(.subheadline)
                                .foregroundStyle(AppTheme.mutedText)
                        }
                        Spacer()
                        Circle()
                            .fill(licenseManager.isLicensed ? AppTheme.accent : AppTheme.silver)
                            .frame(width: 9, height: 9)
                    }
                    .padding(.top, 28)

                    accountCard(title: "Licença e Key", icon: "key.fill") {
                        accountRow("Status da licença", value: licenseManager.isLicensed ? "ATIVA" : "INATIVA",
                                   color: licenseManager.isLicensed ? AppTheme.accent : .orange)
                        accountRow("Chave vinculada", value: licenseManager.isLicensed ? "••••••••••••" : "Não vinculada")
                        TimelineView(.periodic(from: .now, by: 60)) { context in
                            accountRow("Tempo restante", value: remainingTime(at: context.date))
                        }
                    }

                    accountCard(title: "Dispositivo", icon: "iphone") {
                        accountRow("Modelo", value: AppInfo.displayMachineName)
                        accountRow("Versão do iOS", value: AppInfo.osVersion)
                        accountRow("Compatibilidade", value: supportStatus.0, color: supportStatus.1)
                    }

                    Button {
                        Task { await licenseManager.retryValidation() }
                    } label: {
                        HStack {
                            Image(systemName: "arrow.clockwise")
                            Text("Atualizar status da licença")
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.pageBackground)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 15)
                        .background(AppTheme.accent, in: Capsule())
                    }
                    .disabled(licenseManager.isBusy || !licenseManager.isLicensed)
                    .opacity(licenseManager.isBusy || !licenseManager.isLicensed ? 0.55 : 1)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 112)
            }
            .background(AppTheme.pageBackground.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    private func accountCard<Content: View>(
        title: String,
        icon: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(title, systemImage: icon)
                .font(.headline)
                .foregroundStyle(.white)
            content()
        }
        .padding(17)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppTheme.cardBackground, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(AppTheme.silver.opacity(0.12), lineWidth: 0.8))
    }

    private func accountRow(_ title: String, value: String, color: Color = .white) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(AppTheme.mutedText)
            Spacer(minLength: 8)
            Text(value)
                .font(.system(.subheadline, design: .rounded).weight(.semibold).monospacedDigit())
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
    }
}
