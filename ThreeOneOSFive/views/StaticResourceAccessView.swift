import CryptoKit
import Security
import SwiftUI

private struct StaticResourceItem: Identifiable {
    let id: String
    let url: URL
    let relativePath: String
    let byteCount: Int64
}

private enum StaticResourcePasswordStore {
    private static let service = "com.apple.mobile.MobileHouseArrest.static-resources"
    private static let account = "bundle-resource-password"

    static var hasPassword: Bool {
        readHash() != nil
    }

    static func setPassword(_ password: String) -> Bool {
        let hash = Data(SHA256.hash(data: Data(password.utf8)))
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: hash,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecSuccess { return true }
        guard status == errSecItemNotFound else { return false }
        var item = query
        attributes.forEach { item[$0.key] = $0.value }
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    static func matches(_ password: String) -> Bool {
        guard let storedHash = readHash() else { return false }
        let candidateHash = Data(SHA256.hash(data: Data(password.utf8)))
        return storedHash == candidateHash
    }

    private static func readHash() -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else {
            return nil
        }
        return result as? Data
    }
}

private enum StaticResourceCatalog {
    static func items() -> [StaticResourceItem] {
        guard let root = Bundle.main.url(
            forResource: "StaticResources",
            withExtension: nil
        ) else {
            return []
        }

        let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey]
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        let rootPath = root.path.hasSuffix("/") ? root.path : root.path + "/"
        var result: [StaticResourceItem] = []

        for case let url as URL in enumerator {
            guard let values = try? url.resourceValues(forKeys: Set(keys)),
                  values.isDirectory != true else { continue }
            let relativePath = url.path.hasPrefix(rootPath)
                ? String(url.path.dropFirst(rootPath.count))
                : url.lastPathComponent
            result.append(
                StaticResourceItem(
                    id: relativePath,
                    url: url,
                    relativePath: relativePath,
                    byteCount: Int64(values.fileSize ?? 0)
                )
            )
        }
        return result.sorted { $0.relativePath.localizedCaseInsensitiveCompare($1.relativePath) == .orderedAscending }
    }
}

struct StaticResourceAccessView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var confirmation = ""
    @State private var isUnlocked = false
    @State private var isSettingPassword = false
    @State private var errorMessage: String?
    @State private var resources: [StaticResourceItem] = []

    var body: some View {
        NavigationStack {
            Group {
                if isUnlocked {
                    resourceList
                } else {
                    passwordGate
                }
            }
            .navigationTitle("Bundle resources")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
        .onAppear {
            isSettingPassword = !StaticResourcePasswordStore.hasPassword
        }
    }

    private var passwordGate: some View {
        Form {
            Section {
                Image(systemName: isSettingPassword ? "lock.badge.plus" : "lock.fill")
                    .font(.system(size: 42))
                    .foregroundStyle(AppTheme.accent)
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
            }

            Section(isSettingPassword ? "Create access password" : "Enter access password") {
                SecureField("Password", text: $password)
                    .textContentType(isSettingPassword ? .newPassword : .password)
                if isSettingPassword {
                    SecureField("Confirm password", text: $confirmation)
                        .textContentType(.newPassword)
                }
            }

            if let errorMessage {
                Section {
                    Text(errorMessage)
                        .foregroundStyle(.red)
                }
            }

            Section {
                Button(isSettingPassword ? "Save password and open" : "Unlock") {
                    unlock()
                }
                .disabled(password.count < 4 || (isSettingPassword && password != confirmation))
            } footer: {
                Text("The password is stored in the device Keychain. The resource list stays locked until it is verified.")
            }
        }
        .scrollContentBackground(.hidden)
        .background(AppTheme.pageBackground)
    }

    private var resourceList: some View {
        List {
            if resources.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "shippingbox")
                        .font(.system(size: 36, weight: .light))
                        .foregroundStyle(AppTheme.accent)
                    Text("No bundled resources")
                        .font(.headline)
                    Text("The StaticResources folder contains no files.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 48)
                .listRowSeparator(.hidden)
            } else {
                Section("Files included in the app bundle") {
                    ForEach(resources) { resource in
                        HStack(spacing: 12) {
                            AppRowIcon(systemName: "doc.text.fill", tint: AppTheme.silver)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(resource.relativePath)
                                    .font(.body.weight(.semibold))
                                Text(ByteCountFormatter.string(fromByteCount: resource.byteCount, countStyle: .file))
                                    .font(.caption)
                                    .foregroundStyle(AppTheme.mutedText)
                            }
                            Spacer()
                            ShareLink(item: resource.url) {
                                Image(systemName: "square.and.arrow.up")
                            }
                            .accessibilityLabel("Share (resource.relativePath)")
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(AppTheme.pageBackground)
        .onAppear { resources = StaticResourceCatalog.items() }
    }

    private func unlock() {
        errorMessage = nil
        if isSettingPassword {
            guard StaticResourcePasswordStore.setPassword(password) else {
                errorMessage = "The password could not be stored in the Keychain."
                return
            }
        } else if !StaticResourcePasswordStore.matches(password) {
            errorMessage = "Incorrect password."
            return
        }
        resources = StaticResourceCatalog.items()
        isUnlocked = true
    }
}
