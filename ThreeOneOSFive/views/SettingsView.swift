import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appLanguage) private var language
    @EnvironmentObject private var patchStore: PatchProjectStore
    @EnvironmentObject private var licenseManager: LicenseManager
    @AppStorage(AppLanguage.storageKey) private var languageCode = AppLanguage.english.rawValue

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 14) {
                        AppLogo(size: 52)

                        VStack(alignment: .leading, spacing: 4) {
                            Text("FireSiX")
                                .font(.title3.weight(.bold))
                                .foregroundStyle(.white)
                            Text(language.text("common.version", appVersion))
                                .font(.subheadline)
                                .foregroundStyle(AppTheme.mutedText)
                        }
                        Spacer()
                        Image(systemName: "checkmark.seal.fill")
                            .font(.title2)
                            .foregroundStyle(AppTheme.accent)
                    }
                    .padding(.vertical, 8)
                    .padding(.horizontal, 6)
                }

                Section {
                    // Licensed package synchronization status and controls.
                    LabeledContent(language.text("sync.status")) {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(syncStatusColor)
                                .frame(width: 8, height: 8)
                            Text(syncStatusText)
                                .foregroundStyle(syncStatusColor)
                        }
                    }
                    if let lastSync = patchStore.lastLicensedSyncSucceededAt {
                        LabeledContent(
                            language.text("sync.last_success"),
                            value: lastSync.formatted(date: .abbreviated, time: .shortened)
                        )
                    } else {
                        LabeledContent(language.text("sync.last_success"), value: language.text("sync.never"))
                    }
                    if !patchStore.licensedPackageFailures.isEmpty {
                        LabeledContent(
                            language.text("sync.failed_packages"),
                            value: String(patchStore.licensedPackageFailures.count)
                        )
                    }
                    Button {
                        patchStore.syncLicensedPackages(force: true)
                    } label: {
                        Label(language.text("sync.refresh"), systemImage: "arrow.clockwise")
                    }
                    .disabled(patchStore.isBusy || !licenseManager.isLicensed)
                    if let error = patchStore.lastLicensedSyncError {
                        Text(language.text(error == "catalog_unavailable" ? "sync.error_catalog" : "sync.error_packages"))
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                } header: {
                    Text(language.text("sync.settings_title"))
                } footer: {
                    Text(language.text("sync.settings_footer"))
                }

                Section {
                    private var currentDeviceIsSupported: Bool {
                            let version = AppInfo.versionTuple
                            return ExploitSupportPolicy.isSupported(
                                major: version.major,
                                minor: version.minor,
                                patch: version.patch,
                                build: AppInfo.osBuild
                            )
                        }
                    
                        private var deviceStatusCard: some View {
                            VStack(alignment: .leading, spacing: 11) {
                                HStack(spacing: 9) {
                                    Image(systemName: "shield.lefthalf.filled")
                                        .foregroundStyle(AppTheme.accent)
                                    Text(language.text("device_status.title").uppercased())
                                        .font(.caption.weight(.bold))
                                        .tracking(2)
                                        .foregroundStyle(AppTheme.accent)
                                }
                                .frame(maxWidth: .infinity)
                                .multilineTextAlignment(.center)
                    
                                deviceStatusRow(
                                    icon: "apple.logo",
                                    label: language.text("device_status.ios"),
                                    value: AppInfo.osVersion,
                                    iconColor: .white
                                )
                                deviceStatusRow(
                                    icon: "iphone",
                                    label: language.text("device_status.device"),
                                    value: AppInfo.displayMachineName,
                                    iconColor: .white
                                )
                                deviceStatusRow(
                                    icon: "checkmark.seal.fill",
                                    label: language.text("device_status.support"),
                                    value: language.text(
                                        currentDeviceIsSupported
                                            ? "device_status.supported"
                                            : "device_status.unsupported"
                                    ).uppercased(),
                                    iconColor: currentDeviceIsSupported ? AppTheme.accent : .orange,
                                    valueColor: currentDeviceIsSupported ? AppTheme.accent : .orange
                                )
                    
                                TimelineView(.periodic(from: .now, by: 1)) { context in
                                    deviceStatusRow(
                                        icon: "key.fill",
                                        label: language.text("device_status.key"),
                                        value: licenseStatusText(at: context.date)
                                    )
                                }
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(AppTheme.cardBackground, in: RoundedRectangle(cornerRadius: 16))
                            .overlay {
                                RoundedRectangle(cornerRadius: 16)
                                    .stroke(AppTheme.accent.opacity(0.55), lineWidth: 1)
                            }
                        }
                    
                        private func deviceStatusRow(
                            icon: String,
                            label: String,
                            value: String,
                            iconColor: Color = AppTheme.accent,
                            valueColor: Color = .white
                        ) -> some View {
                            HStack(spacing: 10) {
                                Image(systemName: icon)
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(iconColor)
                                    .frame(width: 18)
                                    .accessibilityHidden(true)
                                Text(label)
                                    .font(.subheadline)
                                    .foregroundStyle(AppTheme.mutedText)
                                Spacer(minLength: 8)
                                Text(value)
                                    .font(.system(.subheadline, design: .rounded).weight(.semibold).monospacedDigit())
                                    .foregroundStyle(valueColor)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.72)
                                    .multilineTextAlignment(.trailing)
                            }
                        }
                    
                        private func licenseStatusText(at date: Date) -> String {
                            guard licenseManager.isLicensed else { return "INACTIVE" }
                            guard let expiry = licenseManager.licenseExpiresAt else { return "ACTIVE" }
                            let total = max(0, Int(expiry.timeIntervalSince(date)))
                            let days = total / 86_400
                            let hours = (total % 86_400) / 3_600
                            let minutes = (total % 3_600) / 60
                            let seconds = total % 60
                            return String(format: "%02dd %02dh %02dm %02ds", days, hours, minutes, seconds)
                        }
                } header: {
                    Text(language.text("device_status.title"))
                }

                Section("Canais oficiais") {
                    Link("Canal de avisos", destination: URL(string: "https://whatsapp.com/channel/0029Vb9rgVIHrDZdkLsO2629")!)
                    Link("Grupo aberto", destination: URL(string: "https://chat.whatsapp.com/IEVijYH87VyHFFsL9REsbG?s=cl&p=a&iam=2")!)
                }

                Section(language.text("settings.language")) {
                    Picker(language.text("settings.language"), selection: $languageCode) {
                        ForEach(AppLanguage.allCases) { option in
                            Text(option.displayName).tag(option.rawValue)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }

            }
            .scrollContentBackground(.hidden)
            .background(AppTheme.pageBackground)
            .listRowBackground(AppTheme.cardBackground)
            .tint(AppTheme.accent)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbarBackground(AppTheme.pageBackground, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .navigationTitle(language.text("settings.title"))
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(language.text("common.done")) { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
    }

    private var syncStatusText: String {
        if patchStore.isBusy { return language.text("sync.syncing") }
        if patchStore.lastLicensedSyncError == "catalog_unavailable" { return language.text("sync.status_error") }
        if !patchStore.licensedPackageFailures.isEmpty { return language.text("sync.status_partial") }
        if patchStore.lastLicensedSyncSucceededAt != nil { return language.text("sync.status_ok") }
        return language.text("sync.status_waiting")
    }

    private var syncStatusColor: Color {
        if patchStore.isBusy { return .yellow }
        if patchStore.lastLicensedSyncError != nil { return .orange }
        if patchStore.lastLicensedSyncSucceededAt != nil { return .green }
        return .secondary
    }

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "AppReleaseDisplayVersion") as? String
            ?? Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
            ?? "1.0"
    }

}
