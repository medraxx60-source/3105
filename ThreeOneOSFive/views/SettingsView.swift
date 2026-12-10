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
            .listSectionSpacing(18)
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
