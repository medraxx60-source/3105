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
    @StateObject private var licenseManager = LicenseManager()
    @AppStorage(AppLanguage.storageKey) private var languageCode = AppLanguage.english.rawValue
    @State private var showOnboarding = OnboardingStore.shouldShow()
    @State private var showAttribution = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init() {
        setupLogCapture()
        log("app: 3105 launching — iOS \(AppInfo.osVersion) (\(AppInfo.osBuild)) \(AppInfo.machineName)")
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
                            .environmentObject(appState)
                            .environmentObject(patchDraftCoordinator)
                            .environmentObject(fileOperationCoordinator)
                            .environmentObject(patchStore)
                            .environmentObject(repositoryStore)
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
                    .sheet(isPresented: $showAttribution) {
                        DisplayAttributionSheet()
                    }
                    .onAppear {
                        if !showOnboarding {
                            appState.detectSupport()
                        }
                    }
                    .onChange(of: scenePhase) { phase in
                        guard phase == .active, !showOnboarding else { return }
                        appState.detectSupport()
                    }
                    .onOpenURL { url in
                        patchDraftCoordinator.presentImport(url)
                    }
                } else {
                    LicenseActivationView(manager: licenseManager)
                }
            }
            .task {
                await licenseManager.checkOnLaunch()
            }
        }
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
            message = "Invalid license key. Check the code and try again."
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
                message = "The server returned an invalid response. Please try again."
                isLicensed = false
                return
            }

            let result = (try? JSONDecoder().decode(LicenseCheckResponse.self, from: data))
            if http.statusCode == 200, result?.status == "active" {
                if let returnedID = result?.license_id {
                    do {
                        try LicenseSecureStore.saveLicenseID(returnedID)
                    } catch {
                        isLicensed = false
                        message = "License could not be saved securely. Please try again."
                        return
                    }
                }
                isLicensed = true
                licenseExpiresAt = parseLicenseExpiry(result?.expires_at)
                message = nil
                return
            }

            isLicensed = false
            switch result?.status {
            case "blocked":
                message = "This license has been blocked. Contact support."
                try? LicenseSecureStore.deleteLicenseID()
            case "expired":
                message = "This license has expired."
                try? LicenseSecureStore.deleteLicenseID()
            case "device_mismatch":
                message = "This license is already linked to another device."
            case "invalid":
                message = "The license is invalid or cannot be used on this device."
                if action == "validate" {
                    try? LicenseSecureStore.deleteLicenseID()
                }
            default:
                message = "Could not validate the license (\(http.statusCode)). Please try again."
            }
        } catch {
            isLicensed = false
            message = "Could not connect to the license server. Check your internet connection and try again."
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
    @State private var licenseKey = ""

    var body: some View {
        ZStack {
            AppTheme.pageBackground.ignoresSafeArea()
            VStack(spacing: 20) {
                Spacer()
                Image(systemName: "key.horizontal.fill")
                    .font(.system(size: 44, weight: .semibold))
                    .foregroundStyle(AppTheme.accent)
                VStack(spacing: 8) {
                    Text("Activate 3105")
                        .font(.largeTitle.bold())
                    Text("Enter your license key to continue.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                TextField("3105-...", text: $licenseKey)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .font(.system(.body, design: .monospaced))
                    .padding(15)
                    .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
                    .textFieldStyle(.plain)
                if let message = manager.message {
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(.orange)
                        .multilineTextAlignment(.center)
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
                    HStack {
                        if manager.isBusy { ProgressView().tint(.black) }
                        Text(manager.isBusy ? "Checking..." : "Activate license")
                            .fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 15)
                    .background(AppTheme.accent, in: RoundedRectangle(cornerRadius: 12))
                    .foregroundStyle(.black)
                }
                .disabled(manager.isBusy)
                Text("An internet connection is required for activation and validation.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Spacer()
            }
            .padding(24)
            .frame(maxWidth: 440)
        }
        .preferredColorScheme(.dark)
    }
}
