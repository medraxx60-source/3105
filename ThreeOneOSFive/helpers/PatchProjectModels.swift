import Foundation

enum PatchRuleOperation: String, Codable, CaseIterable, Hashable {
    case replace
    case mergePlist
    case mergeJson
}

enum PatchContainerKind: String, Codable, CaseIterable, Hashable {
    case app
    case appGroup

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let rawValue = try container.decode(String.self)
        switch rawValue {
        case "app", "application":
            self = .app
        case "appGroup", "app_group", "app-group":
            self = .appGroup
        default:
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Unsupported patch container kind."
            )
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}


enum PatchSettingValue: Codable, Hashable {
    case string(String)
    case bool(Bool)
    case integer(Int)
    case double(Double)
    case date(Date)
    case data(Data)

    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        if let v = try? value.decode(Bool.self) { self = .bool(v); return }
        if let v = try? value.decode(Int.self) { self = .integer(v); return }
        if let v = try? value.decode(Double.self) { self = .double(v); return }
        if let v = try? value.decode(Date.self) { self = .date(v); return }
        if let v = try? value.decode(String.self) { self = .string(v); return }
        if let v = try? value.decode(Data.self) { self = .data(v); return }
        throw DecodingError.dataCorruptedError(in: value, debugDescription: "Unsupported setting value.")
    }

    func encode(to encoder: Encoder) throws {
        var value = encoder.singleValueContainer()
        switch self {
        case .string(let v): try value.encode(v)
        case .bool(let v): try value.encode(v)
        case .integer(let v): try value.encode(v)
        case .double(let v): try value.encode(v)
        case .date(let v): try value.encode(v)
        case .data(let v): try value.encode(v)
        }
    }

    var foundationValue: Any {
        switch self {
        case .string(let v): return v
        case .bool(let v): return v
        case .integer(let v): return v
        case .double(let v): return v
        case .date(let v): return v
        case .data(let v): return v
        }
    }

    var stringValue: String {
        switch self {
        case .string(let v): return v
        case .bool(let v): return v ? "true" : "false"
        case .integer(let v): return String(v)
        case .double(let v): return String(v)
        case .date(let v): return ISO8601DateFormatter().string(from: v)
        case .data(let v): return v.base64EncodedString()
        }
    }
}

struct PatchSettingOption: Codable, Hashable {
    let label: String
    let value: PatchSettingValue
}

struct PatchSettingField: Codable, Hashable, Identifiable {
    let id: String
    let label: String
    let type: String
    let defaultValue: PatchSettingValue?
    let encoding: String?
    let multiline: Bool?
    let canRemove: Bool?
    let options: [PatchSettingOption]?

    private enum CodingKeys: String, CodingKey {
        case id, label, type, encoding, multiline, canRemove, options
        case defaultValue = "default"
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        label = try values.decode(String.self, forKey: .label)
        type = try values.decode(String.self, forKey: .type)
        encoding = try values.decodeIfPresent(String.self, forKey: .encoding)
        multiline = try values.decodeIfPresent(Bool.self, forKey: .multiline)
        canRemove = try values.decodeIfPresent(Bool.self, forKey: .canRemove)
        options = try values.decodeIfPresent([PatchSettingOption].self, forKey: .options)
        if values.contains(.defaultValue) {
            switch type {
            case "string":
                defaultValue = .string(try values.decode(String.self, forKey: .defaultValue))
            case "boolean":
                defaultValue = .bool(try values.decode(Bool.self, forKey: .defaultValue))
            case "integer":
                defaultValue = .integer(try values.decode(Int.self, forKey: .defaultValue))
            case "double":
                defaultValue = .double(try values.decode(Double.self, forKey: .defaultValue))
            case "date":
                if let date = try? values.decode(Date.self, forKey: .defaultValue) {
                    defaultValue = .date(date)
                } else {
                    let raw = try values.decode(String.self, forKey: .defaultValue)
                    guard let date = ISO8601DateFormatter().date(from: raw) else {
                        throw PatchPackageError.invalidProject
                    }
                    defaultValue = .date(date)
                }
            case "data":
                if encoding == "utf8" {
                    defaultValue = .string(try values.decode(String.self, forKey: .defaultValue))
                } else if let data = try? values.decode(Data.self, forKey: .defaultValue) {
                    defaultValue = .data(data)
                } else {
                    defaultValue = .string(try values.decode(String.self, forKey: .defaultValue))
                }
            default:
                throw PatchPackageError.invalidProject
            }
        } else {
            defaultValue = nil
        }
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(id, forKey: .id)
        try values.encode(label, forKey: .label)
        try values.encode(type, forKey: .type)
        try values.encodeIfPresent(encoding, forKey: .encoding)
        try values.encodeIfPresent(multiline, forKey: .multiline)
        try values.encodeIfPresent(canRemove, forKey: .canRemove)
        try values.encodeIfPresent(options, forKey: .options)
        try values.encodeIfPresent(defaultValue, forKey: .defaultValue)
    }

    func resolvedDefault() throws -> Any {
        try resolvedValue(defaultValue)
    }

    func resolvedValue(_ selectedValue: PatchSettingValue?) throws -> Any {
        guard let defaultValue = selectedValue ?? self.defaultValue else { throw PatchPackageError.applyFailed }
        if type == "data" {
            switch defaultValue {
            case .data(let data): return data
            case .string(let string):
                if encoding == "utf8" { return Data(string.utf8) }
                guard let data = Data(base64Encoded: string) else {
                    throw PatchPackageError.applyFailed
                }
                return data
            default: throw PatchPackageError.applyFailed
            }
        }
        switch type {
        case "string": if case .string(let v) = defaultValue { return v }
        case "boolean": if case .bool(let v) = defaultValue { return v }
        case "integer": if case .integer(let v) = defaultValue { return v }
        case "double": if case .double(let v) = defaultValue { return v }
        case "date": if case .date(let v) = defaultValue { return v }
        default: break
        }
        throw PatchPackageError.applyFailed
    }
}

struct PatchSettings: Codable, Hashable {
    let schemaVersion: Int
    let fields: [PatchSettingField]
    // Runtime values are stored locally per package and are deliberately
    // excluded from the encrypted package manifest.
    var values: [String: PatchSettingValue] = [:]
    var removedFields: Set<String> = []

    private enum CodingKeys: String, CodingKey { case schemaVersion, fields }

    init(schemaVersion: Int, fields: [PatchSettingField]) {
        self.schemaVersion = schemaVersion
        self.fields = fields
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try values.decode(Int.self, forKey: .schemaVersion)
        fields = try values.decode([PatchSettingField].self, forKey: .fields)
        self.values = [:]
        removedFields = []
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(schemaVersion, forKey: .schemaVersion)
        try values.encode(fields, forKey: .fields)
    }

    var fieldsByID: [String: PatchSettingField] {
        Dictionary(fields.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    func resolvedValue(for field: PatchSettingField) throws -> Any {
        try field.resolvedValue(values[field.id])
    }

    func shouldRemove(_ fieldID: String) -> Bool {
        guard removedFields.contains(fieldID),
              fieldsByID[fieldID]?.canRemove == true else { return false }
        return true
    }

    func validate() throws {
        guard schemaVersion == 1, fields.count <= 128 else {
            throw PatchPackageError.invalidProject
        }
        var ids = Set<String>()
        for field in fields {
            guard field.id.range(of: "^[A-Za-z0-9_.-]{1,128}$", options: .regularExpression) != nil,
                  ids.insert(field.id).inserted,
                  !field.label.isEmpty, field.label.utf8.count <= 256,
                  ["string", "boolean", "integer", "double", "date", "data"].contains(field.type),
                  field.options == nil || field.options!.count <= 128,
                  field.encoding == nil || ["utf8", "base64"].contains(field.encoding!) else {
                throw PatchPackageError.invalidProject
            }
            if field.defaultValue != nil { _ = try field.resolvedDefault() }
            if values[field.id] != nil { _ = try field.resolvedValue(values[field.id]) }
            for option in field.options ?? [] {
                guard !option.label.isEmpty, option.label.utf8.count <= 256 else {
                    throw PatchPackageError.invalidProject
                }
                _ = try field.resolvedValue(option.value)
            }
        }
        guard values.keys.allSatisfy({ ids.contains($0) }),
              removedFields.allSatisfy({ fieldsByID[$0]?.canRemove == true }) else {
            throw PatchPackageError.invalidProject
        }
    }
}

struct PatchRule: Codable, Identifiable, Hashable {
    var id: UUID
    var bundleID: String
    var relativePath: String
    var replacementFilename: String
    var replacementData: Data
    var operation: PatchRuleOperation
    var containerKind: PatchContainerKind

    init(
        id: UUID = UUID(),
        bundleID: String,
        relativePath: String,
        replacementFilename: String,
        replacementData: Data,
        operation: PatchRuleOperation = .replace,
        containerKind: PatchContainerKind = .app
    ) {
        self.id = id
        self.bundleID = bundleID
        self.relativePath = relativePath
        self.replacementFilename = replacementFilename
        self.replacementData = replacementData
        self.operation = operation
        self.containerKind = containerKind
    }

    private enum CodingKeys: String, CodingKey {
        case id, bundleID, relativePath, replacementFilename, replacementData
        case bytes, operation, containerKind
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        if let uuid = try? values.decode(UUID.self, forKey: .id) {
            id = uuid
        } else if let raw = try? values.decode(String.self, forKey: .id),
                  let uuid = UUID(uuidString: raw) {
            id = uuid
        } else {
            throw DecodingError.dataCorruptedError(
                forKey: .id, in: values, debugDescription: "Invalid patch rule UUID."
            )
        }
        bundleID = try values.decode(String.self, forKey: .bundleID)
        relativePath = try values.decode(String.self, forKey: .relativePath)
        replacementFilename = try values.decodeIfPresent(
            String.self, forKey: .replacementFilename
        ) ?? URL(fileURLWithPath: relativePath).lastPathComponent
        if let data = try? values.decode(Data.self, forKey: .replacementData) {
            replacementData = data
        } else {
            replacementData = try values.decode(Data.self, forKey: .bytes)
        }
        if let declaredOperation = try values.decodeIfPresent(
            PatchRuleOperation.self, forKey: .operation
        ) {
            operation = declaredOperation
        } else if replacementFilename.hasPrefix("%3105_Overwrite%") {
            switch (relativePath as NSString).pathExtension.lowercased() {
            case "plist": operation = .mergePlist
            case "json": operation = .mergeJson
            default: operation = .replace
            }
            replacementFilename = String(replacementFilename.dropFirst("%3105_Overwrite%".count))
        } else {
            operation = .replace
        }
        containerKind = try values.decodeIfPresent(
            PatchContainerKind.self, forKey: .containerKind
        ) ?? .app
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(id, forKey: .id)
        try values.encode(bundleID, forKey: .bundleID)
        try values.encode(relativePath, forKey: .relativePath)
        try values.encode(replacementFilename, forKey: .replacementFilename)
        try values.encode(replacementData, forKey: .replacementData)
        // Keep legacy schema 1–3 output byte-compatible in shape.
        if operation != .replace {
            try values.encode(operation, forKey: .operation)
        }
        if containerKind != .app {
            try values.encode(containerKind, forKey: .containerKind)
        }
    }

    /// A zero-byte file is a valid replacement; the filename records that the
    /// user explicitly supplied a payload for this path-only draft rule.
    var hasReplacement: Bool {
        !replacementFilename.isEmpty
    }
}

struct PatchDirectory: Codable, Identifiable, Hashable {
    var id: UUID
    var bundleID: String
    var relativePath: String
    var containerKind: PatchContainerKind

    init(
        id: UUID = UUID(),
        bundleID: String,
        relativePath: String,
        containerKind: PatchContainerKind = .app
    ) {
        self.id = id
        self.bundleID = bundleID
        self.relativePath = relativePath
        self.containerKind = containerKind
    }

    private enum CodingKeys: String, CodingKey { case id, bundleID, relativePath, containerKind }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        bundleID = try values.decode(String.self, forKey: .bundleID)
        relativePath = try values.decode(String.self, forKey: .relativePath)
        containerKind = try values.decodeIfPresent(PatchContainerKind.self, forKey: .containerKind) ?? .app
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(id, forKey: .id)
        try values.encode(bundleID, forKey: .bundleID)
        try values.encode(relativePath, forKey: .relativePath)
        if containerKind != .app { try values.encode(containerKind, forKey: .containerKind) }
    }
}

struct PatchProject: Codable, Identifiable, Hashable {
    var id: UUID
    var name: String
    var author: String
    var isPrivate: Bool
    var createdAt: Date
    var updatedAt: Date
    var bundleIdentifiers: [String]
    var appGroups: [String]
    var systemAppGroupIdentifiers: [String]
    var directories: [PatchDirectory]
    var rules: [PatchRule]
    var settings: PatchSettings?

    init(
        id: UUID = UUID(),
        name: String,
        author: String = "",
        isPrivate: Bool = false,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        bundleIdentifiers: [String] = [],
        appGroups: [String] = [],
        systemAppGroupIdentifiers: [String] = [],
        directories: [PatchDirectory] = [],
        rules: [PatchRule],
        settings: PatchSettings? = nil
    ) {
        self.id = id
        self.name = name
        self.author = author
        self.isPrivate = isPrivate
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.bundleIdentifiers = bundleIdentifiers
        self.appGroups = appGroups
        self.systemAppGroupIdentifiers = systemAppGroupIdentifiers
        self.directories = directories
        self.rules = rules
        self.settings = settings
    }

    var allBundleIdentifiers: [String] {
        var seen = Set<String>()
        return (bundleIdentifiers + appGroups + directories.map(\.bundleID) + rules.map(\.bundleID))
            .filter { seen.insert($0).inserted }
    }

    var allContainerTokens: [String] {
        let declared = bundleIdentifiers
            + appGroups.map { "appGroup:" + $0 }
            + directories.map { $0.containerKind == .appGroup ? "appGroup:" + $0.bundleID : $0.bundleID }
            + rules.map { $0.containerKind == .appGroup ? "appGroup:" + $0.bundleID : $0.bundleID }
        var seen = Set<String>()
        return declared.filter { seen.insert($0).inserted }
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case author
        case isPrivate
        case createdAt
        case updatedAt
        case bundleIdentifiers
        case appGroups
        case appGroupIdentifiers
        case systemAppGroupIdentifiers
        case directories
        case rules
        case settings
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        author = try container.decodeIfPresent(String.self, forKey: .author) ?? ""
        isPrivate = try container.decodeIfPresent(Bool.self, forKey: .isPrivate) ?? false
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)
        bundleIdentifiers = try container.decodeIfPresent(
            [String].self,
            forKey: .bundleIdentifiers
        ) ?? []
        let legacyAppGroups = try container.decodeIfPresent(
            [String].self, forKey: .appGroups
        ) ?? []
        let schema9AppGroups = try container.decodeIfPresent(
            [String].self, forKey: .appGroupIdentifiers
        ) ?? []
        appGroups = (legacyAppGroups + schema9AppGroups).reduce(into: [String]()) { result, groupID in
            if !result.contains(groupID) { result.append(groupID) }
        }
        systemAppGroupIdentifiers = try container.decodeIfPresent(
            [String].self, forKey: .systemAppGroupIdentifiers
        ) ?? []
        let decodedDirectories = try container.decodeIfPresent(
            [PatchDirectory].self,
            forKey: .directories
        ) ?? []
        // Capture the initialized local catalog; do not capture self.appGroups
        // from closures while this Decodable initializer is still running.
        let appGroupSet = Set(appGroups)
        // Some schema 9 packages identify directory mappings through the
        // project.appGroups catalog rather than repeating containerKind.
        directories = decodedDirectories.map { directory in
            var normalized = directory
            if appGroupSet.contains(directory.bundleID) {
                normalized.containerKind = .appGroup
            }
            return normalized
        }
        let decodedRules = try container.decode([PatchRule].self, forKey: .rules)
        // Schema 9 App Group membership is also declared by project.appGroups.
        // Infer the container when a rule omits the redundant containerKind.
        rules = decodedRules.map { rule in
            var normalized = rule
            if appGroupSet.contains(rule.bundleID) {
                normalized.containerKind = .appGroup
            }
            return normalized
        }
        if container.contains(.settings) {
            if let decoded = try? container.decode(PatchSettings.self, forKey: .settings) {
                settings = decoded
            } else if let declaredSettings = try? container.decode([String].self, forKey: .settings) {
                // The verified schema 9 manifest represents this catalog as [String].
                // Empty is supported; non-empty entries need their own resolver.
                guard declaredSettings.isEmpty else {
                    throw PatchPackageError.unsupportedVersion
                }
                settings = nil
            } else {
                throw PatchPackageError.invalidProject
            }
        } else {
            settings = nil
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(author, forKey: .author)
        try container.encode(isPrivate, forKey: .isPrivate)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(updatedAt, forKey: .updatedAt)
        try container.encode(bundleIdentifiers, forKey: .bundleIdentifiers)
        if !appGroups.isEmpty { try container.encode(appGroups, forKey: .appGroups) }
        if !systemAppGroupIdentifiers.isEmpty {
            try container.encode(systemAppGroupIdentifiers, forKey: .systemAppGroupIdentifiers)
        }
        try container.encode(directories, forKey: .directories)
        try container.encode(rules, forKey: .rules)
        try container.encodeIfPresent(settings, forKey: .settings)
    }
}

enum PatchProjectAccessPolicy {
    static func canInspectContents(
        project: PatchProject,
        isAuthorCopy: Bool
    ) -> Bool {
        !project.isPrivate || isAuthorCopy
    }

    static func shouldMaterializeWorkspace(
        project: PatchProject,
        isAuthorCopy: Bool
    ) -> Bool {
        canInspectContents(project: project, isAuthorCopy: isAuthorCopy)
    }
}

struct PatchPackageSummary: Equatable, Identifiable {
    var id: UUID { packageID }
    let packageID: UUID
    let schemaVersion: Int
    let isPasswordProtected: Bool
    let keyFingerprint: Data
}

struct PatchPackageOrigin: Codable, Equatable, Hashable {
    let repositoryName: String
    let repositoryURL: URL
    let packageIdentifier: String
}

struct EncodedPatchPackage {
    let data: Data
    let contentKey: Data
}

struct DecodedPatchPackage {
    let project: PatchProject
    let contentKey: Data
}

enum PatchPackageError: Error, Equatable {
    case unsupportedFormat
    case unsupportedVersion
    case invalidPasswordOrCorruptedPackage
    case invalidBundleIdentifier
    case unsafeTargetPath
    case sizeLimitExceeded
    case duplicateTarget
    case invalidProject
    case keychainFailed
    case targetAppUnavailable(String)
    case symbolicLinkUnsupported
    case targetOccupied(String)
    case projectAlreadyApplied
    case restoreTargetsChanged([String])
    case activePatchCannotBeDeleted
    case privatePatchRequiresPassword
    case privateOperationFailed
    case applyFailed
    case restoreFailed
    case resetFailed
    case invalidImportLink
    case remoteImportFailed
}

extension PatchPackageError: LocalizedError {
    var localizationKey: String {
        switch self {
        case .unsupportedFormat: return "patch.error.unsupported_format"
        case .unsupportedVersion: return "patch.error.unsupported_version"
        case .invalidPasswordOrCorruptedPackage: return "patch.error.password_or_corrupt"
        case .invalidBundleIdentifier: return "patch.error.invalid_bundle"
        case .unsafeTargetPath: return "patch.error.unsafe_path"
        case .sizeLimitExceeded: return "patch.error.size_limit"
        case .duplicateTarget: return "patch.error.duplicate_target"
        case .invalidProject: return "patch.error.invalid_project"
        case .keychainFailed: return "patch.error.keychain"
        case .targetAppUnavailable: return "patch.error.app_unavailable"
        case .targetOccupied: return "patch.error.target_occupied"
        case .projectAlreadyApplied: return "patch.error.already_applied"
        case .restoreTargetsChanged: return "patch.error.restore_targets_changed"
        case .activePatchCannotBeDeleted: return "patch.error.active_delete"
        case .symbolicLinkUnsupported: return "patch.error.symlink"
        case .privatePatchRequiresPassword: return "patch.error.private_password"
        case .privateOperationFailed: return "patch.error.private_operation"
        case .applyFailed: return "patch.error.apply"
        case .restoreFailed: return "patch.error.restore"
        case .resetFailed: return "patch.error.reset"
        case .invalidImportLink: return "patch.error.invalid_import_link"
        case .remoteImportFailed: return "patch.error.remote_import"
        }
    }

    var errorDescription: String? {
        let message = String(localized: String.LocalizationValue(localizationKey))
        if let localizationArgument {
            return String(format: message, localizationArgument)
        }
        return message
    }

    var localizationArgument: String? {
        switch self {
        case .targetAppUnavailable(let bundleID), .targetOccupied(let bundleID):
            return bundleID
        case .restoreTargetsChanged(let paths):
            return paths.joined(separator: "\n")
        default:
            return nil
        }
    }
}

enum PatchPackageLimits {
    static let maximumPathBytes = 4_096
    static let maximumAuthorBytes = 160
    static let maximumPasswordBytes = 1_024
    static let minimumKDFIterations = 100_000
    static let defaultKDFIterations = 250_000
    static let maximumKDFIterations = 1_000_000
    static let maximumStructuredDataBytes = 16 * 1_024 * 1_024
    static let maximumStructuredDepth = 64
    static let maximumStructuredNodes = 100_000
}

enum PatchPathValidator {
    private static let applicationRoot = "/private/var/mobile/Containers/Data/Application"

    static func canonicalBundleIdentifier(_ rawValue: String) throws -> String {
        let value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty,
              value.utf8.count <= 255,
              UUID(uuidString: value) == nil,
              !value.contains("/"),
              !value.contains("\\"),
              !value.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
        else {
            throw PatchPackageError.invalidBundleIdentifier
        }

        let components = value.split(separator: ".", omittingEmptySubsequences: false)
        guard components.count >= 2 else {
            throw PatchPackageError.invalidBundleIdentifier
        }

        for component in components {
            guard !component.isEmpty,
                  component.unicodeScalars.allSatisfy({ scalar in
                      let value = scalar.value
                      return (48...57).contains(value)
                          || (65...90).contains(value)
                          || (97...122).contains(value)
                          || value == 45
                  }),
                  component.first != "-",
                  component.last != "-"
            else {
                throw PatchPackageError.invalidBundleIdentifier
            }
        }
        return value
    }

    static func canonicalRelativePath(_ rawValue: String) throws -> String {
        let value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty,
              value.utf8.count <= PatchPackageLimits.maximumPathBytes,
              !value.hasPrefix("/"),
              !value.contains("\\"),
              !value.contains("//"),
              !value.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
        else {
            throw PatchPackageError.unsafeTargetPath
        }

        let components = value.split(separator: "/", omittingEmptySubsequences: false)
        guard components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
            throw PatchPackageError.unsafeTargetPath
        }
        return components.joined(separator: "/")
    }

    static func resolveTargetURL(
        bundleID: String,
        relativePath: String,
        containerRoot: URL
    ) throws -> URL {
        _ = try canonicalBundleIdentifier(bundleID)
        let path = try canonicalRelativePath(relativePath)
        let root = canonicalFileURL(containerRoot)

        guard root.deletingLastPathComponent().path == applicationRoot,
              UUID(uuidString: root.lastPathComponent) != nil
        else {
            throw PatchPackageError.unsafeTargetPath
        }

        return try resolveContainedTargetURL(relativePath: path, containerRoot: root)
    }

    static func resolveContainedTargetURL(relativePath: String, containerRoot: URL) throws -> URL {
        let path = try canonicalRelativePath(relativePath)
        let root = canonicalFileURL(containerRoot)
        let target = root.appendingPathComponent(path, isDirectory: false).standardizedFileURL
        guard target.path.hasPrefix(root.path + "/") else {
            throw PatchPackageError.unsafeTargetPath
        }
        return target
    }

    static func canonicalFileURL(_ url: URL) -> URL {
        var path = url.standardizedFileURL.path
        if path == "/var" || path.hasPrefix("/var/") {
            path = "/private" + path
        }
        return URL(fileURLWithPath: path, isDirectory: url.hasDirectoryPath).standardizedFileURL
    }
}


/// Produces the exact bytes that will be written to a target file.
/// Merge operations deliberately fail when the target does not already exist.
enum PatchOperationProcessor {
    static func makeAppliedData(
        operation: PatchRuleOperation,
        currentData: Data?,
        replacementData: Data,
        settings: PatchSettings? = nil
    ) throws -> Data {
        switch operation {
        case .replace:
            return replacementData
        case .mergePlist:
            guard let currentData,
                  currentData.count <= PatchPackageLimits.maximumStructuredDataBytes,
                  replacementData.count <= PatchPackageLimits.maximumStructuredDataBytes else {
                throw PatchPackageError.applyFailed
            }
            let current = try PropertyListSerialization.propertyList(
                from: currentData, options: [], format: nil
            )
            let patch = try PropertyListSerialization.propertyList(
                from: replacementData, options: [], format: nil
            )
            guard current is [String: Any], patch is [String: Any] else {
                throw PatchPackageError.applyFailed
            }
            try validateStructuredValue(current)
            try validateStructuredValue(patch)
            try settings?.validate()
            let merged = try merge(current: current, patch: patch, settings: settings)
            try validateStructuredValue(merged)
            guard PropertyListSerialization.propertyList(merged, isValidFor: .binary) else {
                throw PatchPackageError.applyFailed
            }
            let output = try PropertyListSerialization.data(
                fromPropertyList: merged, format: .xml, options: 0
            )
            guard output.count <= PatchPackageLimits.maximumStructuredDataBytes else {
                throw PatchPackageError.applyFailed
            }
            return output
        case .mergeJson:
            guard let currentData,
                  currentData.count <= PatchPackageLimits.maximumStructuredDataBytes,
                  replacementData.count <= PatchPackageLimits.maximumStructuredDataBytes else {
                throw PatchPackageError.applyFailed
            }
            let current = try JSONSerialization.jsonObject(with: currentData, options: [.fragmentsAllowed])
            let patch = try JSONSerialization.jsonObject(with: replacementData, options: [.fragmentsAllowed])
            guard current is [String: Any], patch is [String: Any] else { throw PatchPackageError.applyFailed }
            try validateStructuredValue(current)
            try validateStructuredValue(patch)
            try settings?.validate()
            let merged = try merge(current: current, patch: patch, settings: settings, jsonMode: true)
            try validateStructuredValue(merged)
            let output = try JSONSerialization.data(
                withJSONObject: merged,
                options: [.sortedKeys, .fragmentsAllowed]
            )
            guard output.count <= PatchPackageLimits.maximumStructuredDataBytes else {
                throw PatchPackageError.applyFailed
            }
            return output
        }
    }

    private static func merge(current: Any, patch: Any, settings: PatchSettings?, jsonMode: Bool = false) throws -> Any {
        guard let currentDictionary = current as? [String: Any],
              let patchDictionary = patch as? [String: Any] else {
            return try resolve(value: patch, settings: settings, jsonMode: jsonMode)
        }
        var result = currentDictionary
        var overwrite = false
        for (key, value) in patchDictionary where key == "%3105_Overwrite%" {
            guard let flag = value as? Bool else { throw PatchPackageError.applyFailed }
            overwrite = flag
        }
        if overwrite { result.removeAll(keepingCapacity: true) }

        for (key, rawValue) in patchDictionary where key != "%3105_Overwrite%" {
            if key.hasPrefix("%3105_MatchPrefix%") {
                let prefix = String(key.dropFirst("%3105_MatchPrefix%".count))
                guard !prefix.isEmpty else { throw PatchPackageError.applyFailed }
                let matches = currentDictionary.keys.filter {
                    let suffix = $0.dropFirst(prefix.count)
                    return $0.hasPrefix(prefix) && !suffix.contains("/")
                }
                guard matches.count == 1, let matchedKey = matches.first else {
                    throw PatchPackageError.applyFailed
                }
                if let identifier = wholePlaceholderIdentifier(rawValue), settings?.shouldRemove(identifier) == true {
                    result.removeValue(forKey: matchedKey)
                    continue
                }
                if let identifier = wholePlaceholderIdentifier(rawValue),
                   let field = settings?.fieldsByID[identifier],
                   field.type == "data", field.encoding == "utf8" {
                    guard let currentData = currentDictionary[matchedKey] as? Data,
                          String(data: currentData, encoding: .utf8) != nil else {
                        throw PatchPackageError.applyFailed
                    }
                }
                if let patchDictionary = rawValue as? [String: Any] {
                    let currentValue = result[matchedKey] as? [String: Any] ?? [:]
                    result[matchedKey] = try merge(current: currentValue, patch: patchDictionary, settings: settings, jsonMode: jsonMode)
                } else {
                    let value = try resolve(value: rawValue, settings: settings, jsonMode: jsonMode)
                    if let string = value as? String, string == "%3105_Remove%" {
                        result.removeValue(forKey: matchedKey)
                    } else {
                        result[matchedKey] = value
                    }
                }
                continue
            }

            if let directive = rawValue as? String, directive == "%3105_Remove%" {
                result.removeValue(forKey: key)
                continue
            }
            if let identifier = wholePlaceholderIdentifier(rawValue), settings?.shouldRemove(identifier) == true {
                result.removeValue(forKey: key)
                continue
            }
            if let patchDictionary = rawValue as? [String: Any] {
                let currentValue = result[key] as? [String: Any] ?? [:]
                result[key] = try merge(current: currentValue, patch: patchDictionary, settings: settings, jsonMode: jsonMode)
                continue
            }
            let value = try resolve(value: rawValue, settings: settings, jsonMode: jsonMode)
            if let currentValue = result[key] {
                result[key] = try merge(current: currentValue, patch: value, settings: settings, jsonMode: jsonMode)
            } else {
                result[key] = value
            }
        }
        return result
    }

    private static func validateStructuredValue(
        _ value: Any,
        depth: Int = 0,
        nodeCount: inout Int
    ) throws {
        guard depth <= PatchPackageLimits.maximumStructuredDepth else {
            throw PatchPackageError.applyFailed
        }
        nodeCount += 1
        guard nodeCount <= PatchPackageLimits.maximumStructuredNodes else {
            throw PatchPackageError.applyFailed
        }
        if let dictionary = value as? [String: Any] {
            for (key, nested) in dictionary {
                nodeCount += 1
                guard key.utf8.count <= 65_536,
                      nodeCount <= PatchPackageLimits.maximumStructuredNodes else {
                    throw PatchPackageError.applyFailed
                }
                try validateStructuredValue(
                    nested,
                    depth: depth + 1,
                    nodeCount: &nodeCount
                )
            }
        } else if let array = value as? [Any] {
            for nested in array {
                try validateStructuredValue(
                    nested,
                    depth: depth + 1,
                    nodeCount: &nodeCount
                )
            }
        } else if let string = value as? String {
            guard string.utf8.count <= PatchPackageLimits.maximumStructuredDataBytes else {
                throw PatchPackageError.applyFailed
            }
        } else if let data = value as? Data {
            guard data.count <= PatchPackageLimits.maximumStructuredDataBytes else {
                throw PatchPackageError.applyFailed
            }
        }
    }

    private static func validateStructuredValue(_ value: Any) throws {
        var nodeCount = 0
        try validateStructuredValue(value, depth: 0, nodeCount: &nodeCount)
    }

    private static func wholePlaceholderIdentifier(_ value: Any) -> String? {
        guard let string = value as? String,
              string.hasPrefix("{{"), string.hasSuffix("}}"),
              string.count > 4,
              !string.dropFirst(2).dropLast(2).contains("{{"),
              !string.dropFirst(2).dropLast(2).contains("}}") else { return nil }
        return String(string.dropFirst(2).dropLast(2))
    }

    private static func resolve(value: Any, settings: PatchSettings?, jsonMode: Bool) throws -> Any {
        if let array = value as? [Any] {
            return try array.map { try resolve(value: $0, settings: settings, jsonMode: jsonMode) }
        }
        if let dictionary = value as? [String: Any] {
            var resolved: [String: Any] = [:]
            for (key, nested) in dictionary {
                resolved[key] = try resolve(value: nested, settings: settings, jsonMode: jsonMode)
            }
            return resolved
        }
        guard let string = value as? String else { return value }
        guard let settings else {
            if string.contains("{{") { throw PatchPackageError.applyFailed }
            return value
        }
        let fields = settings.fieldsByID
        if string.hasPrefix("{{"), string.hasSuffix("}}"),
           string.count > 4, !string.dropFirst(2).dropLast(2).contains("{{") {
            let identifier = String(string.dropFirst(2).dropLast(2))
            guard let field = fields[identifier] else { throw PatchPackageError.applyFailed }
            if settings.shouldRemove(identifier) { throw PatchPackageError.applyFailed }
            let resolved = try settings.resolvedValue(for: field)
            if jsonMode {
                if let data = resolved as? Data {
                    if field.encoding == "utf8" {
                        guard let text = String(data: data, encoding: .utf8) else { throw PatchPackageError.applyFailed }
                        return text
                    }
                    return data.base64EncodedString()
                }
                if let date = resolved as? Date { return ISO8601DateFormatter().string(from: date) }
            }
            return resolved
        }
        guard string.contains("{{") else { return value }
        var output = string
        let pattern = try NSRegularExpression(pattern: #"\{\{([A-Za-z0-9_.-]+)\}\}"#)
        let range = NSRange(output.startIndex..<output.endIndex, in: output)
        let matches = pattern.matches(in: output, range: range)
        guard !matches.isEmpty else { throw PatchPackageError.applyFailed }
        for match in matches.reversed() {
            guard let fullRange = Range(match.range, in: output),
                  let idRange = Range(match.range(at: 1), in: output),
                  let field = fields[String(output[idRange])] else {
                throw PatchPackageError.applyFailed
            }
            if settings.shouldRemove(String(output[idRange])) { throw PatchPackageError.applyFailed }
            let resolved = try settings.resolvedValue(for: field)
            let replacement: String
            switch field.type {
            case "string":
                guard let value = resolved as? String else { throw PatchPackageError.applyFailed }
                replacement = value
            case "boolean":
                guard let value = settings.values[field.id] ?? field.defaultValue,
                      case .bool(let selected) = value else { throw PatchPackageError.applyFailed }
                replacement = selected ? "true" : "false"
            case "integer":
                guard let value = settings.values[field.id] ?? field.defaultValue,
                      case .integer(let selected) = value else { throw PatchPackageError.applyFailed }
                replacement = String(selected)
            case "double":
                guard let value = settings.values[field.id] ?? field.defaultValue,
                      case .double(let selected) = value else { throw PatchPackageError.applyFailed }
                replacement = String(selected)
            case "date":
                guard let value = resolved as? Date else { throw PatchPackageError.applyFailed }
                replacement = ISO8601DateFormatter().string(from: value)
            case "data":
                guard let value = resolved as? Data else { throw PatchPackageError.applyFailed }
                if field.encoding == "utf8" {
                    guard let text = String(data: value, encoding: .utf8) else { throw PatchPackageError.applyFailed }
                    replacement = text
                } else {
                    replacement = value.base64EncodedString()
                }
            default:
                throw PatchPackageError.applyFailed
            }
            output.replaceSubrange(fullRange, with: replacement)
        }
        guard !output.contains("{{") && !output.contains("}}") else { throw PatchPackageError.applyFailed }
        return output
    }
}
