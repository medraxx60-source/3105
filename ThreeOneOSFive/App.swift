import SwiftUI
import UIKit
import Security

@main
struct ThreeOneOSFiveApp: App {
    @StateObject private var appState = AppState()
    @StateObject private var patchDraftCoordinator = PatchDraftCoordinator()
    @StateObject private var fileOperationCoordinator = FileOperationCoordinator()
    @StateObject private var patchStore = PatchProjectStore()
    @StateObject private var repositoryStore = PackageRepositoryStore()
    @StateObject private var bannerStore = FireSiXBannerStore()
    @StateObject private var licenseManager = LicenseManager()
    @AppStorage(AppLanguage.storageKey) private var languageCode = AppLanguage.english.rawValue
    @State private var showOnboarding = OnboardingStore.shouldShow()
    @AppStorage("firesix.lastGamePreparationAt") private var lastGamePreparationAt: Double = 0
    @AppStorage("firesix.pendingGamePreparation") private var pendingGamePreparation = false
    @AppStorage("firesix.didLeaveForGamePreparation") private var didLeaveForGamePreparation = false
    @State private var showGameReminder = false
    @State private var showGameLaunchError = false
    @State private var showAttribution = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init() {
        setupLogCapture()
        log("app: 3105 launching — iOS \(AppInfo.osVersion) (\(AppInfo.osBuild)) \(AppInfo.machineName)")
    }

    private func presentGameReminderIfDue() {
        guard licenseManager.isLicensed, !showOnboarding, !showGameReminder else { return }
        let lastPreparation = lastGamePreparationAt > 0
            ? Date(timeIntervalSince1970: lastGamePreparationAt)
            : nil
        guard GamePreparationSchedule.isDue(lastPreparationAt: lastPreparation) else { return }
        showGameReminder = true
    }

    private func completeGamePreparationIfReturned() {
        guard pendingGamePreparation, didLeaveForGamePreparation else { return }
        lastGamePreparationAt = Date().timeIntervalSince1970
        pendingGamePreparation = false
        didLeaveForGamePreparation = false
        log("game: preparation automatically recorded after returning to FireSiX")
    }

    private func openGameAfterReminder() {
        showGameReminder = false
        pendingGamePreparation = false
        didLeaveForGamePreparation = false
        openFreeFire(using: ["freefire://", "freefireth://"], at: 0)
    }

    private func openFreeFire(using schemes: [String], at index: Int) {
        guard index < schemes.count, let gameURL = URL(string: schemes[index]) else {
            pendingGamePreparation = false
            didLeaveForGamePreparation = false
            log("game: no Free Fire URL scheme could be opened")
            showGameLaunchError = true
            return
        }

        UIApplication.shared.open(gameURL, options: [:]) { success in
            if success {
                pendingGamePreparation = true
                log("game: iOS accepted Free Fire launch request; waiting for return")
            } else {
                log("game: Free Fire URL scheme failed: \(schemes[index])")
                openFreeFire(using: schemes, at: index + 1)
            }
        }
    }

    private var language: AppLanguage {
        AppLanguage(rawValue: languageCode) ?? .english
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if licenseManager.isLicensed {
                    ZStack {
                        ContentView()
                            .sheet(isPresented: $showGameReminder) {
                                GameReminderSheet(
                                    title: language.text("game_reminder.title"),
                                    intro: language.text("game_reminder.intro"),
                                    steps: [
                                        (language.text("game_reminder.step1.title"), language.text("game_reminder.step1.detail")),
                                        (language.text("game_reminder.step2.title"), language.text("game_reminder.step2.detail")),
                                        (language.text("game_reminder.step3.title"), language.text("game_reminder.step3.detail"))
                                    ],
                                    openTitle: language.text("game_reminder.open_game"),
                                    laterTitle: language.text("game_reminder.later"),
                                    onOpenGame: openGameAfterReminder,
                                    onLater: { showGameReminder = false }
                                )
                            }
                            .environmentObject(appState)
                            .environmentObject(patchDraftCoordinator)
                            .environmentObject(fileOperationCoordinator)
                            .environmentObject(patchStore)
                            .environmentObject(repositoryStore)
                            .environmentObject(bannerStore)
                            .environmentObject(licenseManager)
                            .environment(\.appLanguage, language)
                            .environment(\.locale, language.locale)
                            .opacity(showOnboarding ? 0 : 1)
                            .allowsHitTesting(!showOnboarding)

                        if showOnboarding {
                            OnboardingView {
                                OnboardingStore.markCompleted()
                                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.24)) {
                                    showOnboarding = false
                                }
                                appState.detectSupport()
                            }
                            .environment(\.appLanguage, language)
                            .environment(\.locale, language.locale)
                            .transition(
                                reduceMotion
                                    ? .opacity
                                    : .opacity.combined(with: .scale(scale: 0.98))
                            )
                            .zIndex(1)
                        }
                    }
                    .displayIdentityAttribution(isPresented: $showAttribution, enabled: !showOnboarding)
                    .alert(language.text("game_reminder.open_failed_title"), isPresented: $showGameLaunchError) {
                        Button(language.text("game_reminder.acknowledge"), role: .cancel) {}
                    } message: {
                        Text(language.text("game_reminder.open_failed"))
                    }
                    .onChange(of: showOnboarding) { isShowing in
                        if !isShowing { presentGameReminderIfDue() }
                    }
                    .sheet(isPresented: $showAttribution) {
                        DisplayAttributionSheet()
                    }
                    .onAppear {
                        if !showOnboarding {
                            appState.detectSupport()
                            presentGameReminderIfDue()
                        }
                    }
                    .onOpenURL { url in
                        patchDraftCoordinator.presentImport(url)
                    }
                } else {
                    LicenseActivationView(manager: licenseManager)
                }
            }
            .onChange(of: scenePhase) { phase in
                switch phase {
                case .active:
                    completeGamePreparationIfReturned()
                    patchStore.startRealtime()
                    bannerStore.startRealtime()
                    bannerStore.refresh()
                    if licenseManager.isLicensed && !showOnboarding {
                        appState.detectSupport()
                        presentGameReminderIfDue()
                    }
                case .inactive, .background:
                    if phase == .background && pendingGamePreparation {
                        didLeaveForGamePreparation = true
                    }
                    patchStore.stopRealtime()
                    bannerStore.stopRealtime()
                @unknown default:
                    break
                }
            }
            .task {
                await licenseManager.checkOnLaunch()
            }
        }
    }
}

enum GamePreparationSchedule {
    static func isDue(lastPreparationAt: Date?, now: Date = Date()) -> Bool {
        guard let lastPreparationAt else { return true }
        let calendar = Calendar.current
        let resetToday = calendar.date(
            bySettingHour: 2,
            minute: 0,
            second: 0,
            of: lastPreparationAt
        ) ?? lastPreparationAt
        let nextDailyReset = resetToday > lastPreparationAt
            ? resetToday
            : (calendar.date(byAdding: .day, value: 1, to: resetToday) ?? resetToday)
        return now >= nextDailyReset || now.timeIntervalSince(lastPreparationAt) >= 24 * 60 * 60
    }
}

class AppState: ObservableObject {
    @Published var exploitStatus: ExploitStatus = .notStarted
    @Published var unsupportedMessage: String?
    @Published var kernelExploitRunning = false

    private var autoRunAttempted = false

    var kernelExploitApplicable: Bool {
        KernelExploit.isApplicable(
            major: AppInfo.versionTuple.major,
            minor: AppInfo.versionTuple.minor,
            patch: AppInfo.versionTuple.patch,
            build: AppInfo.osBuild
        )
    }

    var isSupported: Bool { unsupportedMessage == nil }

    func detectSupport() {
        let v = AppInfo.versionTuple
        let supported = ExploitSupportPolicy.isSupported(
            major: v.major,
            minor: v.minor,
            patch: v.patch,
            build: AppInfo.osBuild
        )
#if targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("--simulate-access") {
            exploitStatus = .success(method: "Simulator preview")
        }
#endif

        unsupportedMessage = supported ? nil : "iOS \(AppInfo.osVersion) (\(AppInfo.osBuild))"
        if let unsupportedMessage {
            exploitStatus = .unsupported(unsupportedMessage)
            return
        }

        let applicable = KernelExploit.isApplicable(
            major: v.major,
            minor: v.minor,
            patch: v.patch,
            build: AppInfo.osBuild
        )
        guard applicable else { return }

        refreshKernelExploitStatus()
        maybeAutoRunKernelExploit()
    }

    private func maybeAutoRunKernelExploit() {
        guard !kernelExploitRunning,
              !exploitStatus.isSuccess,
              !exploitStatus.isFailed,
              !autoRunAttempted else { return }
        autoRunAttempted = true
        log("app: starting kernel exploit automatically")
        runKernelExploitIfNeeded()
    }

    private func refreshKernelExploitStatus() {
        guard !kernelExploitRunning else { return }

        // iOS < 26: kernel R/W success persists (no sandbox probe)
        // iOS >= 26: verify full sandbox escape is still active
        if KernelExploit.requiresSandboxEscape {
            if KernelExploit.hasSandboxAccess() {
                if !exploitStatus.isSuccess {
                    exploitStatus = .success(method: "kexploit")
                    log("app: existing sandbox access is still active; skipping kernel exploit")
                }
            } else if exploitStatus.isSuccess {
                exploitStatus = .notStarted
                log("app: sandbox access is no longer active")
            }
        }
    }

    func runKernelExploitIfNeeded() {
        refreshKernelExploitStatus()
        guard !kernelExploitRunning,
              !exploitStatus.isSuccess,
              !exploitStatus.isFailed else { return }
        kernelExploitRunning = true
        exploitStatus = .notStarted
        log("app: running kernel exploit on background...")
        DispatchQueue.global(qos: .userInitiated).async {
            let ok = KernelExploit.run()
            DispatchQueue.main.async {
                self.kernelExploitRunning = false
                if ok {
                    self.exploitStatus = .success(method: "kexploit")
                    if KernelExploit.requiresSandboxEscape {
                        log("app: kernel exploit success — sandbox access verified")
                    } else {
                        log("app: kernel exploit success — kernel access active")
                    }
                } else {
                    self.exploitStatus = .failed(method: "kexploit", code: -1)
                    log("app: kernel exploit failed — relaunch the app before retrying")
                }
            }
        }
    }
}


// MARK: - Online license validation

enum LicenseServiceConfiguration {
    static let functionsURL = URL(string: "https://tiaogsfbvxyzfpkvchhs.supabase.co/functions/v1")!
    static let publishableKey = "sb_publishable_gMCjAy6q-E_8bnUjYJn2PA_pU8md9vH"
}

@MainActor
final class LicenseManager: ObservableObject {
    @Published private(set) var isLicensed = false
    @Published private(set) var isBusy = false
    @Published private(set) var message: String?
    @Published private(set) var licenseExpiresAt: Date?

    private let projectURL = LicenseServiceConfiguration.functionsURL.appendingPathComponent("check-license")
    private let publishableKey = LicenseServiceConfiguration.publishableKey

    func checkOnLaunch() async {
        guard !isBusy else { return }
        guard let licenseID = try? LicenseSecureStore.loadLicenseID() else {
            isLicensed = false
            return
        }
        await send(action: "validate", licenseID: licenseID, key: nil)
    }

    func activate(key: String) async {
        let normalized = key.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard normalized.range(of: #"^3105-[A-F0-9]{48}$"#, options: .regularExpression) != nil else {
            message = "license.error.invalid_key"
            return
        }
        await send(action: "activate", licenseID: nil, key: normalized)
    }

    func retryValidation() async {
        guard let licenseID = try? LicenseSecureStore.loadLicenseID() else { return }
        await send(action: "validate", licenseID: licenseID, key: nil)
    }

    private func parseLicenseExpiry(_ value: String?) -> Date? {
        guard let value else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: value) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: value)
    }

    private func send(action: String, licenseID: String?, key: String?) async {
        guard !isBusy else { return }
        isBusy = true
        message = nil
        defer { isBusy = false }

        do {
            let deviceToken = try LicenseSecureStore.deviceToken()
            var request = URLRequest(url: projectURL)
            request.httpMethod = "POST"
            request.timeoutInterval = 20
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue(publishableKey, forHTTPHeaderField: "apikey")

            var body: [String: String] = [
                "action": action,
                "device_token": deviceToken
            ]
            if let key { body["key"] = key }
            if let licenseID { body["license_id"] = licenseID }
            request.httpBody = try JSONSerialization.data(withJSONObject: body)

            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                message = "license.error.invalid_response"
                isLicensed = false
                return
            }

            let result = (try? JSONDecoder().decode(LicenseCheckResponse.self, from: data))
            if http.statusCode == 200, result?.status == "active" {
                guard let returnedID = result?.license_id,
                      UUID(uuidString: returnedID) != nil else {
                    isLicensed = false
                    try? LicenseSecureStore.deleteLicenseID()
                    message = "license.error.invalid_response"
                    return
                }

                do {
                    try LicenseSecureStore.saveLicenseID(returnedID)
                } catch {
                    isLicensed = false
                    message = "license.error.secure_save"
                    return
                }

                isLicensed = true
                licenseExpiresAt = parseLicenseExpiry(result?.expires_at)
                message = nil
                return
            }

            isLicensed = false
            switch result?.status {
            case "blocked":
                message = "license.error.blocked"
                try? LicenseSecureStore.deleteLicenseID()
            case "expired":
                message = "license.error.expired"
                try? LicenseSecureStore.deleteLicenseID()
            case "device_mismatch":
                message = "license.error.device_mismatch"
            case "invalid":
                message = "license.error.invalid"
                if action == "validate" {
                    try? LicenseSecureStore.deleteLicenseID()
                }
            default:
                message = "license.error.status.\(http.statusCode)"
            }
        } catch {
            isLicensed = false
            message = "license.error.connection"
        }
    }
}

private struct LicenseCheckResponse: Decodable {
    let status: String
    let license_id: String?
    let expires_at: String?
}

enum LicenseSecureStore {
    private static let service = "com.apple.mobile.MobileHouseArrest.license"
    private static let account = "device-token"
    private static let licenseAccount = "license-id"

    static func loadLicenseID() throws -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: licenseAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess,
              let data = result as? Data,
              let value = String(data: data, encoding: .utf8) else {
            throw LicenseStoreError.keychain
        }
        return value
    }

    static func saveLicenseID(_ value: String) throws {
        guard UUID(uuidString: value) != nil,
              let data = value.data(using: .utf8) else {
            throw LicenseStoreError.keychain
        }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: licenseAccount
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecSuccess { return }
        guard status == errSecItemNotFound else { throw LicenseStoreError.keychain }
        var item = query
        attributes.forEach { item[$0.key] = $0.value }
        guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else {
            throw LicenseStoreError.keychain
        }
    }

    static func deleteLicenseID() throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: licenseAccount
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw LicenseStoreError.keychain
        }
    }

    static func deviceToken() throws -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecSuccess, let data = result as? Data, data.count == 32 {
            return data.map { String(format: "%02x", $0) }.joined()
        }
        guard status == errSecItemNotFound else { throw LicenseStoreError.keychain }
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            throw LicenseStoreError.keychain
        }
        let data = Data(bytes)
        var item = query
        item.removeValue(forKey: kSecReturnData as String)
        item.removeValue(forKey: kSecMatchLimit as String)
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else {
            throw LicenseStoreError.keychain
        }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }
}

private enum LicenseStoreError: Error {
    case keychain
}

private struct LicenseActivationView: View {
    @ObservedObject var manager: LicenseManager
    @AppStorage(AppLanguage.storageKey) private var languageCode = AppLanguage.english.rawValue
    @State private var licenseKey = ""

    private var language: AppLanguage { AppLanguage(rawValue: languageCode) ?? .english }

    private var localizedMessage: String? {
        guard let message = manager.message else { return nil }
        let prefix = "license.error.status."
        if message.hasPrefix(prefix), let status = Int(message.dropFirst(prefix.count)) {
            return language.text("license.error.status", Int64(status))
        }
        return language.text(message)
    }

    var body: some View {
        ZStack {
            AppTheme.pageBackground.ignoresSafeArea()
            RadialGradient(
                colors: [AppTheme.accent.opacity(0.16), .clear],
                center: .top,
                startRadius: 12,
                endRadius: 420
            )
            .ignoresSafeArea()

            ScrollView(showsIndicators: false) {
                VStack(spacing: 22) {
                    HStack {
                        Spacer()
                        Menu {
                            ForEach(AppLanguage.allCases) { option in
                                Button {
                                    languageCode = option.rawValue
                                } label: {
                                    if option == language {
                                        Label(option.displayName, systemImage: "checkmark")
                                    } else {
                                        Text(option.displayName)
                                    }
                                }
                            }
                        } label: {
                            Label(language.displayName, systemImage: "globe")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                                .background(AppTheme.cardBackground, in: Capsule())
                                .overlay(Capsule().stroke(AppTheme.accent.opacity(0.28), lineWidth: 1))
                        }
                        .accessibilityLabel(language.text("license.language"))
                    }
                    .padding(.top, 12)

                    VStack(spacing: 12) {
                        Image("GameXLogo")
                            .resizable()
                            .scaledToFill()
                            .frame(width: 88, height: 88)
                            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 24, style: .continuous)
                                    .strokeBorder(AppTheme.accent.opacity(0.42), lineWidth: 1)
                            }
                            .shadow(color: AppTheme.neonGlow, radius: 20, y: 5)
                            .accessibilityLabel("FireSiX")

                        Text("FireSiX")
                            .font(.system(size: 32, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)

                        Text(language.text("license.subtitle"))
                            .font(.subheadline)
                            .foregroundStyle(AppTheme.mutedText)
                            .multilineTextAlignment(.center)
                    }
                    .padding(.top, 8)
                    .padding(.bottom, 4)

                    VStack(alignment: .leading, spacing: 16) {
                        Label(language.text("license.title"), systemImage: "lock.fill")
                            .font(.headline.weight(.bold))
                            .foregroundStyle(.white)

                        TextField("", text: $licenseKey, prompt: Text(language.text("license.placeholder")).foregroundColor(AppTheme.mutedText))
                            .textInputAutocapitalization(.characters)
                            .autocorrectionDisabled()
                            .font(.system(.body, design: .monospaced))
                            .foregroundStyle(.white)
                            .padding(16)
                            .background(AppTheme.pageBackground.opacity(0.72), in: RoundedRectangle(cornerRadius: 14))
                            .overlay {
                                RoundedRectangle(cornerRadius: 14)
                                    .strokeBorder(AppTheme.accent.opacity(0.28), lineWidth: 1)
                            }
                            .textFieldStyle(.plain)

                        if let message = localizedMessage {
                            Text(message)
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(Color.orange)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .frame(maxWidth: .infinity)
                                .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 12)
                                        .strokeBorder(Color.orange.opacity(0.28), lineWidth: 1)
                                }
                        }

                        Button {
                            Task {
                                if licenseKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                    await manager.retryValidation()
                                } else {
                                    await manager.activate(key: licenseKey)
                                }
                            }
                        } label: {
                            HStack(spacing: 9) {
                                if manager.isBusy { ProgressView().tint(AppTheme.pageBackground) }
                                Text(manager.isBusy ? language.text("license.checking") : language.text("license.activate"))
                                    .fontWeight(.bold)
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.bold))
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 17)
                            .background(
                                LinearGradient(
                                    colors: [AppTheme.accent, AppTheme.accent.opacity(0.82)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                in: RoundedRectangle(cornerRadius: 15, style: .continuous)
                            )
                            .foregroundStyle(AppTheme.pageBackground)
                        }
                        .disabled(manager.isBusy)
                        .opacity(manager.isBusy ? 0.72 : 1)

                        Text(language.text("license.network"))
                            .font(.caption)
                            .foregroundStyle(AppTheme.mutedText)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity)
                    }
                    .padding(20)
                    .background(AppTheme.cardBackground, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .strokeBorder(AppTheme.accent.opacity(0.24), lineWidth: 1)
                    }
                    .shadow(color: AppTheme.neonGlow.opacity(0.18), radius: 24, y: 8)

                    Label("Seguro · Rápido · Confiável", systemImage: "checkmark.shield.fill")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(AppTheme.mutedText)
                        .padding(.bottom, 20)
                }
                .padding(.horizontal, 22)
                .frame(maxWidth: 440)
                .frame(maxWidth: .infinity)
            }
        }
        .preferredColorScheme(.dark)
    }
}


private struct GameReminderSheet: View {
    let title: String
    let intro: String
    let steps: [(String, String)]
    let openTitle: String
    let laterTitle: String
    let onOpenGame: () -> Void
    let onLater: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Image(systemName: "gamecontroller.fill")
                    .font(.system(size: 25, weight: .semibold))
                    .foregroundStyle(AppTheme.accent)
                    .frame(width: 48, height: 48)
                    .background(AppTheme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                Text(title)
                    .font(.title2.weight(.bold))
                    .foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text(intro)
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.78))
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 14) {
                ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .top, spacing: 12) {
                        Text("\(index + 1)")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(AppTheme.accent)
                            .frame(width: 26, height: 26)
                            .background(AppTheme.accent.opacity(0.12), in: Circle())

                        VStack(alignment: .leading, spacing: 3) {
                            Text(step.0)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                            Text(step.1)
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.68))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            .padding(15)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AppTheme.pageBackground.opacity(0.72), in: RoundedRectangle(cornerRadius: 16, style: .continuous))

            Button(action: onOpenGame) {
                HStack(spacing: 10) {
                    Image(systemName: "gamecontroller.fill")
                    Text(openTitle)
                        .font(.headline)
                    Spacer()
                    Image(systemName: "arrow.up.right")
                        .font(.subheadline.weight(.bold))
                }
                .foregroundStyle(AppTheme.pageBackground)
                .padding(.horizontal, 18)
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity)
                .background(AppTheme.accent, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.plain)

            Button(action: onLater) {
                Text(laterTitle)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white.opacity(0.72))
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(22)
        .frame(maxWidth: 520, alignment: .leading)
        .background(AppTheme.cardBackground)
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
        .preferredColorScheme(.dark)
    }
}
