import SwiftUI
import UIKit
import UniformTypeIdentifiers

private enum PatchPackagePickerPolicy {
    static let packageType = UTType(filenameExtension: "3105") ?? .data
    static let allowedContentTypes: [UTType] = [packageType, .data]
    static let copiesSelectedDocument = true
}

private enum WallpaperPackagePickerPolicy {
    static let packageType = UTType(filenameExtension: "tendies") ?? .data
    static let allowedContentTypes: [UTType] = [packageType, .data]
}

struct PatchProjectsView: View {
    @Environment(\.appLanguage) private var language
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var draftCoordinator: PatchDraftCoordinator
    @EnvironmentObject private var store: PatchProjectStore
    @EnvironmentObject private var licenseManager: LicenseManager
    @EnvironmentObject private var bannerStore: FireSiXBannerStore
    @AppStorage("firesix.lastGamePreparationAt") private var lastGamePreparationAt: Double = 0
    @AppStorage("firesix.pendingGamePreparation") private var pendingGamePreparation = false
    @AppStorage("firesix.didLeaveForGamePreparation") private var didLeaveForGamePreparation = false
    @AppStorage(FeatureVisibility.cleanerStorageKey) private var cleanerEnabled = true
    @State private var showGamePreparationRequired = false
    @State private var showCreate = false
    @State private var showImporter = false
    @State private var showWallpaperImporter = false
    @State private var showCleaner = false
    @State private var wallpaperPackages: [WallpaperStagedPackage] = []
    @State private var wallpaperImportFeedback: WallpaperImportFeedback?
    @State private var wallpaperPendingDeletion: WallpaperStagedPackage?
    @State private var isImportingWallpapers = false
    @State private var showSimulatedWallpaperDetail = false
    @State private var simulatedWallpaperDetailGate = OneShotPresentationGate()
    @State private var showStaticResources = false
    @State private var pendingPackageToggle: PendingPackageToggle?
    @State private var applyingPackageToggle: PendingPackageToggle?
    @State private var selectedPackageID: UUID?
    @State private var selectedCategoryID: UUID? = nil
    @State private var lastForegroundSyncTriggerAt: Date?
    @State private var syncStatusIndex = 0
    let onOpenSettings: () -> Void
    let onOpenLogs: () -> Void

    private func syncLicensedPackagesOnForeground() {
        let now = Date()
        if let lastForegroundSyncTriggerAt,
           now.timeIntervalSince(lastForegroundSyncTriggerAt) < 20 {
            return
        }
        lastForegroundSyncTriggerAt = now
        store.syncLicensedPackages(force: true)
    }

    private var filteredItems: [PatchLibraryItem] {
        guard let selectedCategoryID else { return store.items }
        return store.items.filter { store.categoryID(for: $0) == selectedCategoryID }
    }

    private var hasLocalContent: Bool { !filteredItems.isEmpty }

    private var syncStatusMessages: [String] {
        [
            "Consultando atualizações disponíveis…",
            "Verificando os arquivos do catálogo…",
            "Conferindo a integridade dos arquivos…",
            "Atualizando a biblioteca instalada…"
        ]
    }

    private var syncStatusMessage: String? {
        if store.isSyncing {
            return syncStatusMessages[syncStatusIndex % syncStatusMessages.count]
        }
        if let key = store.syncNoticeKey { return language.text(key) }
        if !store.licensedPackageFailures.isEmpty || store.lastLicensedSyncError != nil {
            return language.text("sync.notice_stale")
        }
        return nil
    }

    private var hasAppliedPatch: Bool {
        store.items.contains { item in
            DevicePatchService.latestReceipt(projectID: item.id) != nil
        }
    }

    private var syncStatusNotice: some View {
        Group {
            if let syncMessage = syncStatusMessage {
                HStack(alignment: .center, spacing: 6) {
                    Image(systemName: store.isSyncing ? "arrow.triangle.2.circlepath" : (store.syncNoticeIsWarning || store.lastLicensedSyncError != nil ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"))
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(store.isSyncing ? AppTheme.accent : (store.syncNoticeIsWarning || store.lastLicensedSyncError != nil ? .red : .green))
                    Text(syncMessage)
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    if store.isSyncing {
                        ProgressView()
                            .controlSize(.mini)
                            .tint(AppTheme.accent)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .center)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private var inlineNotice: some View {
        HStack(alignment: .center, spacing: 9) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(Color.red)
                .frame(width: 25, height: 25)
                .background(Color.yellow.opacity(0.82), in: RoundedRectangle(cornerRadius: 4))
            Text("Não se esqueça de clicar em ‘Restore Originals’ após entrar no Lobby. Caso contrário, poderá levar ban.")
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(Color.red)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, minHeight: 34, alignment: .center)
        .accessibilityElement(children: .combine)
    }

    init(
        onOpenSettings: @escaping () -> Void = {},
        onOpenLogs: @escaping () -> Void = {}
    ) {
        self.onOpenSettings = onOpenSettings
        self.onOpenLogs = onOpenLogs
#if targetEnvironment(simulator)
        _showCreate = State(
            initialValue: ProcessInfo.processInfo.arguments.contains("--simulate-patch-editor")
        )
#endif
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 7) {
                HStack {
                    Button {
                        store.syncLicensedPackages(force: true)
                    } label: {
                        Image(systemName: "arrow.clockwise.circle")
                            .font(.system(size: 23, weight: .medium))
                            .foregroundStyle(AppTheme.accent)
                            .frame(width: 42, height: 42)
                            .background(AppTheme.cardBackground, in: Circle())
                            .overlay(Circle().stroke(AppTheme.accent.opacity(0.35), lineWidth: 1))
                    }
                    .disabled(store.isBusy || store.isSyncing || isImportingWallpapers)
                    .accessibilityLabel("Refresh installed files")

                    Spacer(minLength: 8)

                    Button(action: onOpenSettings) {
                        Image(systemName: "gearshape")
                            .font(.system(size: 20, weight: .medium))
                            .foregroundStyle(AppTheme.accent)
                            .frame(width: 42, height: 42)
                            .background(AppTheme.cardBackground, in: Circle())
                            .overlay(Circle().stroke(AppTheme.accent.opacity(0.35), lineWidth: 1))
                    }
                    .accessibilityLabel(language.text("settings.title"))
                }
                .padding(.horizontal, 22)
                .padding(.top, 8)


                if let operation = applyingPackageToggle, store.isBusy {
                    HStack(spacing: 12) {
                        ProgressView()
                            .tint(AppTheme.accent)
                        Text(operation.shouldApply ? "Aplicando patch..." : "Restaurando originais...")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .background(AppTheme.cardBackground, in: RoundedRectangle(cornerRadius: 12))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(AppTheme.accent.opacity(0.35), lineWidth: 1)
                    }
                    .padding(.horizontal, 18)
                    .accessibilityElement(children: .combine)
                }

                FireSiXBannerCarousel()
                    .padding(.horizontal, 18)
                    .overlay(alignment: .top) {
                        syncStatusNotice
                            .padding(.horizontal, 20)
                            .offset(y: -14)
                    }

                inlineNotice
                    .padding(.horizontal, 20)

                installedCategoryPicker
                    .padding(.horizontal, 18)

                List {
                    if !hasLocalContent && (store.isBusy || store.isSyncing || isImportingWallpapers) {
                        loadingState
                            .listRowSeparator(.hidden)
                    } else if !hasLocalContent {
                        emptyState
                            .listRowSeparator(.hidden)
                    } else {
                        Section {
                            ForEach(filteredItems) { item in
                                itemRow(item)
                            }
                        } header: {
                            HStack {
                                Text(selectedCategoryID.flatMap { id in
                                    store.categories.first(where: { $0.id == id })?.name
                                } ?? "Todos os arquivos")
                                    .font(.subheadline.weight(.semibold))
                                Spacer()
                                Text("\(filteredItems.count)")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .listStyle(.insetGrouped)
                .disabled(store.isBusy)
                .scrollContentBackground(.hidden)
                .background(Color.clear)
                .listRowBackground(Color.clear)
            }
            .background {
                GeometryReader { proxy in
                    Image("FireSixBackground")
                        .resizable()
                        .scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .clipped()
                }
                .ignoresSafeArea()
            }
            .overlay(alignment: .top) {
                if let toast = store.patchToggleToast {
                    PatchToggleToastView(toast: toast)
                        .padding(.horizontal, 18)
                        .padding(.top, 8)
                        .transition(.move(edge: .top).combined(with: .opacity))
                        .zIndex(20)
                }
            }
            .animation(.spring(response: 0.42, dampingFraction: 0.84), value: store.patchToggleToast)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(
                isPresented: Binding(
                    get: { selectedPackageID != nil },
                    set: { if !$0 { selectedPackageID = nil } }
                )
            ) {
                if let selectedPackageID {
                    PatchProjectDetailView(store: store, projectID: selectedPackageID)
                }
            }
            .onAppear {
                syncLicensedPackagesOnForeground()
                bannerStore.refresh()
            }
            .task(id: store.isSyncing) {
                guard store.isSyncing else {
                    syncStatusIndex = 0
                    return
                }
                while !Task.isCancelled && store.isSyncing {
                    try? await Task.sleep(nanoseconds: 2_200_000_000)
                    guard !Task.isCancelled, store.isSyncing else { break }
                    syncStatusIndex = (syncStatusIndex + 1) % syncStatusMessages.count
                }
            }
            .onChange(of: scenePhase) { phase in
                if phase == .active {
                    syncLicensedPackagesOnForeground()
                }
            }
            .task(id: scenePhase) {
                guard scenePhase == .active else { return }
                while !Task.isCancelled {
                    do {
                        try await Task.sleep(nanoseconds: 16_000_000_000)
                    } catch {
                        break
                    }
                    guard !Task.isCancelled, scenePhase == .active else { break }
                    store.syncLicensedPackages(force: true)
                }
            }
            .onChange(of: store.isBusy) { isBusy in
                if !isBusy && store.restoreConfirmation == nil {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.78)) {
                        applyingPackageToggle = nil
                    }
                }
            }
            .alert(item: $store.alert) { alert in
                Alert(
                    title: Text(language.text(alert.titleKey)),
                    message: Text(alert.message(language: language)),
                    dismissButton: .default(Text(language.text("common.ok")))
                )
            }
            .confirmationDialog(
                language.text("patch.restore_changed_title"),
                isPresented: Binding(
                    get: { store.restoreConfirmation != nil },
                    set: { if !$0 { store.restoreConfirmation = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button(language.text("patch.restore_changed_action"), role: .destructive) {
                    store.confirmChangedRestore()
                }
                Button(language.text("common.cancel"), role: .cancel) {
                    store.restoreConfirmation = nil
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.78)) {
                        applyingPackageToggle = nil
                    }
                }
            } message: {
                let paths = store.restoreConfirmation?.changedPaths ?? []
                let visiblePaths = paths.prefix(5).joined(separator: "\n")
                Text(language.text(
                    "patch.restore_changed_message",
                    Int64(paths.count),
                    paths.count > 5 ? visiblePaths + "\n…" : visiblePaths
                ))
            }
            .confirmationDialog(
                language.text(pendingPackageToggle?.shouldApply == true
                    ? "patch.apply_confirm_title"
                    : "patch.restore_confirm_title"),
                isPresented: Binding(
                    get: { pendingPackageToggle != nil },
                    set: { if !$0 { pendingPackageToggle = nil } }
                ),
                titleVisibility: .visible
            ) {
                if let pendingPackageToggle {
                    if pendingPackageToggle.shouldApply {
                        Button(language.text("patch.apply"), action: applyPendingPackageToggle)
                    } else {
                        Button(language.text("patch.restore"), role: .destructive, action: applyPendingPackageToggle)
                    }
                }
                Button(language.text("common.cancel"), role: .cancel) { pendingPackageToggle = nil }
            } message: {
                Text(language.text(pendingPackageToggle?.shouldApply == true
                    ? "patch.apply_confirm_message"
                    : "patch.restore_confirm_message"))
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(AppTheme.pageBackground, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .sheet(isPresented: $showImporter) {
                FileDocumentPicker(
                    allowedContentTypes: PatchPackagePickerPolicy.allowedContentTypes,
                    copiesSelectedDocument: PatchPackagePickerPolicy.copiesSelectedDocument,
                    allowsMultipleSelection: false,
                    onSelection: { result in
                        showImporter = false
                        if case .success(let urls) = result, let url = urls.first {
                            store.importPackage(at: url)
                        }
                    },
                    onCancel: {
                        showImporter = false
                    }
                )
                .ignoresSafeArea()
            }
            .sheet(isPresented: $showCreate) {
                PatchProjectEditorView(
                    existingProject: nil,
                    passwordIsProtected: false
                ) { project, password in
                    store.create(project: project, password: password)
                }
            }
            .sheet(isPresented: $showCleaner) {
                CleanerView()
            }
            .sheet(isPresented: $showStaticResources) {
                StaticResourceAccessView()
            }
            .sheet(item: $draftCoordinator.request) { request in
                PatchProjectEditorView(
                    existingProject: nil,
                    passwordIsProtected: false,
                    initialDraft: request.draft
                ) { project, password in
                    store.create(project: project, password: password)
                    draftCoordinator.clear()
                }
            }
            .sheet(isPresented: $showWallpaperImporter) {
                FileDocumentPicker(
                    allowedContentTypes: WallpaperPackagePickerPolicy.allowedContentTypes,
                    copiesSelectedDocument: true,
                    allowsMultipleSelection: true,
                    onSelection: { result in
                        showWallpaperImporter = false
                        if case .success(let urls) = result, !urls.isEmpty {
                            importWallpaperPackages(urls)
                        }
                    },
                    onCancel: {
                        showWallpaperImporter = false
                    }
                )
                .ignoresSafeArea()
            }
            .alert(item: $wallpaperImportFeedback) { feedback in
                Alert(
                    title: Text(language.text(feedback.titleKey)),
                    message: Text(feedback.message),
                    dismissButton: .default(Text(language.text("common.ok")))
                )
            }
            .alert(item: $wallpaperPendingDeletion) { package in
                Alert(
                    title: Text(language.text("wallpaper.delete_title")),
                    message: Text(language.text(
                        "wallpaper.delete_message",
                        package.displayName
                    )),
                    primaryButton: .destructive(
                        Text(language.text("common.delete"))
                    ) {
                        deleteWallpaperPackage(package)
                    },
                    secondaryButton: .cancel(Text(language.text("common.cancel")))
                )
            }
            .onAppear {
                reloadWallpaperPackages()
                consumeExternalImport()
#if targetEnvironment(simulator)
                if ProcessInfo.processInfo.arguments.contains(
                    "--simulate-wallpaper-detail"
                ), !wallpaperPackages.isEmpty,
                   simulatedWallpaperDetailGate.claim() {
                    DispatchQueue.main.async {
                        showSimulatedWallpaperDetail = true
                    }
                }
#endif
            }
            .navigationDestination(isPresented: $showSimulatedWallpaperDetail) {
                if let package = wallpaperPackages.first {
                    InstalledWallpaperPackageDetailView(
                        package: package,
                        onApplied: reloadWallpaperPackages
                    )
                }
            }
            .onChange(of: draftCoordinator.importRequest?.id) { _ in
                consumeExternalImport()
            }
        }
    }

    private var installedCategoryPicker: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 104), spacing: 8)],
            alignment: .leading,
            spacing: 8
        ) {
            categoryChip(title: "Todos", symbol: "square.grid.2x2", id: nil)
            ForEach(store.categories) { category in
                categoryChip(title: category.name, symbol: category.icon, id: category.id)
            }
        }
    }

    private func categoryChip(title: String, symbol: String, id: UUID?) -> some View {
        let selected = selectedCategoryID == id
        return Button {
            withAnimation(.easeInOut(duration: 0.18)) { selectedCategoryID = id }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.caption.weight(.semibold))
                Text(title)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
            }
            .frame(maxWidth: .infinity, minHeight: 42)
            .foregroundStyle(selected ? Color.black : AppTheme.mutedText)
            .padding(.horizontal, 10)
            .background(selected ? AppTheme.accent : AppTheme.cardBackground, in: Capsule())
            .overlay { Capsule().stroke(AppTheme.accent.opacity(selected ? 0 : 0.24), lineWidth: 1) }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func consumeExternalImport() {
        guard let request = draftCoordinator.importRequest else { return }
        draftCoordinator.clearImport()
        store.importPackage(from: request.source)
    }

    private func wallpaperRow(_ package: WallpaperStagedPackage) -> some View {
        HStack(spacing: 12) {
            AppRowIcon(systemName: wallpaperSymbol)
            VStack(alignment: .leading, spacing: 3) {
                Text(package.displayName)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                InstalledContentKindBadge(kind: .wallpaper, language: language)
                Text(language.text(
                    "wallpaper.package_summary",
                    Int64(package.payload.descriptors.count),
                    ByteCountFormatter.string(
                        fromByteCount: package.payload.totalBytes,
                        countStyle: .file
                    )
                ))
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }

    private var gamePreparationIsDue: Bool {
        let lastPreparation = lastGamePreparationAt > 0
            ? Date(timeIntervalSince1970: lastGamePreparationAt)
            : nil
        return GamePreparationSchedule.isDue(lastPreparationAt: lastPreparation)
    }

    private func openFreeFireForPreparation(using schemes: [String], at index: Int) {
        guard index < schemes.count, let url = URL(string: schemes[index]) else {
            pendingGamePreparation = false
            didLeaveForGamePreparation = false
            return
        }
        UIApplication.shared.open(url, options: [:]) { success in
            if !success {
                openFreeFireForPreparation(using: schemes, at: index + 1)
            }
        }
    }

    private func applyPendingPackageToggle() {
        guard let operation = pendingPackageToggle,
              let item = store.items.first(where: { $0.id == operation.packageID }) else { return }
        pendingPackageToggle = nil
        withAnimation(.spring(response: 0.28, dampingFraction: 0.78)) {
            applyingPackageToggle = operation
        }
        store.setApplied(operation.shouldApply, for: item)
        if !store.isBusy {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.78)) {
                applyingPackageToggle = nil
            }
        }
    }

    private var cleanerRow: some View {
        Button {
            showCleaner = true
        } label: {
            HStack(spacing: 12) {
                AppRowIcon(systemName: "sparkles")
                VStack(alignment: .leading, spacing: 3) {
                    Text(language.text("tab.cleaner"))
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(language.text("repository.cleaner_subtitle"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var wallpaperSymbol: String {
        if #available(iOS 18.0, *) {
            return "photo.on.rectangle.angled.fill"
        }
        return "photo.fill.on.rectangle.fill"
    }

    private func reloadWallpaperPackages() {
        wallpaperPackages = WallpaperPackageStore.packages()
    }

    private func deleteWallpaperPackage(_ package: WallpaperStagedPackage) {
        do {
            try WallpaperPackageStore.delete(package)
            reloadWallpaperPackages()
        } catch {
            wallpaperImportFeedback = WallpaperImportFeedback(
                titleKey: "wallpaper.operation_failed",
                message: wallpaperErrorMessage(error)
            )
        }
    }

    private func importWallpaperPackages(_ urls: [URL]) {
        guard !isImportingWallpapers else { return }
        isImportingWallpapers = true
        DispatchQueue.global(qos: .userInitiated).async {
            var imported = 0
            var failures: [String] = []
            for url in urls {
                do {
                    _ = try WallpaperPackageStore.importPackage(from: url)
                    imported += 1
                    log("wallpaper: staged \(url.lastPathComponent)")
                } catch {
                    failures.append(
                        "\(url.lastPathComponent): \(wallpaperErrorMessage(error))"
                    )
                    log("wallpaper: import rejected \(url.lastPathComponent)")
                }
            }
            DispatchQueue.main.async {
                isImportingWallpapers = false
                reloadWallpaperPackages()
                wallpaperImportFeedback = WallpaperImportFeedback(
                    titleKey: failures.isEmpty
                        ? "wallpaper.import_done_title"
                        : "wallpaper.import_result_title",
                    message: failures.isEmpty
                        ? language.text(
                            "wallpaper.import_done_message",
                            Int64(imported)
                        )
                        : failures.joined(separator: "\n")
                )
            }
        }
    }

    private func wallpaperErrorMessage(_ error: Error) -> String {
        if let wallpaperError = error as? WallpaperLabError {
            return language.text(wallpaperError.localizationKey)
        }
        return language.text("wallpaper.error.unknown")
    }

    private func itemRow(_ item: PatchLibraryItem) -> some View {
        HStack(spacing: 12) {
            if item.isLocked {
                Button {
                    if store.isLicensedPackage(item.id) {
                        store.retryLicensedPackage(item.id.uuidString)
                    } else {
                        store.requestUnlock(for: item)
                    }
                } label: {
                    packageRowContent(item)
                }
                .buttonStyle(.plain)
                .disabled(store.isBusy)
            } else {
                // Installed IPA patches are controlled only by the dedicated
                // activate/deactivate button. The package row must not open details.
                packageRowContent(item)
            }

            let isApplied = DevicePatchService.latestReceipt(projectID: item.id) != nil
            let operation = applyingPackageToggle?.packageID == item.id ? applyingPackageToggle : nil
            let isAnimatingOperation = operation != nil && store.isBusy
            let displayedApplied = isAnimatingOperation ? (operation?.shouldApply ?? isApplied) : isApplied

            Button {
                guard !item.isLocked, !store.isBusy else { return }
                if !isApplied && gamePreparationIsDue {
                    showGamePreparationRequired = true
                    return
                }
                pendingPackageToggle = PendingPackageToggle(
                    packageID: item.id,
                    shouldApply: !isApplied
                )
            } label: {
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(displayedApplied ? AppTheme.accent : Color.secondary.opacity(0.22))
                        .frame(width: 54, height: 32)
                    Circle()
                        .fill(Color.white)
                        .frame(width: 26, height: 26)
                        .overlay {
                            if isAnimatingOperation {
                                ProgressView()
                                    .controlSize(.mini)
                                    .tint(AppTheme.accent)
                            }
                        }
                        .offset(x: displayedApplied ? 22 : 0)
                }
                .frame(width: 58, height: 36)
                .contentShape(Rectangle())
                .animation(.spring(response: 0.28, dampingFraction: 0.78), value: displayedApplied)
            }
            .buttonStyle(.plain)
            .disabled(item.isLocked || store.isBusy)
            .accessibilityLabel(store.displayName(for: item))
            .accessibilityValue(displayedApplied ? "Active" : "Inactive")
            .accessibilityAddTraits(.isButton)
            .alert("Antes de aplicar os patches", isPresented: $showGamePreparationRequired) {
                Button("ABRIR FREE FIRE") {
                    pendingGamePreparation = true
                    didLeaveForGamePreparation = false
                    openFreeFireForPreparation(using: ["freefire://", "freefireth://"], at: 0)
                }
                Button("Agora não", role: .cancel) {}
            } message: {
                Text("Abra o Free Fire e aguarde as atualizações. Ao voltar ao FireSiX, a preparação será registrada automaticamente.")
            }
        }
        .padding(.vertical, 8)
        .listRowBackground(AppTheme.cardBackground)
    }

    private func packageRowContent(_ item: PatchLibraryItem) -> some View {
        HStack(spacing: 12) {
            AppRowIcon(systemName: item.isLocked ? "lock.doc.fill" : "shippingbox.fill", tint: AppTheme.accent)
            VStack(alignment: .leading, spacing: 4) {
                Text(store.displayName(for: item))
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if item.isLocked {
                    Text(language.text("patch.locked_project"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(AppTheme.accent.opacity(0.10))
                    .frame(width: 76, height: 76)
                Image(systemName: "shippingbox")
                    .font(.system(size: 34, weight: .light))
                    .foregroundStyle(AppTheme.accent)
                    .shadow(color: AppTheme.neonGlow.opacity(0.35), radius: 12, y: 3)
            }
            Text(language.text("installed.empty_title"))
                .font(.headline.weight(.bold))
                .foregroundStyle(.white)
            Text(language.text("installed.empty_message"))
                .font(.subheadline)
                .foregroundStyle(AppTheme.mutedText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 18)
        .padding(.vertical, 30)
        .background(AppTheme.cardBackground, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(AppTheme.accent.opacity(0.28), lineWidth: 1)
        }
        .shadow(color: AppTheme.neonGlow.opacity(0.10), radius: 18, y: 5)
        .listRowBackground(Color.clear)
    }

    private var loadingState: some View {
        VStack(spacing: 12) {
            ProgressView()
            Text(language.text("installed.loading"))
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 64)
    }

}

private enum InstalledContentCategory: String, CaseIterable, Identifiable {
    case all
    case patches

    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: return "Todos"
        case .patches: return "Patches"
        }
    }
    var symbol: String {
        switch self {
        case .all: return "square.grid.2x2"
        case .patches: return "shippingbox"
        }
    }
}

private struct WallpaperImportFeedback: Identifiable {
    let id = UUID()
    let titleKey: String
    let message: String
}

private struct PatchProjectRow: View {
    let item: PatchLibraryItem
    let language: AppLanguage

    var body: some View {
        HStack(spacing: 12) {
            AppRowIcon(systemName: item.isLocked ? "lock.doc.fill" : "shippingbox.fill")
            VStack(alignment: .leading, spacing: 3) {
                Text(item.project?.name ?? language.text("patch.locked_project"))
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                InstalledContentKindBadge(kind: .patch, language: language)
                if let author = item.project?.author, !author.isEmpty {
                    Text(language.text("patch.by_author", author))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(rowDetail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if item.summary.isPasswordProtected {
                Image(systemName: "key.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(language.text("patch.password_protected"))
            }
            if item.project?.isPrivate == true {
                Image(systemName: "eye.slash.fill")
                    .font(.caption)
                    .foregroundStyle(AppTheme.accent)
                    .accessibilityLabel(language.text("patch.private"))
            }
        }
        .padding(.vertical, 4)
    }

    private var rowDetail: String {
        if item.isLocked {
            return language.text("patch.tap_to_unlock")
        }
        if item.project?.isPrivate == true, !item.isAuthorCopy {
            return language.text("patch.private_received")
        }
        return language.text(
            item.summary.schemaVersion >= 2
                ? "patch.workspace_items_count"
                : "patch.rules_count",
            Int64((item.project?.rules.count ?? 0) + (item.project?.directories.count ?? 0))
        )
    }
}

private enum InstalledContentKind {
    case patch
    case wallpaper

    var localizationKey: String {
        switch self {
        case .patch: return "installed.kind.patch"
        case .wallpaper: return "installed.kind.wallpaper"
        }
    }

    var systemImage: String {
        switch self {
        case .patch: return "shippingbox.fill"
        case .wallpaper: return "photo.fill"
        }
    }
}

private struct InstalledContentKindBadge: View {
    let kind: InstalledContentKind
    let language: AppLanguage

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: kind.systemImage)
                .accessibilityHidden(true)
            Text(language.text(kind.localizationKey))
        }
            .font(.caption2.weight(.semibold))
            .foregroundStyle(AppTheme.accent)
            .padding(.horizontal, 8)
            .frame(height: 24)
            .background(AppTheme.accent.opacity(0.12), in: Capsule())
            .fixedSize()
            .accessibilityElement(children: .combine)
    }
}

struct PatchUnlockView: View {
    @Environment(\.appLanguage) private var language
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: PatchProjectStore
    let request: PatchPasswordRequest
    @State private var password = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 22) {
                    AppRowIcon(systemName: "lock.fill", tint: AppTheme.accent, symbolSize: 22, frameSize: 58)
                        .padding(.top, 18)
                    Text(language.text("patch.unlock"))
                        .font(.title2.weight(.bold))
                        .foregroundStyle(.white)
                    VStack(alignment: .leading, spacing: 10) {
                        Text(language.text("patch.password"))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(AppTheme.silver)
                        SecureField(language.text("patch.password"), text: $password)
                            .textContentType(.password)
                            .submitLabel(.done)
                            .onSubmit(unlock)
                            .onChange(of: password) { _ in store.clearUnlockError() }
                            .font(.body)
                            .foregroundStyle(.white)
                            .padding(15)
                            .background(AppTheme.cardBackground, in: RoundedRectangle(cornerRadius: 14))
                            .overlay {
                                RoundedRectangle(cornerRadius: 14)
                                    .strokeBorder(AppTheme.silver.opacity(0.18), lineWidth: 1)
                            }
                        if let errorKey = store.unlockErrorKey {
                            Text(language.text(errorKey))
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(Color.red)
                                .padding(.top, 2)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    HStack(alignment: .top, spacing: 11) {
                        Image(systemName: "key.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(AppTheme.accent)
                            .padding(.top, 2)
                        Group {
                            if let origin = request.origin {
                                Text(language.text("patch.password_repo_contact", origin.repositoryName))
                            } else {
                                Text(language.text("patch.password_once_message"))
                            }
                        }
                        .font(.footnote)
                        .foregroundStyle(AppTheme.silver)
                        .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .padding(15)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(AppTheme.cardBackground, in: RoundedRectangle(cornerRadius: 14))
                    .overlay {
                        RoundedRectangle(cornerRadius: 14)
                            .strokeBorder(AppTheme.accent.opacity(0.22), lineWidth: 1)
                    }
                }
                .padding(20)
                .frame(maxWidth: 500)
                .frame(maxWidth: .infinity)
            }
            .background(AppTheme.pageBackground.ignoresSafeArea())
            .scrollContentBackground(.hidden)
            .navigationTitle(language.text("patch.unlock"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(AppTheme.pageBackground, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(language.text("common.cancel")) { dismiss() }
                        .foregroundStyle(AppTheme.silver)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(language.text("patch.unlock"), action: unlock)
                        .fontWeight(.semibold)
                        .disabled(password.isEmpty || store.isBusy)
                }
            }
        }
        .tint(AppTheme.accent)
        .preferredColorScheme(.dark)
    }

    private func unlock() {
        guard !password.isEmpty else { return }
        store.unlock(password: password)
    }
}

private struct PatchStorePresentationModifier: ViewModifier {
    @ObservedObject var store: PatchProjectStore

    func body(content: Content) -> some View {
        content
            .sheet(item: $store.passwordRequest, onDismiss: store.cancelUnlock) { request in
                PatchUnlockView(store: store, request: request)
            }
    }
}

extension View {
    func patchStorePresentation(_ store: PatchProjectStore) -> some View {
        modifier(PatchStorePresentationModifier(store: store))
    }
}

private struct PatchProjectDetailView: View {
    @Environment(\.appLanguage) private var language
    @ObservedObject var store: PatchProjectStore
    let projectID: UUID
    @State private var showEditor = false
    @State private var editingRule: PatchRule?
    @State private var showApplyConfirmation = false
    @State private var showRestoreConfirmation = false
    @State private var showChangedRestoreConfirmation = false
    @State private var showResetConfirmation = false
    @State private var restoreChangedPaths: [String] = []
    @State private var isWorking = false
    @State private var workingMessage = "Aplicando patch..."
    @State private var actionAlert: PatchStoreAlert?
    @State private var shareRequest: PatchShareRequest?

    private var item: PatchLibraryItem? {
        store.items.first(where: { $0.id == projectID })
    }

    private var receipt: PatchTransactionReceipt? {
        DevicePatchService.latestReceipt(projectID: projectID)
    }

    private var isWorkspaceProject: Bool {
        (item?.summary.schemaVersion ?? 1) >= 2
    }

    var body: some View {
        List {
            if isWorking {
                Section {
                    HStack(spacing: 12) {
                        ProgressView()
                            .controlSize(.regular)
                            .tint(AppTheme.accent)
                        Text(workingMessage)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 6)
                    .accessibilityElement(children: .combine)
                }
            }
            if let item, let project = item.project {
                Section(language.text("patch.information")) {
                    if !project.author.isEmpty {
                        patchInfoRow(
                            label: language.text("patch.author"),
                            value: project.author
                        )
                    }
                    patchInfoRow(label: language.text("patch.privacy")) {
                        Label(
                            language.text(project.isPrivate
                                ? "patch.private"
                                : "patch.public"),
                            systemImage: project.isPrivate
                                ? "eye.slash.fill"
                                : "eye"
                        )
                        .foregroundStyle(project.isPrivate ? AppTheme.accent : Color.secondary)
                    }
                    if let origin = item.origin {
                        patchInfoRow(
                            label: language.text("repository.source"),
                            value: origin.repositoryName
                        )
                    }
                }

                if project.isPrivate && !item.canInspectContents {
                    Section {
                        VStack(spacing: 10) {
                            Image(systemName: "lock.shield.fill")
                                .font(.system(size: 30, weight: .medium))
                                .foregroundStyle(AppTheme.accent)
                            Text(language.text("patch.private_hidden_title"))
                                .font(.headline)
                            Text(language.text("patch.private_hidden_message"))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 20)
                    }
                } else if isWorkspaceProject {
                    Section {
                        ForEach(project.allBundleIdentifiers, id: \.self) { bundleID in
                            Label {
                                Text(bundleID)
                                    .font(.subheadline.monospaced())
                            } icon: {
                                Image(systemName: "app.dashed")
                                    .foregroundStyle(AppTheme.accent)
                            }
                        }
                        LabeledContent(language.text("patch.files")) {
                            Text("\(project.rules.count)")
                        }
                        LabeledContent(language.text("patch.folders")) {
                            Text("\(project.directories.count)")
                        }
                        if let workspaceURL = item.workspaceURL {
                            NavigationLink {
                                FileBrowserView(
                                    containerPath: workspaceURL.path,
                                    title: project.name,
                                    bundleID: nil
                                )
                            } label: {
                                Label(
                                    language.text("patch.open_workspace"),
                                    systemImage: "folder"
                                )
                            }
                        }
                    } header: {
                        Text(language.text("patch.workspace"))
                    } footer: {
                        Text(language.text("patch.workspace_detail_footer"))
                    }
                } else {
                    Section {
                        ForEach(project.rules) { rule in
                            Button {
                                editingRule = rule
                            } label: {
                                HStack(spacing: 10) {
                                    ruleSummary(rule)
                                    Spacer(minLength: 8)
                                    Image(systemName: "chevron.right")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.tertiary)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityHint(language.text("patch.edit_rule_hint"))
                        }
                    } header: {
                        Text(language.text("patch.rules"))
                    } footer: {
                        Text(language.text("patch.legacy_footer"))
                    }
                }

                if (!project.isPrivate || item.canInspectContents),
                   let settings = project.settings, !settings.fields.isEmpty {
                    PatchSettingsEditor(project: project)
                }

                Section(language.text("patch.password")) {
                    HStack(spacing: 12) {
                        Image(systemName: item.summary.isPasswordProtected ? "lock.fill" : "lock.open")
                            .foregroundStyle(AppTheme.accent)
                            .frame(width: 24)
                        Text(language.text(item.summary.isPasswordProtected
                            ? "patch.password_locked"
                            : "patch.no_password"))
                            .font(.subheadline)
                    }
                }

                Section {
                    Button {
                        showApplyConfirmation = true
                    } label: {
                        Label {
                            Text(language.text("patch.apply"))
                                .foregroundStyle(.red)
                        } icon: {
                            Image(systemName: "checkmark.shield.fill")
                                .foregroundStyle(AppTheme.accent)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .disabled(isWorking || receipt != nil)

                    if receipt != nil {
                        Button {
                            showResetConfirmation = true
                        } label: {
                            actionLabel("patch.reset", systemImage: "arrow.counterclockwise.circle")
                        }
                        .disabled(isWorking)

                        Button(role: .destructive) {
                            showRestoreConfirmation = true
                        } label: {
                            actionLabel("patch.restore", systemImage: "arrow.uturn.backward.circle")
                        }
                        .disabled(isWorking)
                    }

                    Button(action: prepareExport) {
                        actionLabel("patch.export", systemImage: "square.and.arrow.up")
                    }
                    .disabled(isWorking)
                } footer: {
                    Text(language.text("patch.apply_footer"))
                }
            }
        }
        .listStyle(.insetGrouped)
        .disabled(isWorking)
        .navigationTitle(item?.project?.name ?? language.text("patch.title"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                if isWorking {
                    ProgressView()
                } else if !isWorkspaceProject, item?.canInspectContents == true {
                    Button(language.text("patch.edit")) { showEditor = true }
                        .disabled(item?.project == nil)
                }
            }
        }
        .sheet(isPresented: $showEditor) {
            if let item, let project = item.project {
                PatchProjectEditorView(
                    existingProject: project,
                    passwordIsProtected: item.summary.isPasswordProtected
                ) { updatedProject, _ in
                    store.update(project: updatedProject)
                }
            }
        }
        .sheet(item: $editingRule) { rule in
            PatchRuleEditorView(rule: rule) { updatedRule in
                updateRule(updatedRule)
            }
        }
        .confirmationDialog(
            language.text("patch.apply_confirm_title"),
            isPresented: $showApplyConfirmation,
            titleVisibility: .visible
        ) {
            Button(language.text("patch.apply")) { apply() }
            Button(language.text("common.cancel"), role: .cancel) {}
        } message: {
            Text(language.text("patch.apply_confirm_message"))
        }
        .confirmationDialog(
            language.text("patch.restore_confirm_title"),
            isPresented: $showRestoreConfirmation,
            titleVisibility: .visible
        ) {
            Button(language.text("patch.restore"), role: .destructive) { prepareRestore() }
            Button(language.text("common.cancel"), role: .cancel) {}
        } message: {
            Text(language.text("patch.restore_confirm_message"))
        }
        .confirmationDialog(
            language.text("patch.restore_changed_title"),
            isPresented: $showChangedRestoreConfirmation,
            titleVisibility: .visible
        ) {
            Button(language.text("patch.restore_changed_action"), role: .destructive) {
                restore(allowChangedTargets: true)
            }
            Button(language.text("common.cancel"), role: .cancel) {}
        } message: {
            Text(changedRestoreMessage)
        }
        .confirmationDialog(
            language.text("patch.reset_confirm_title"),
            isPresented: $showResetConfirmation,
            titleVisibility: .visible
        ) {
            Button(language.text("patch.reset"), role: .destructive) { resetToAppliedState() }
            Button(language.text("common.cancel"), role: .cancel) {}
        } message: {
            Text(language.text("patch.reset_confirm_message"))
        }
        .alert(item: $actionAlert) { alert in
            Alert(
                title: Text(language.text(alert.titleKey)),
                message: Text(alert.message(language: language)),
                dismissButton: .default(Text(language.text("common.ok")))
            )
        }
        .sheet(item: $shareRequest) { request in
            PatchActivityView(items: [request.url])
                .ignoresSafeArea()
        }
    }

    private func actionLabel(_ key: String, systemImage: String) -> some View {
        Label(language.text(key), systemImage: systemImage)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func patchInfoRow(
        label: String,
        value: String
    ) -> some View {
        patchInfoRow(label: label) {
            Text(value)
                .foregroundStyle(.primary)
        }
    }

    private func patchInfoRow<Content: View>(
        label: String,
        @ViewBuilder value: () -> Content
    ) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
                .foregroundStyle(.secondary)
            Spacer(minLength: 16)
            value()
                .multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.subheadline)
        .padding(.vertical, 5)
    }

    private func ruleSummary(_ rule: PatchRule) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(rule.bundleID)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
            Text(rule.relativePath)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(2)
            Label(rule.replacementFilename, systemImage: "arrow.triangle.2.circlepath")
                .font(.caption)
                .foregroundStyle(AppTheme.accent)
        }
        .padding(.vertical, 3)
    }

    private func updateRule(_ updatedRule: PatchRule) {
        guard var project = item?.project,
              let index = project.rules.firstIndex(where: { $0.id == updatedRule.id }) else {
            return
        }
        project.rules[index] = updatedRule
        project.updatedAt = Date()
        do {
            try PatchPackageCodec.validate(project)
            store.update(project: project)
        } catch let error as PatchPackageError {
            actionAlert = PatchStoreAlert(
                titleKey: "common.failed",
                messageKey: error.localizationKey,
                messageArgument: error.localizationArgument
            )
        } catch {
            actionAlert = PatchStoreAlert(
                titleKey: "common.failed",
                messageKey: "patch.error.invalid_project"
            )
        }
    }

    private func apply() {
        guard !isWorking, let item, let baseProject = item.project else { return }
        let patchDisplayName = store.displayName(for: item)
        workingMessage = "Aplicando patch..."
        isWorking = true
        Task.detached(priority: .userInitiated) {
            do {
                let project = item.summary.schemaVersion >= 2 && item.canInspectContents
                    ? try PatchProjectLibrary.synchronizeWorkspace(item: item)
                    : baseProject
                _ = try DevicePatchService.apply(project: project)
                await MainActor.run {
                    store.reload()
                    isWorking = false
                    store.showPatchToggleToast(isActivated: true, displayName: patchDisplayName)
                }
            } catch let error as PatchPackageError {
                await MainActor.run {
                    isWorking = false
                    actionAlert = PatchStoreAlert(
                        titleKey: "common.failed",
                        messageKey: privateErrorKey(for: error),
                        messageArgument: privateErrorArgument(for: error)
                    )
                }
            } catch {
                await MainActor.run {
                    isWorking = false
                    actionAlert = PatchStoreAlert(titleKey: "common.failed", messageKey: "patch.error.apply")
                }
            }
        }
    }

    private func prepareExport() {
        guard !isWorking, let item else { return }
        workingMessage = "Preparando arquivo..."
        isWorking = true
        Task.detached(priority: .userInitiated) {
            do {
                if item.summary.schemaVersion >= 2, item.canInspectContents {
                    _ = try PatchProjectLibrary.synchronizeWorkspace(item: item)
                }
                await MainActor.run {
                    store.reload()
                    isWorking = false
                    shareRequest = PatchShareRequest(url: item.packageURL)
                }
            } catch let error as PatchPackageError {
                await MainActor.run {
                    isWorking = false
                    actionAlert = PatchStoreAlert(
                        titleKey: "common.failed",
                        messageKey: privateErrorKey(for: error),
                        messageArgument: privateErrorArgument(for: error)
                    )
                }
            } catch {
                await MainActor.run {
                    isWorking = false
                    actionAlert = PatchStoreAlert(
                        titleKey: "common.failed",
                        messageKey: "patch.error.invalid_project"
                    )
                }
            }
        }
    }

    private var changedRestoreMessage: String {
        guard item?.project?.isPrivate != true || item?.isAuthorCopy == true else {
            return language.text(
                "patch.restore_changed_private_message",
                Int64(restoreChangedPaths.count)
            )
        }
        var visiblePaths = restoreChangedPaths.prefix(5).joined(separator: "\n")
        if restoreChangedPaths.count > 5 {
            visiblePaths += "\n…"
        }
        return language.text(
            "patch.restore_changed_message",
            Int64(restoreChangedPaths.count),
            visiblePaths
        )
    }

    private func prepareRestore() {
        guard !isWorking, let receipt else { return }
        let patchDisplayName = item.map { store.displayName(for: $0) } ?? "Patch"
        workingMessage = "Verificando arquivos para restauração..."
        isWorking = true
        Task.detached(priority: .userInitiated) {
            do {
                let inspection = try DevicePatchService.inspectRestore(receipt: receipt)
                if inspection.changedTargets.isEmpty {
                    try DevicePatchService.restore(receipt: receipt)
                    await MainActor.run {
                        isWorking = false
                        store.showPatchToggleToast(isActivated: false, displayName: patchDisplayName)
                    }
                } else {
                    await MainActor.run {
                        isWorking = false
                        restoreChangedPaths = inspection.changedTargets.map(\.displayPath)
                        showChangedRestoreConfirmation = true
                    }
                }
            } catch let error as PatchPackageError {
                await MainActor.run {
                    isWorking = false
                    actionAlert = PatchStoreAlert(
                        titleKey: "common.failed",
                        messageKey: privateErrorKey(for: error),
                        messageArgument: privateErrorArgument(for: error)
                    )
                }
            } catch {
                await MainActor.run {
                    isWorking = false
                    actionAlert = PatchStoreAlert(
                        titleKey: "common.failed",
                        messageKey: "patch.error.restore"
                    )
                }
            }
        }
    }

    private func restore(allowChangedTargets: Bool) {
        guard !isWorking, let receipt else { return }
        let patchDisplayName = item.map(store.displayName(for:)) ?? "Patch"
        workingMessage = "Restaurando originais..."
        isWorking = true
        Task.detached(priority: .userInitiated) {
            do {
                try DevicePatchService.restore(
                    receipt: receipt,
                    allowChangedTargets: allowChangedTargets
                )
                await MainActor.run {
                    isWorking = false
                    store.showPatchToggleToast(isActivated: false, displayName: patchDisplayName)
                }
            } catch let error as PatchPackageError {
                await MainActor.run {
                    isWorking = false
                    actionAlert = PatchStoreAlert(
                        titleKey: "common.failed",
                        messageKey: privateErrorKey(for: error),
                        messageArgument: privateErrorArgument(for: error)
                    )
                }
            } catch {
                await MainActor.run {
                    isWorking = false
                    actionAlert = PatchStoreAlert(titleKey: "common.failed", messageKey: "patch.error.restore")
                }
            }
        }
    }

    private func resetToAppliedState() {
        guard !isWorking, let receipt, let project = item?.project else { return }
        workingMessage = "Reaplicando patch..."
        isWorking = true
        Task.detached(priority: .userInitiated) {
            do {
                try DevicePatchService.resetToAppliedState(
                    receipt: receipt,
                    project: project
                )
                await MainActor.run {
                    isWorking = false
                    actionAlert = PatchStoreAlert(
                        titleKey: "common.done",
                        messageKey: "patch.reset_message"
                    )
                }
            } catch let error as PatchPackageError {
                await MainActor.run {
                    isWorking = false
                    actionAlert = PatchStoreAlert(
                        titleKey: "common.failed",
                        messageKey: privateErrorKey(for: error),
                        messageArgument: privateErrorArgument(for: error)
                    )
                }
            } catch {
                await MainActor.run {
                    isWorking = false
                    actionAlert = PatchStoreAlert(
                        titleKey: "common.failed",
                        messageKey: "patch.error.reset"
                    )
                }
            }
        }
    }

    private func privateErrorKey(for error: PatchPackageError) -> String {
        guard item?.project?.isPrivate == true,
              item?.isAuthorCopy == false else {
            return error.localizationKey
        }
        return "patch.error.private_operation"
    }

    private func privateErrorArgument(for error: PatchPackageError) -> String? {
        guard item?.project?.isPrivate == true,
              item?.isAuthorCopy == false else {
            return error.localizationArgument
        }
        return nil
    }
}

private struct PendingPackageToggle: Identifiable {
    let packageID: UUID
    let shouldApply: Bool
    var id: UUID { packageID }
}

private struct PatchShareRequest: Identifiable {
    let id = UUID()
    let url: URL
}

private struct PatchActivityView: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(
        _ uiViewController: UIActivityViewController,
        context: Context
    ) {}
}


private struct PatchToggleToastView: View {
    let toast: PatchToggleToast

    private var statusColor: Color {
        toast.isActivated ? AppTheme.accent : AppTheme.silver
    }

    private var statusIcon: String {
        toast.isActivated ? "checkmark" : "xmark"
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: statusIcon)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(statusColor)
                .frame(width: 34, height: 34)
                .background(statusColor.opacity(0.13), in: Circle())

            VStack(alignment: .leading, spacing: 3) {
                Text(toast.title)
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                Text(toast.message)
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .foregroundStyle(AppTheme.mutedText)
                    .fixedSize(horizontal: false, vertical: true)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(AppTheme.cardBackground)
                .overlay {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .stroke(statusColor.opacity(0.48), lineWidth: 0.8)
                }
                .shadow(color: .black.opacity(0.28), radius: 14, x: 0, y: 6)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
        .allowsHitTesting(false)
    }
}


private struct PatchSettingsEditor: View {
    let project: PatchProject
    private var projectID: UUID { project.id }
    private var fields: [PatchSettingField] { project.settings?.fields ?? [] }

    @State private var values: [String: PatchSettingValue]
    @State private var removedFields: Set<String>
    @State private var didPrefill = false

    init(project: PatchProject) {
        self.project = project
        let state = PatchSettingsStore.load(for: project.id)
        _values = State(initialValue: state.values)
        _removedFields = State(initialValue: Set(state.removedFields))
    }

    var body: some View {
        Section {
            ForEach(fields) { field in
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(field.label)
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        Text(field.type.uppercased())
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                    }

                    settingControl(for: field)

                    if field.canRemove == true {
                        Toggle(
                            "Excluir este campo",
                            isOn: Binding(
                                get: { removedFields.contains(field.id) },
                                set: { enabled in
                                    if enabled { removedFields.insert(field.id) }
                                    else { removedFields.remove(field.id) }
                                    persist()
                                }
                            )
                        )
                        .font(.caption)
                        .tint(AppTheme.accent)
                    }
                }
                .padding(.vertical, 5)
            }
        } header: {
            Text("Personalizações do patch")
        } footer: {
            Text("Os valores e as opções de exclusão ficam salvos somente neste dispositivo e neste patch.")
        }
        .onAppear(perform: prefillFromCurrentFiles)
    }

    private func prefillFromCurrentFiles() {
        guard !didPrefill else { return }
        didPrefill = true
        let projectCopy = project
        DispatchQueue.global(qos: .utility).async {
            let prefilled = (try? DevicePatchService.loadSettingsPrefillValues(project: projectCopy)) ?? [:]
            DispatchQueue.main.async {
                for (fieldID, value) in prefilled where values[fieldID] == nil {
                    values[fieldID] = value
                }
                PatchSettingsStore.mergePrefill(prefilled, for: projectID)
                let stored = PatchSettingsStore.load(for: projectID)
                values = stored.values
                removedFields = Set(stored.removedFields)
            }
        }
    }

    @ViewBuilder
    private func settingControl(for field: PatchSettingField) -> some View {
        switch field.type {
        case "boolean":
            Toggle(
                field.label,
                isOn: Binding(
                    get: {
                        if case .bool(let value) = selectedValue(for: field) { return value }
                        return false
                    },
                    set: { values[field.id] = .bool($0); persist() }
                )
            )
            .labelsHidden()
            .tint(AppTheme.accent)

        case "integer":
            TextField("Número inteiro", text: textBinding(for: field))
                .keyboardType(.numberPad)
                .textFieldStyle(.roundedBorder)

        case "double":
            TextField("Número decimal", text: textBinding(for: field))
                .keyboardType(.decimalPad)
                .textFieldStyle(.roundedBorder)

        case "date":
            DatePicker(
                field.label,
                selection: Binding(
                    get: {
                        if case .date(let value) = selectedValue(for: field) { return value }
                        return Date()
                    },
                    set: { values[field.id] = .date($0); persist() }
                ),
                displayedComponents: [.date, .hourAndMinute]
            )
            .labelsHidden()

        case "data":
            if field.multiline == true {
                TextEditor(text: textBinding(for: field))
                    .frame(minHeight: 100)
                    .scrollContentBackground(.hidden)
                    .padding(6)
                    .background(AppTheme.cardBackground, in: RoundedRectangle(cornerRadius: 9))
            } else {
                TextField(field.encoding == "base64" ? "Base64" : "Texto", text: textBinding(for: field))
                    .textFieldStyle(.roundedBorder)
            }

        default:
            if let options = field.options, !options.isEmpty {
                Picker(field.label, selection: optionBinding(for: field)) {
                    ForEach(Array(options.enumerated()), id: \.offset) { entry in
                        Text(entry.element.label).tag(entry.element.value)
                    }
                }
                .pickerStyle(.menu)
            } else if field.multiline == true {
                TextEditor(text: textBinding(for: field))
                    .frame(minHeight: 90)
                    .scrollContentBackground(.hidden)
                    .padding(6)
                    .background(AppTheme.cardBackground, in: RoundedRectangle(cornerRadius: 9))
            } else {
                TextField(field.label, text: textBinding(for: field))
                    .textFieldStyle(.roundedBorder)
            }
        }
    }

    private func selectedValue(for field: PatchSettingField) -> PatchSettingValue {
        values[field.id] ?? field.defaultValue ?? .string("")
    }

    private func textBinding(for field: PatchSettingField) -> Binding<String> {
        Binding(
            get: { displayString(for: selectedValue(for: field), field: field) },
            set: { text in
                switch field.type {
                case "integer":
                    if let value = Int(text) { values[field.id] = .integer(value) }
                    else { values[field.id] = .string(text) }
                case "double":
                    let normalized = text.replacingOccurrences(of: ",", with: ".")
                    if let value = Double(normalized), value.isFinite { values[field.id] = .double(value) }
                    else { values[field.id] = .string(text) }
                default:
                    values[field.id] = .string(text)
                }
                persist()
            }
        )
    }

    private func optionBinding(for field: PatchSettingField) -> Binding<PatchSettingValue> {
        Binding(
            get: { selectedValue(for: field) },
            set: { values[field.id] = $0; persist() }
        )
    }

    private func displayString(for value: PatchSettingValue, field: PatchSettingField) -> String {
        switch value {
        case .string(let value): return value
        case .bool(let value): return value ? "true" : "false"
        case .integer(let value): return String(value)
        case .double(let value): return String(value)
        case .date(let value): return ISO8601DateFormatter().string(from: value)
        case .data(let value):
            if field.encoding == "utf8" { return String(data: value, encoding: .utf8) ?? "" }
            return value.base64EncodedString()
        }
    }

    private func persist() {
        PatchSettingsStore.save(
            values: values,
            removedFields: removedFields,
            for: projectID
        )
    }
}
