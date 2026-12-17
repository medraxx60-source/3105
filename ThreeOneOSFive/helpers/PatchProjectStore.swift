import Foundation
import CryptoKit
import Network

struct LicensedPatchCategory: Codable, Identifiable, Equatable {
    let id: UUID
    let name: String
    let icon: String
    let display_order: Int
    let is_active: Bool
}

struct LicensedRevocationRecord: Decodable {
    let package_id: String
    let reason: String
}

struct PatchStoreAlert: Identifiable {
    let id = UUID()
    let titleKey: String
    let messageKey: String
    var messageArgument: String?

    init(titleKey: String, messageKey: String, messageArgument: String? = nil) {
        self.titleKey = titleKey
        self.messageKey = messageKey
        self.messageArgument = messageArgument
    }

    func message(language: AppLanguage) -> String {
        if let messageArgument {
            return language.text(messageKey, messageArgument)
        }
        return language.text(messageKey)
    }
}

struct PatchRestoreConfirmation {
    let packageID: UUID
    let changedPaths: [String]
}

struct PatchToggleToast: Identifiable, Equatable {
    let id = UUID()
    let isActivated: Bool
    let displayName: String

    var title: String { isActivated ? "Patch ativado" : "Patch desativado" }
    var message: String {
        "\(displayName) foi \(isActivated ? "ativado" : "desativado") com sucesso."
    }
}

@MainActor
final class PatchProjectStore: ObservableObject {
    @Published private(set) var items: [PatchLibraryItem] = []
    @Published private(set) var categories: [LicensedPatchCategory] = []
    @Published private(set) var packageCategoryIDs: [UUID: UUID] = [:]
    @Published private(set) var isBusy = false {
        didSet {
            if !isBusy { processPendingLicensedSyncIfPossible() }
        }
    }
    @Published private(set) var isSyncing = false {
        didSet {
            if !isSyncing { processPendingLicensedSyncIfPossible() }
        }
    }
    @Published var passwordRequest: PatchPasswordRequest?
    @Published var alert: PatchStoreAlert?
    @Published private(set) var patchToggleToast: PatchToggleToast?
    @Published var restoreConfirmation: PatchRestoreConfirmation?
    @Published var unlockErrorKey: String?
    @Published private(set) var licensedPackageFailures: [String: String] = [:]
    @Published private(set) var licensedPackageFilenames: [String: String] = [:]
    @Published private(set) var licensedPackageDisplayNames: [String: String] = [:]
    @Published private(set) var lastLicensedSyncAttemptAt: Date?
    @Published private(set) var lastLicensedSyncSucceededAt: Date?
    @Published private(set) var lastLicensedSyncError: String?
    @Published private(set) var syncNoticeKey: String?
    @Published private(set) var syncNoticeIsWarning = false
    private var syncNoticeTask: Task<Void, Never>?

    private struct PendingUnlock {
        let data: Data
        let summary: PatchPackageSummary
        let existingURL: URL?
        let origin: PatchPackageOrigin?
    }

    private var pendingUnlock: PendingUnlock?
    private var hasPendingForcedLicensedSync = false
    private var lastLicensedSyncAt: Date? = UserDefaults.standard.object(forKey: "FireSiX.lastLicensedSyncAt") as? Date
    private var realtimeDebounceTask: Task<Void, Never>?
    private var licensedSyncRetryTask: Task<Void, Never>?
    private var licensedSyncRetryAttempt = 0
    private let licensedSyncInterval: TimeInterval = 6 * 60 * 60
    private let networkMonitor = NWPathMonitor()
    private let networkMonitorQueue = DispatchQueue(label: "FireSiX.NetworkMonitor")
    private var realtimeCatalogListener: FireSiXRealtimeCatalogListener?

    init() {
        licensedPackageDisplayNames = Self.loadCachedPackageDisplayNames()
        isBusy = true
        Task.detached(priority: .userInitiated) { [weak self] in
            let loadedItems = PatchProjectLibrary.load()
            await self?.finishInitialLoad(loadedItems)
        }
        networkMonitor.pathUpdateHandler = { [weak self] path in
            guard path.status == .satisfied else { return }
            Task { @MainActor [weak self] in
                self?.syncLicensedPackages()
            }
        }
        networkMonitor.start(queue: networkMonitorQueue)
        realtimeCatalogListener = FireSiXRealtimeCatalogListener()
        startRealtime()
    }

    deinit {
        realtimeDebounceTask?.cancel()
        networkMonitor.cancel()
    }

    func startRealtime() {
        guard let realtimeCatalogListener else { return }
        realtimeCatalogListener.start { [weak self] in
            Task { @MainActor [weak self] in
                self?.scheduleRealtimeSync()
            }
        }
    }

    func stopRealtime() {
        realtimeCatalogListener?.stop()
    }

    func reload() {
        items = PatchProjectLibrary.load()
    }

    func setApplied(_ shouldApply: Bool, for item: PatchLibraryItem) {
        guard !isBusy else { return }
        guard let baseProject = item.project else {
            alert = PatchStoreAlert(titleKey: "common.failed", messageKey: "patch.error.invalid_project")
            return
        }
        if shouldApply, DevicePatchService.latestReceipt(projectID: item.id) != nil { return }
        guard shouldApply || DevicePatchService.latestReceipt(projectID: item.id) != nil else { return }

        let patchDisplayName = displayName(for: item)
        isBusy = true
        Task.detached(priority: .userInitiated) { [weak self] in
            do {
                if shouldApply {
                    var project = item.summary.schemaVersion >= 2 && item.canInspectContents
                        ? try PatchProjectLibrary.synchronizeWorkspace(item: item)
                        : baseProject
                    if let settings = project.settings {
                        project.settings = PatchSettingsStore.applying(settings, projectID: project.id)
                    }
                    _ = try DevicePatchService.apply(
                        project: project,
                        requireAllTargets: item.summary.schemaVersion >= 9
                    )
                    await self?.finishPatchToggle(isActivated: true, displayName: patchDisplayName)
                } else if let receipt = DevicePatchService.latestReceipt(projectID: item.id) {
                    let inspection = try DevicePatchService.inspectRestore(receipt: receipt)
                    if !inspection.changedTargets.isEmpty {
                        await self?.requestChangedRestoreConfirmation(
                            packageID: item.id,
                            paths: inspection.changedTargets.map(\.displayPath)
                        )
                        return
                    }
                    try DevicePatchService.restore(receipt: receipt)
                    await self?.finishPatchToggle(isActivated: false, displayName: patchDisplayName)
                }
            } catch let error as PatchPackageError {
                await self?.failPatchToggle(
                    messageKey: Self.privateErrorKey(for: error, item: Optional(item)),
                    argument: Self.privateErrorArgument(for: error, item: Optional(item))
                )
            } catch {
                await self?.failPatchToggle(
                    messageKey: shouldApply ? "patch.error.apply" : "patch.error.restore"
                )
            }
        }
    }

    private nonisolated static func privateErrorKey(for error: PatchPackageError, item: PatchLibraryItem?) -> String {
        guard item?.project?.isPrivate == true, item?.isAuthorCopy == false else {
            return error.localizationKey
        }
        return "patch.error.private_operation"
    }

    private nonisolated static func privateErrorArgument(for error: PatchPackageError, item: PatchLibraryItem?) -> String? {
        guard item?.project?.isPrivate == true, item?.isAuthorCopy == false else {
            return error.localizationArgument
        }
        return nil
    }

    func confirmChangedRestore() {
        guard !isBusy, let confirmation = restoreConfirmation,
              let receipt = DevicePatchService.latestReceipt(projectID: confirmation.packageID) else { return }
        restoreConfirmation = nil
        let patchDisplayName = items.first(where: { $0.id == confirmation.packageID }).map { displayName(for: $0) } ?? "Patch"
        isBusy = true
        Task.detached(priority: .userInitiated) { [weak self] in
            do {
                try DevicePatchService.restore(receipt: receipt, allowChangedTargets: true)
                await self?.finishPatchToggle(isActivated: false, displayName: patchDisplayName)
            } catch let error as PatchPackageError {
                let item = await self?.items.first(where: { $0.id == confirmation.packageID })
                await self?.failPatchToggle(
                    messageKey: Self.privateErrorKey(for: error, item: item),
                    argument: Self.privateErrorArgument(for: error, item: item)
                )
            } catch {
                await self?.failPatchToggle(messageKey: "patch.error.restore")
            }
        }
    }

    private func requestChangedRestoreConfirmation(packageID: UUID, paths: [String]) {
        isBusy = false
        restoreConfirmation = PatchRestoreConfirmation(packageID: packageID, changedPaths: paths)
    }

    private func finishPatchToggle(isActivated: Bool, displayName: String) {
        reload()
        isBusy = false
        showPatchToggleToast(isActivated: isActivated, displayName: displayName)
    }

    func showPatchToggleToast(isActivated: Bool, displayName: String) {
        let toast = PatchToggleToast(
            isActivated: isActivated,
            displayName: displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Patch" : displayName
        )
        patchToggleToast = toast
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_200_000_000)
            guard let self, self.patchToggleToast?.id == toast.id else { return }
            self.patchToggleToast = nil
        }
    }

    private func failPatchToggle(messageKey: String, argument: String? = nil) {
        isBusy = false
        alert = PatchStoreAlert(
            titleKey: "common.failed",
            messageKey: messageKey,
            messageArgument: argument
        )
    }

    func syncLicensedPackages(force: Bool = false) {
        guard !isBusy, !isSyncing else {
            if force { hasPendingForcedLicensedSync = true }
            return
        }
        guard let licenseID = try? LicenseSecureStore.loadLicenseID(),
              let deviceToken = try? LicenseSecureStore.deviceToken() else { return }
        if !force, let lastLicensedSyncAt,
           Date().timeIntervalSince(lastLicensedSyncAt) < licensedSyncInterval {
            return
        }
        licensedSyncRetryTask?.cancel()
        licensedSyncRetryTask = nil
        isSyncing = true

        Task.detached(priority: .utility) { [weak self] in
            do {
                // A falha nesta consulta impede concluir a sincronização; nenhum arquivo local é removido.
                let delivery = try await LicensedPackageDeliveryClient.fetch(
                    licenseID: licenseID,
                    deviceToken: deviceToken
                )

                await self?.recordLicensedCatalog(delivery.packages)
                await self?.recordLicensedCategories(delivery.categories ?? [])
                // Persist revocations before attempting cleanup. Also resume removals
                // left pending by an earlier synchronization attempt.
                var revokedIDs = Set<UUID>()
                var revocationReasons: [UUID: String] = [:]
                for record in delivery.revoked_packages ?? [] {
                    if let packageID = UUID(uuidString: record.package_id) {
                        revokedIDs.insert(packageID)
                        revocationReasons[packageID] = record.reason
                    }
                }
                for rawID in delivery.revoked_package_ids ?? [] {
                    if let packageID = UUID(uuidString: rawID) {
                        revokedIDs.insert(packageID)
                    }
                }
                let previouslyPending = try PatchProjectLibrary.pendingRevokedRemovalIDs()
                revokedIDs.formUnion(previouslyPending)
                for packageID in revokedIDs {
                    do {
                        try await self?.removeRevokedPackage(
                            packageID,
                            reason: revocationReasons[packageID] ?? "removed",
                            licenseID: licenseID,
                            deviceToken: deviceToken
                        )
                    } catch {
                        log("patch: revoked package cleanup deferred for \\(packageID.uuidString): \\(error.localizedDescription)")
                    }
                }

                // Cada pacote é independente: uma falha não interrompe os seguintes.
                for listed in delivery.packages {
                    do {
                        guard let packageID = UUID(uuidString: listed.package_id) else {
                            throw PatchPackageError.invalidProject
                        }
                        // The catalog carries the SHA-256 of the encrypted package.
                        // Skip the download only when the local bytes match and the key is present.
                        let existingURL = await self?.existingPackageURL(for: packageID)
                        if let existingURL, let expectedHash = listed.content_sha256?.lowercased(),
                           expectedHash.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil,
                           let localData = try? PatchProjectLibrary.readPackage(at: existingURL) {
                            let localHash = SHA256.hash(data: localData)
                                .map { String(format: "%02x", $0) }.joined()
                            if localHash == expectedHash,
                               let localSummary = try? PatchPackageCodec.inspect(localData),
                               localSummary.packageID == packageID,
                               localSummary.keyFingerprint.map({ String(format: "%02x", $0) }).joined() == listed.key_fingerprint.lowercased(),
                               (try? PatchKeyStore.load(for: localSummary)) != nil {
                                await self?.clearLicensedPackageFailure(listed.package_id)
                                continue
                            }
                        }
                        let response = try await LicensedPackageDeliveryClient.fetch(
                            licenseID: licenseID,
                            deviceToken: deviceToken,
                            packageID: packageID.uuidString
                        )
                        guard response.packages.count == 1,
                              let delivered = response.packages.first,
                              delivered.package_id.caseInsensitiveCompare(packageID.uuidString) == .orderedSame,
                              let packageDataValue = delivered.package_data_base64,
                              let contentKeyValue = delivered.content_key_base64,
                              let packageData = Data(base64Encoded: packageDataValue),
                              let contentKey = Data(base64Encoded: contentKeyValue) else {
                            throw PatchPackageError.remoteImportFailed
                        }
                        try Self.validateDownloadedPackage(
                            data: packageData,
                            expectedHash: listed.content_sha256,
                            expectedSize: listed.file_size
                        )
                        let summary = try PatchPackageCodec.inspect(packageData)
                        let fingerprint = summary.keyFingerprint
                            .map { String(format: "%02x", $0) }
                            .joined()
                        guard summary.packageID == packageID,
                              (listed.schema_version == nil || listed.schema_version == summary.schemaVersion),
                              (delivered.schema_version == nil || delivered.schema_version == summary.schemaVersion),
                              (delivered.content_sha256 == nil ||
                               delivered.content_sha256?.caseInsensitiveCompare(listed.content_sha256 ?? "") == .orderedSame),
                              (delivered.file_size == nil || delivered.file_size == listed.file_size),
                              fingerprint == listed.key_fingerprint.lowercased(),
                              fingerprint == delivered.key_fingerprint.lowercased(),
                              contentKey.count == 32 else {
                            throw PatchPackageError.invalidPasswordOrCorruptedPackage
                        }
                        let decoded = try PatchPackageCodec.decode(packageData, contentKey: contentKey)
                        if let existingURL,
                           (try? PatchProjectLibrary.readPackage(at: existingURL)) == packageData {
                            try PatchKeyStore.store(contentKey, for: summary)
                            if let originalFilename = delivered.filename ?? listed.filename {
                                try? PatchProjectLibrary.saveOriginalFilename(
                                    originalFilename, packageID: packageID
                                )
                            }
                            await self?.clearLicensedPackageFailure(listed.package_id)
                            try? await LicensedPackageDeliveryClient.reportSyncFailure(
                                licenseID: licenseID, deviceToken: deviceToken,
                                packageID: listed.package_id,
                                filename: delivered.filename ?? listed.filename ?? listed.package_id + ".3105",
                                errorMessage: nil
                            )
                            continue
                        }
                        // Capture the previous package identity before replacing its bytes.
                        // Keychain entries are fingerprint-scoped, so a rotated content key
                        // must retire the old entry only after the new package is installed.
                        let previousSummary: PatchPackageSummary? = {
                            guard let existingURL,
                                  let previousData = try? PatchProjectLibrary.readPackage(at: existingURL) else {
                                return nil
                            }
                            return try? PatchPackageCodec.inspect(previousData)
                        }()
                        try PatchKeyStore.store(contentKey, for: summary)
                        do {
                            try PatchProjectLibrary.installImportedPackage(
                                data: packageData,
                                decoded: decoded,
                                summary: summary,
                                existingURL: existingURL,
                                originalFilename: delivered.filename ?? listed.filename
                            )
                        } catch {
                            try? PatchKeyStore.delete(for: summary)
                            throw error
                        }
                        if let previousSummary,
                           previousSummary.packageID == summary.packageID,
                           previousSummary.keyFingerprint != summary.keyFingerprint {
                            try? PatchKeyStore.delete(for: previousSummary)
                        }
                        await self?.clearLicensedPackageFailure(listed.package_id)
                        await self?.recordPackageUpdated()
                        try? await LicensedPackageDeliveryClient.reportSyncFailure(
                            licenseID: licenseID, deviceToken: deviceToken,
                            packageID: listed.package_id,
                            filename: delivered.filename ?? listed.filename ?? listed.package_id + ".3105",
                            errorMessage: nil
                        )
                    } catch {
                        await self?.recordLicensedPackageFailure(listed.package_id, message: error.localizedDescription)
                        try? await LicensedPackageDeliveryClient.reportSyncFailure(
                            licenseID: licenseID, deviceToken: deviceToken,
                            packageID: listed.package_id,
                            filename: listed.filename ?? listed.package_id + ".3105",
                            errorMessage: error.localizedDescription
                        )
                        log("patch: package sync failed for \\(listed.package_id): \\(error.localizedDescription)")
                        continue
                    }
                }
                await self?.finishLicensedPackageSync(catalogSucceeded: true)
            } catch {
                log("patch: licensed package catalog sync failed; local files preserved")
                await self?.finishLicensedPackageSync(catalogSucceeded: false)
            }
        }
    }


    private func processPendingLicensedSyncIfPossible() {
        guard hasPendingForcedLicensedSync, !isBusy, !isSyncing else { return }
        hasPendingForcedLicensedSync = false
        syncLicensedPackages(force: true)
    }

    private func scheduleRealtimeSync() {
        realtimeDebounceTask?.cancel()
        realtimeDebounceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled else { return }
            self?.syncLicensedPackages(force: true)
        }
    }

    private func finishInitialLoad(_ loadedItems: [PatchLibraryItem]) {
        items = loadedItems
        isBusy = false
        syncLicensedPackages()
    }

    func create(project: PatchProject, password: String?) {
        runOperation(successMessageKey: "patch.created_message") {
            let encoded = try PatchPackageCodec.encodeNew(project: project, password: password)
            let summary = try PatchPackageCodec.inspect(encoded.data)
            let workspace = try PatchWorkspaceService.createWorkspace(for: project)
            var savedURL: URL?
            do {
                if summary.isPasswordProtected {
                    try PatchKeyStore.store(encoded.contentKey, for: summary)
                }
                savedURL = try PatchProjectLibrary.save(
                    data: encoded.data,
                    projectName: project.name
                )
                try PatchProjectLibrary.markAsAuthorCopy(packageID: project.id)
            } catch {
                try? FileManager.default.removeItem(at: workspace)
                if let savedURL {
                    try? FileManager.default.removeItem(at: savedURL)
                }
                try? PatchKeyStore.delete(for: summary)
                throw error
            }
        }
    }

    func update(project: PatchProject) {
        guard let item = items.first(where: { $0.id == project.id }),
              let contentKey = item.contentKey else {
            present(.invalidProject)
            return
        }
        runOperation(successMessageKey: "patch.updated_message") {
            let original = try PatchProjectLibrary.readPackage(at: item.packageURL)
            let updated = try PatchPackageCodec.update(
                original,
                project: project,
                contentKey: contentKey,
                schemaVersion: PatchPackageCodec.latestSchemaVersion
            )
            _ = try PatchProjectLibrary.save(
                data: updated,
                projectName: project.name,
                existingURL: item.packageURL
            )
        }
    }

    func importPackage(at sourceURL: URL) {
        guard !isBusy else { return }
        isBusy = true
        let hasAccess = sourceURL.startAccessingSecurityScopedResource()
        Task.detached(priority: .userInitiated) { [weak self] in
            defer {
                if hasAccess { sourceURL.stopAccessingSecurityScopedResource() }
            }
            do {
                let data = try PatchProjectLibrary.readPackage(at: sourceURL)
                let summary = try PatchPackageCodec.inspect(data)
                let existingURL = await self?.existingPackageURL(for: summary.packageID)
                if let pending = try Self.persistImportedPackage(
                    data: data,
                    summary: summary,
                    existingURL: existingURL
                ) {
                    await self?.requestPassword(pending: pending)
                } else {
                    await self?.finishOperation(successMessageKey: "patch.imported_message")
                }
            } catch let error as PatchPackageError {
                await self?.failOperation(error)
            } catch {
                await self?.failOperation(.unsupportedFormat)
            }
        }
    }

    @discardableResult
    func importPackage(
        data: Data,
        password: String? = nil,
        origin: PatchPackageOrigin? = nil
    ) -> Bool {
        guard !isBusy else { return false }
        isBusy = true
        Task.detached(priority: .userInitiated) { [weak self] in
            do {
                let summary = try PatchPackageCodec.inspect(data)
                let existingURL = await self?.existingPackageURL(for: summary.packageID)
                if let pending = try Self.persistImportedPackage(
                    data: data,
                    summary: summary,
                    existingURL: existingURL,
                    password: password,
                    origin: origin
                ) {
                    await self?.requestPassword(pending: pending)
                } else {
                    await self?.finishOperation(successMessageKey: "patch.imported_message")
                }
            } catch let error as PatchPackageError {
                await self?.failOperation(error)
            } catch {
                await self?.failOperation(.unsupportedFormat)
            }
        }
        return true
    }

    func presentImportError(_ error: PatchPackageError) {
        present(error)
    }

    func importPackage(from source: PatchImportSource) {
        switch source {
        case .file(let url):
            importPackage(at: url)
        case .remote(let url):
            importPackage(fromRemoteURL: url)
        case .invalid:
            present(.invalidImportLink)
        }
    }

    private func importPackage(fromRemoteURL remoteURL: URL) {
        guard !isBusy,
              PatchImportRoute.validatedRemoteURL(remoteURL) != nil else {
            if !isBusy { present(.invalidImportLink) }
            return
        }
        isBusy = true
        Task.detached(priority: .userInitiated) { [weak self] in
            do {
                let configuration = URLSessionConfiguration.ephemeral
                configuration.timeoutIntervalForRequest = 60
                configuration.timeoutIntervalForResource = 600
                let session = URLSession(configuration: configuration)
                defer { session.invalidateAndCancel() }

                let (temporaryURL, response) = try await session.download(from: remoteURL)
                defer { try? FileManager.default.removeItem(at: temporaryURL) }
                guard let response = response as? HTTPURLResponse,
                      (200..<300).contains(response.statusCode),
                      let finalURL = response.url,
                      PatchImportRoute.validatedRemoteURL(finalURL) != nil else {
                    throw PatchPackageError.remoteImportFailed
                }

                let data = try PatchProjectLibrary.readPackage(at: temporaryURL)
                let summary = try PatchPackageCodec.inspect(data)
                let existingURL = await self?.existingPackageURL(for: summary.packageID)
                if let pending = try Self.persistImportedPackage(
                    data: data,
                    summary: summary,
                    existingURL: existingURL
                ) {
                    await self?.requestPassword(pending: pending)
                } else {
                    await self?.finishOperation(successMessageKey: "patch.imported_message")
                }
            } catch let error as PatchPackageError {
                await self?.failOperation(error)
            } catch {
                await self?.failOperation(.remoteImportFailed)
            }
        }
    }

    func requestUnlock(for item: PatchLibraryItem) {
        guard item.isLocked, !isBusy else { return }
        do {
            let data = try PatchProjectLibrary.readPackage(at: item.packageURL)
            pendingUnlock = PendingUnlock(
                data: data,
                summary: item.summary,
                existingURL: item.packageURL,
                origin: item.origin
            )
            passwordRequest = PatchPasswordRequest(
                summary: item.summary,
                origin: item.origin
            )
        } catch let error as PatchPackageError {
            present(error)
        } catch {
            present(.unsupportedFormat)
        }
    }

    func unlock(password: String) {
        guard let pending = pendingUnlock, !isBusy else { return }
        isBusy = true
        unlockErrorKey = nil
        Task.detached(priority: .userInitiated) { [weak self] in
            do {
                let decoded = try PatchPackageCodec.decode(pending.data, password: password)
                try PatchKeyStore.store(decoded.contentKey, for: pending.summary)
                do {
                    try PatchProjectLibrary.installImportedPackage(
                        data: pending.data,
                        decoded: decoded,
                        summary: pending.summary,
                        existingURL: pending.existingURL,
                        origin: pending.origin
                    )
                } catch {
                    try? PatchKeyStore.delete(for: pending.summary)
                    throw error
                }
                await self?.clearPendingUnlock()
                await self?.finishOperation(successMessageKey: "patch.unlocked_message")
            } catch let error as PatchPackageError {
                await self?.failUnlock(error)
            } catch {
                await self?.failUnlock(.invalidPasswordOrCorruptedPackage)
            }
        }
    }

    func cancelUnlock() {
        clearPendingUnlock()
        isBusy = false
    }

    func clearUnlockError() {
        unlockErrorKey = nil
    }

    func delete(_ item: PatchLibraryItem) {
        do {
            try PatchProjectLibrary.delete(item)
            reload()
        } catch let error as PatchPackageError {
            present(error)
        } catch {
            present(.invalidProject)
        }
    }

    func synchronizeWorkspace(projectID: UUID, reportsSuccess: Bool = false) {
        guard let item = items.first(where: { $0.id == projectID }),
              item.summary.schemaVersion >= 2,
              !isBusy else { return }
        isBusy = true
        Task.detached(priority: .userInitiated) { [weak self] in
            do {
                _ = try PatchProjectLibrary.synchronizeWorkspace(item: item)
                await self?.finishWorkspaceSynchronization(reportsSuccess: reportsSuccess)
            } catch let error as PatchPackageError {
                await self?.failOperation(error)
            } catch {
                await self?.failOperation(.invalidProject)
            }
        }
    }

    private func finishWorkspaceSynchronization(reportsSuccess: Bool) {
        reload()
        isBusy = false
        if reportsSuccess {
            alert = PatchStoreAlert(
                titleKey: "common.done",
                messageKey: "patch.workspace_synced_message"
            )
        }
    }

    private func runOperation(
        successMessageKey: String,
        operation: @escaping () throws -> Void
    ) {
        guard !isBusy else { return }
        isBusy = true
        Task.detached(priority: .userInitiated) { [weak self] in
            do {
                try operation()
                await self?.finishOperation(successMessageKey: successMessageKey)
            } catch let error as PatchPackageError {
                await self?.failOperation(error)
            } catch {
                await self?.failOperation(.invalidProject)
            }
        }
    }

    private func requestPassword(pending: PendingUnlock) {
        pendingUnlock = pending
        passwordRequest = PatchPasswordRequest(
            summary: pending.summary,
            origin: pending.origin
        )
        isBusy = false
    }

    private func existingPackageURL(for packageID: UUID) -> URL? {
        items.first(where: { $0.id == packageID })?.packageURL
    }

    private func removeRevokedPackage(
        _ packageID: UUID,
        reason: String,
        licenseID: String,
        deviceToken: String
    ) async throws {
        let item = items.first(where: { $0.id == packageID })
        try PatchProjectLibrary.enqueueRevokedRemoval(
            packageID: packageID,
            keyFingerprint: item?.summary.keyFingerprint
        )

        // Restore only when an active/prepared application receipt exists.
        if let receipt = DevicePatchService.latestReceipt(projectID: packageID) {
            try DevicePatchService.restore(receipt: receipt)
        }
        guard try !DevicePatchService.hasActiveReceipt(projectID: packageID) else {
            throw PatchPackageError.activePatchCannotBeDeleted
        }

        try PatchProjectLibrary.completeRevokedRemoval(
            packageID: packageID,
            packageURL: item?.packageURL
        )

        // Only show a notice when this device actually had the package.
        if item != nil { await recordPackageRevoked(reason: reason) }
        try await LicensedPackageDeliveryClient.acknowledgeRemoval(
            licenseID: licenseID,
            deviceToken: deviceToken,
            packageID: packageID.uuidString
        )
        clearLicensedPackageFailure(packageID.uuidString)
    }

    private nonisolated static func persistImportedPackage(
        data: Data,
        summary: PatchPackageSummary,
        existingURL: URL?,
        password: String? = nil,
        origin: PatchPackageOrigin? = nil
    ) throws -> PendingUnlock? {
        if let key = try PatchKeyStore.load(for: summary) {
            let decoded = try PatchPackageCodec.decode(data, contentKey: key)
            try PatchProjectLibrary.installImportedPackage(
                data: data,
                decoded: decoded,
                summary: summary,
                existingURL: existingURL,
                origin: origin
            )
            return nil
        }
        if summary.isPasswordProtected {
            guard let password else {
                return PendingUnlock(
                    data: data,
                    summary: summary,
                    existingURL: existingURL,
                    origin: origin
                )
            }
            let decoded = try PatchPackageCodec.decode(data, password: password)
            try PatchKeyStore.store(decoded.contentKey, for: summary)
            do {
                try PatchProjectLibrary.installImportedPackage(
                    data: data,
                    decoded: decoded,
                    summary: summary,
                    existingURL: existingURL,
                    origin: origin
                )
            } catch {
                try? PatchKeyStore.delete(for: summary)
                throw error
            }
            return nil
        }
        let decoded = try PatchPackageCodec.decode(data, password: nil)
        try PatchProjectLibrary.installImportedPackage(
            data: data,
            decoded: decoded,
            summary: summary,
            existingURL: existingURL,
            origin: origin
        )
        return nil
    }

    private func clearPendingUnlock() {
        pendingUnlock = nil
        passwordRequest = nil
        unlockErrorKey = nil
    }

    private nonisolated static func validateDownloadedPackage(
        data: Data,
        expectedHash: String?,
        expectedSize: Int64?
    ) throws {
        guard let expectedHash = expectedHash?.lowercased(),
              expectedHash.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil else {
            throw PatchPackageError.invalidPasswordOrCorruptedPackage
        }
        let actualHash = SHA256.hash(data: data)
            .map { String(format: "%02x", $0) }.joined()
        guard actualHash == expectedHash,
              expectedSize == nil || expectedSize == Int64(data.count) else {
            throw PatchPackageError.invalidPasswordOrCorruptedPackage
        }
    }

    private func scheduleLicensedSyncRetry() {
        guard licensedSyncRetryTask == nil else { return }
        let delays: [UInt64] = [30, 120, 300, 900]
        let delay = delays[min(licensedSyncRetryAttempt, delays.count - 1)]
        licensedSyncRetryAttempt = min(licensedSyncRetryAttempt + 1, delays.count - 1)
        licensedSyncRetryTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: delay * 1_000_000_000)
            guard !Task.isCancelled else { return }
            self?.licensedSyncRetryTask = nil
            self?.syncLicensedPackages(force: true)
        }
    }

    private func finishLicensedPackageSync(catalogSucceeded: Bool) {
        items = PatchProjectLibrary.load()
        let now = Date()
        lastLicensedSyncAttemptAt = now
        if catalogSucceeded {
            lastLicensedSyncAt = now
            UserDefaults.standard.set(now, forKey: "FireSiX.lastLicensedSyncAt")
            lastLicensedSyncSucceededAt = now
            lastLicensedSyncError = licensedPackageFailures.isEmpty ? nil : "package_failures"
            if licensedPackageFailures.isEmpty {
                licensedSyncRetryTask?.cancel()
                licensedSyncRetryTask = nil
                licensedSyncRetryAttempt = 0
                if syncNoticeKey == "sync.notice_stale" {
                    syncNoticeTask?.cancel()
                    syncNoticeKey = nil
                    syncNoticeIsWarning = false
                }
            } else {
                scheduleLicensedSyncRetry()
            }
        } else {
            lastLicensedSyncError = "catalog_unavailable"
            showSyncNotice("sync.notice_stale", warning: true, persistent: true)
            scheduleLicensedSyncRetry()
        }
        isBusy = false
        isSyncing = false
    }

    func licensedFilename(for packageID: String) -> String {
        licensedPackageFilenames[packageID] ?? packageID
    }

    func isLicensedPackage(_ packageID: UUID) -> Bool {
        licensedPackageFilenames[packageID.uuidString] != nil
    }

    func retryLicensedPackage(_ rawID: String) {
        guard !isBusy,
              let packageID = UUID(uuidString: rawID),
              let licenseID = try? LicenseSecureStore.loadLicenseID(),
              let deviceToken = try? LicenseSecureStore.deviceToken() else { return }
        isBusy = true
        Task.detached(priority: .utility) { [weak self] in
            do {
                let response = try await LicensedPackageDeliveryClient.fetch(
                    licenseID: licenseID, deviceToken: deviceToken, packageID: packageID.uuidString
                )
                guard response.packages.count == 1,
                      let delivered = response.packages.first,
                      delivered.package_id.caseInsensitiveCompare(packageID.uuidString) == .orderedSame,
                      let packageDataValue = delivered.package_data_base64,
                      let contentKeyValue = delivered.content_key_base64,
                      let packageData = Data(base64Encoded: packageDataValue),
                      let contentKey = Data(base64Encoded: contentKeyValue) else {
                    throw PatchPackageError.remoteImportFailed
                }
                try Self.validateDownloadedPackage(
                    data: packageData,
                    expectedHash: delivered.content_sha256,
                    expectedSize: delivered.file_size
                )
                let summary = try PatchPackageCodec.inspect(packageData)
                let fingerprint = summary.keyFingerprint.map { String(format: "%02x", $0) }.joined()
                guard summary.packageID == packageID,
                      (delivered.schema_version == nil || delivered.schema_version == summary.schemaVersion),
                      fingerprint == delivered.key_fingerprint.lowercased(),
                      contentKey.count == 32 else {
                    throw PatchPackageError.invalidPasswordOrCorruptedPackage
                }
                let decoded = try PatchPackageCodec.decode(packageData, contentKey: contentKey)
                let existingURL = await self?.existingPackageURL(for: packageID)
                try PatchKeyStore.store(contentKey, for: summary)
                do {
                    try PatchProjectLibrary.installImportedPackage(
                        data: packageData, decoded: decoded, summary: summary,
                        existingURL: existingURL, originalFilename: delivered.filename
                    )
                } catch {
                    try? PatchKeyStore.delete(for: summary)
                    throw error
                }
                await self?.clearLicensedPackageFailure(rawID)
                try? await LicensedPackageDeliveryClient.reportSyncFailure(
                    licenseID: licenseID, deviceToken: deviceToken,
                    packageID: rawID, filename: delivered.filename ?? rawID + ".3105",
                    errorMessage: nil
                )
                await self?.finishLicensedPackageSync(catalogSucceeded: true)
            } catch {
                await self?.recordLicensedPackageFailure(rawID, message: error.localizedDescription)
                let failedFilename = await self?.licensedFilename(for: rawID) ?? rawID + ".3105"
                try? await LicensedPackageDeliveryClient.reportSyncFailure(
                    licenseID: licenseID, deviceToken: deviceToken,
                    packageID: rawID, filename: failedFilename,
                    errorMessage: error.localizedDescription
                )
                await self?.finishLicensedPackageSync(catalogSucceeded: true)
            }
        }
    }

    private func showSyncNotice(_ key: String, warning: Bool, persistent: Bool) {
        syncNoticeTask?.cancel()
        syncNoticeKey = key
        syncNoticeIsWarning = warning
        guard !persistent else { return }
        syncNoticeTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard !Task.isCancelled else { return }
            self?.syncNoticeKey = nil
        }
    }

    private func recordPackageUpdated() {
        showSyncNotice("sync.notice_updated", warning: false, persistent: false)
    }

    private func recordPackageRevoked(reason: String) {
        let key = reason == "disabled" ? "sync.notice_disabled" : "sync.notice_removed"
        showSyncNotice(key, warning: true, persistent: false)
    }
    private func recordLicensedCatalog(_ records: [LicensedPatchDeliveryRecord]) {
        var mapping = packageCategoryIDs
        for record in records {
            guard let packageID = UUID(uuidString: record.package_id) else { continue }
            if let raw = record.category_id, let categoryID = UUID(uuidString: raw) { mapping[packageID] = categoryID }
            else { mapping.removeValue(forKey: packageID) }
        }
        packageCategoryIDs = mapping
        if let data = try? JSONEncoder().encode(mapping.map { ["package_id": $0.key.uuidString, "category_id": $0.value.uuidString] }) { UserDefaults.standard.set(data, forKey: "FireSiX.packageCategoryIDs") }
        licensedPackageFilenames = Dictionary(
            records.map { ($0.package_id, $0.filename ?? $0.package_id + ".3105") },
            uniquingKeysWith: { first, _ in first }
        )
        licensedPackageDisplayNames = Dictionary(
            records.compactMap { record in
                guard let name = record.display_name?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !name.isEmpty else { return nil }
                return (record.package_id.lowercased(), name)
            },
            uniquingKeysWith: { first, _ in first }
        )
        if let data = try? JSONEncoder().encode(licensedPackageDisplayNames) {
            UserDefaults.standard.set(data, forKey: "FireSiX.packageDisplayNames")
        }
    }

    func displayName(for item: PatchLibraryItem) -> String {
        if let custom = licensedPackageDisplayNames[item.id.uuidString.lowercased()] {
            return custom
        }
        let raw = item.originalFilename ?? item.packageURL.lastPathComponent
        if raw.lowercased().hasSuffix(".3105") {
            return String(raw.dropLast(5))
        }
        return raw
    }

    private static func loadCachedPackageDisplayNames() -> [String: String] {
        guard let data = UserDefaults.standard.data(forKey: "FireSiX.packageDisplayNames"),
              let names = try? JSONDecoder().decode([String: String].self, from: data) else {
            return [:]
        }
        return names
    }

    private func recordLicensedCategories(_ records: [LicensedPatchCategory]) {
        let active = records.filter(\.is_active).sorted { $0.display_order == $1.display_order ? $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending : $0.display_order < $1.display_order }
        guard !active.isEmpty else { return }
        categories = active
        if let data = try? JSONEncoder().encode(active) { UserDefaults.standard.set(data, forKey: "FireSiX.patchCategories") }
    }

    private static func loadCachedCategories() -> [LicensedPatchCategory] {
        guard let data = UserDefaults.standard.data(forKey: "FireSiX.patchCategories"), let values = try? JSONDecoder().decode([LicensedPatchCategory].self, from: data), !values.isEmpty else { return [LicensedPatchCategory(id: UUID(uuidString: "9e9086e1-4539-49ed-a88d-df7c9fc477a0")!, name: "Patches", icon: "folder", display_order: 0, is_active: true)] }
        return values
    }

    private static func loadCachedPackageCategories() -> [UUID: UUID] {
        guard let data = UserDefaults.standard.data(forKey: "FireSiX.packageCategoryIDs"), let rows = try? JSONDecoder().decode([[String: String]].self, from: data) else { return [:] }
        return Dictionary(rows.compactMap { row -> (UUID, UUID)? in guard let p = row["package_id"].flatMap(UUID.init(uuidString:)), let c = row["category_id"].flatMap(UUID.init(uuidString:)) else { return nil }; return (p,c) }, uniquingKeysWith: { _, new in new })
    }

    func categoryID(for item: PatchLibraryItem) -> UUID? { packageCategoryIDs[item.id] }

    private func recordLicensedPackageFailure(_ id: String, message: String) {
        licensedPackageFailures[id] = message
        showSyncNotice("sync.notice_stale", warning: true, persistent: true)
    }

    private func clearLicensedPackageFailure(_ id: String) {
        licensedPackageFailures.removeValue(forKey: id)
    }

    private func finishOperation(successMessageKey: String) {
        reload()
        isBusy = false
        alert = PatchStoreAlert(titleKey: "common.done", messageKey: successMessageKey)
    }

    private func failOperation(_ error: PatchPackageError) {
        isBusy = false
        present(error)
    }

    private func failUnlock(_ error: PatchPackageError) {
        isBusy = false
        // Keep the password sheet open so the user can retry.
        // Presenting an alert while dismissing the sheet swallows the message.
        if case .invalidPasswordOrCorruptedPackage = error {
            unlockErrorKey = "patch.error.wrong_password"
        } else {
            unlockErrorKey = error.localizationKey
        }
    }

    private func present(_ error: PatchPackageError) {
        alert = PatchStoreAlert(
            titleKey: "common.failed",
            messageKey: error.localizationKey,
            messageArgument: error.localizationArgument
        )
    }
}
struct LicensedPatchDeliveryRecord: Decodable {
    let package_id: String
    let filename: String?
    let schema_version: Int?
    let key_fingerprint: String
    let revision: Int?
    let content_sha256: String?
    let file_size: Int64?
    let category_id: String?
    let display_name: String?
    let package_data_base64: String?
    let content_key_base64: String?
}

private struct LicensedPatchDeliveryResponse: Decodable {
    let packages: [LicensedPatchDeliveryRecord]
    let revoked_package_ids: [String]?
    let revoked_packages: [LicensedRevocationRecord]?
    let categories: [LicensedPatchCategory]?
}

private enum LicensedPackageDeliveryClient {
    static func fetch(
        licenseID: String,
        deviceToken: String,
        packageID: String? = nil
    ) async throws -> LicensedPatchDeliveryResponse {
        let endpoint = LicenseServiceConfiguration.functionsURL
            .appendingPathComponent("licensed-patches")
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(
            LicenseServiceConfiguration.publishableKey,
            forHTTPHeaderField: "apikey"
        )
        var body = ["license_id": licenseID, "device_token": deviceToken]
        if let packageID { body["package_id"] = packageID }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw PatchPackageError.remoteImportFailed
        }
        return try JSONDecoder().decode(LicensedPatchDeliveryResponse.self, from: data)
    }

    static func acknowledgeRemoval(
        licenseID: String,
        deviceToken: String,
        packageID: String
    ) async throws {
        guard UUID(uuidString: packageID) != nil else {
            throw PatchPackageError.invalidProject
        }
        let endpoint = LicenseServiceConfiguration.functionsURL
            .appendingPathComponent("acknowledge-patch-removal")
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(
            LicenseServiceConfiguration.publishableKey,
            forHTTPHeaderField: "apikey"
        )
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "license_id": licenseID,
            "device_token": deviceToken,
            "package_id": packageID
        ])
        let (_, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw PatchPackageError.remoteImportFailed
        }
    }

    static func reportSyncFailure(
        licenseID: String,
        deviceToken: String,
        packageID: String,
        filename: String,
        errorMessage: String?
    ) async throws {
        guard UUID(uuidString: packageID) != nil else { return }
        let endpoint = LicenseServiceConfiguration.functionsURL
            .appendingPathComponent("report-patch-sync-failure")
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(
            LicenseServiceConfiguration.publishableKey,
            forHTTPHeaderField: "apikey"
        )
        let body: [String: Any] = [
            "license_id": licenseID,
            "device_token": deviceToken,
            "package_id": packageID,
            "filename": filename,
            "error_message": errorMessage ?? "",
            "app_version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown",
            "resolved": errorMessage == nil
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (_, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw PatchPackageError.remoteImportFailed
        }
    }
}



struct PatchSettingsState: Codable {
    var values: [String: PatchSettingValue]
    var removedFields: [String]
}

enum PatchSettingsStore {
    private static func storageKey(for projectID: UUID) -> String {
        "FireSiX.patch-settings.\(projectID.uuidString)"
    }

    static func load(for projectID: UUID) -> PatchSettingsState {
        guard let data = UserDefaults.standard.data(forKey: storageKey(for: projectID)),
              let state = try? PropertyListDecoder().decode(PatchSettingsState.self, from: data) else {
            return PatchSettingsState(values: [:], removedFields: [])
        }
        return state
    }

    static func save(
        values: [String: PatchSettingValue],
        removedFields: Set<String>,
        for projectID: UUID
    ) {
        let state = PatchSettingsState(
            values: values,
            removedFields: removedFields.sorted()
        )
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        guard let data = try? encoder.encode(state) else { return }
        UserDefaults.standard.set(data, forKey: storageKey(for: projectID))
    }

    static func mergePrefill(
        _ prefilledValues: [String: PatchSettingValue],
        for projectID: UUID
    ) {
        guard !prefilledValues.isEmpty else { return }
        var state = load(for: projectID)
        for (fieldID, value) in prefilledValues where state.values[fieldID] == nil {
            state.values[fieldID] = value
        }
        save(
            values: state.values,
            removedFields: Set(state.removedFields),
            for: projectID
        )
    }

    static func applying(_ settings: PatchSettings, projectID: UUID) -> PatchSettings {
        var runtime = settings
        let state = load(for: projectID)
        let allowedIDs = Set(settings.fields.map(\.id))
        runtime.values = state.values.filter { allowedIDs.contains($0.key) }
        runtime.removedFields = Set(state.removedFields.filter { allowedIDs.contains($0) })
        return runtime
    }
}
