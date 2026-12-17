import Foundation

enum DevicePatchService {
    static func apply(
        project: PatchProject,
        requireAllTargets: Bool = false
    ) throws -> PatchTransactionReceipt {
        // Schema 9 packages must be applied as one complete transaction. Older
        // package versions retain the historical behavior of skipping targets
        // that are not installed on the device.
        let bundleIDs = requireAllTargets
            ? orderedTargetBundleIdentifiers(in: project)
            : orderedBundleIdentifiers(in: project)
        return try withResolvedContainers(
            bundleIDs: bundleIDs,
            skipUnavailable: !requireAllTargets
        ) { roots in
            var applicableProject = project
            if !requireAllTargets {
                applicableProject.bundleIdentifiers = project.bundleIdentifiers.filter { roots[$0] != nil }
                applicableProject.appGroups = project.appGroups.filter { roots["appGroup:" + $0] != nil }
                applicableProject.directories = project.directories.filter { directory in
                    roots[containerToken(bundleID: directory.bundleID, kind: directory.containerKind)] != nil
                }
                applicableProject.rules = project.rules.filter { rule in
                    roots[containerToken(bundleID: rule.bundleID, kind: rule.containerKind)] != nil
                }
            }
            guard !applicableProject.rules.isEmpty || !applicableProject.directories.isEmpty else {
                throw PatchPackageError.targetAppUnavailable(bundleIDs.first ?? "unknown")
            }
            return try PatchTransaction.apply(
                project: applicableProject,
                backupRoot: try PatchProjectLibrary.backupRootURL(),
                containerResolver: { bundleID in
                    guard let root = roots[bundleID] else {
                        throw PatchPackageError.targetAppUnavailable(bundleID)
                    }
                    return root
                }
            )
        }
    }

    static func loadSettingsPrefillValues(project: PatchProject) throws -> [String: PatchSettingValue] {
        guard let settings = project.settings else { return [:] }
        let fields = settings.fieldsByID
        let bundleIDs = orderedBundleIdentifiers(in: project)
        return try withResolvedContainers(bundleIDs: bundleIDs, skipUnavailable: true) { roots in
            var values: [String: PatchSettingValue] = [:]
            for rule in project.rules where rule.operation == .mergePlist {
                let token = containerToken(bundleID: rule.bundleID, kind: rule.containerKind)
                guard let root = roots[token] else { continue }
                let relativePath = try PatchPathValidator.canonicalRelativePath(rule.relativePath)
                let target = try PatchPathValidator.resolveContainedTargetURL(
                    relativePath: relativePath,
                    containerRoot: root
                )
                guard isSafeExistingFile(target, relativePath: relativePath, root: root),
                      let currentData = try? Data(contentsOf: target, options: [.mappedIfSafe]),
                      let current = try? PropertyListSerialization.propertyList(
                        from: currentData, options: [], format: nil
                      ) as? [String: Any],
                      let patch = try? PropertyListSerialization.propertyList(
                        from: rule.replacementData, options: [], format: nil
                      ) as? [String: Any] else {
                    continue
                }
                collectPrefillValues(
                    patch: patch,
                    current: current,
                    fields: fields,
                    into: &values
                )
            }
            return values
        }
    }

    private static func collectPrefillValues(
        patch: [String: Any],
        current: [String: Any],
        fields: [String: PatchSettingField],
        into values: inout [String: PatchSettingValue]
    ) {
        for (key, patchValue) in patch {
            if key.hasPrefix("%3105_MatchPrefix%") {
                let prefix = String(key.dropFirst("%3105_MatchPrefix%".count))
                guard !prefix.isEmpty else { continue }
                let matches = current.keys.filter {
                    let suffix = $0.dropFirst(prefix.count)
                    return $0.hasPrefix(prefix) && !suffix.contains("/")
                }
                guard matches.count == 1, let matchedKey = matches.first,
                      let placeholder = patchValue as? String,
                      placeholder.hasPrefix("{{"), placeholder.hasSuffix("}}") else {
                    continue
                }
                let fieldID = String(placeholder.dropFirst(2).dropLast(2))
                guard let field = fields[fieldID], field.type == "data",
                      field.encoding == "utf8", values[fieldID] == nil,
                      let data = current[matchedKey] as? Data,
                      let text = String(data: data, encoding: .utf8) else {
                    continue
                }
                values[fieldID] = .string(text)
            } else if let patchDictionary = patchValue as? [String: Any],
                      let currentDictionary = current[key] as? [String: Any] {
                collectPrefillValues(
                    patch: patchDictionary,
                    current: currentDictionary,
                    fields: fields,
                    into: &values
                )
            }
        }
    }

    private static func isSafeExistingFile(
        _ target: URL,
        relativePath: String,
        root: URL
    ) -> Bool {
        var cursor = root
        let components = relativePath.split(separator: "/").map(String.init)
        for (index, component) in components.enumerated() {
            cursor.appendPathComponent(component, isDirectory: index < components.count - 1)
            guard let attributes = try? cursor.resourceValues(
                forKeys: [.isSymbolicLinkKey, .isRegularFileKey, .isDirectoryKey]
            ), attributes.isSymbolicLink != true else { return false }
        }
        guard let attributes = try? target.resourceValues(
            forKeys: [.isSymbolicLinkKey, .isRegularFileKey]
        ) else { return false }
        return attributes.isSymbolicLink != true && attributes.isRegularFile == true
    }

    static func inspectRestore(receipt: PatchTransactionReceipt) throws -> PatchRestoreInspection {
        let bundleIDs = try PatchTransaction.requiredBundleIdentifiers(for: receipt)
        return try withResolvedContainers(bundleIDs: bundleIDs) { roots in
            try PatchTransaction.inspectRestore(
                receipt: receipt,
                containerResolver: { bundleID in
                    guard let root = roots[bundleID] else {
                        throw PatchPackageError.targetAppUnavailable(bundleID)
                    }
                    return root
                }
            )
        }
    }

    static func restore(
        receipt: PatchTransactionReceipt,
        allowChangedTargets: Bool = false
    ) throws {
        let bundleIDs = try PatchTransaction.requiredBundleIdentifiers(for: receipt)
        try withResolvedContainers(bundleIDs: bundleIDs) { roots in
            try PatchTransaction.restore(
                receipt: receipt,
                allowChangedTargets: allowChangedTargets,
                containerResolver: { bundleID in
                    guard let root = roots[bundleID] else {
                        throw PatchPackageError.targetAppUnavailable(bundleID)
                    }
                    return root
                }
            )
        }
    }

    static func resetToAppliedState(
        receipt: PatchTransactionReceipt,
        project: PatchProject
    ) throws {
        let bundleIDs = try PatchTransaction.requiredBundleIdentifiers(for: receipt)
        try withResolvedContainers(bundleIDs: bundleIDs) { roots in
            try PatchTransaction.resetToAppliedState(
                receipt: receipt,
                fallbackProject: project,
                containerResolver: { bundleID in
                    guard let root = roots[bundleID] else {
                        throw PatchPackageError.targetAppUnavailable(bundleID)
                    }
                    return root
                }
            )
        }
    }

    static func latestReceipt(projectID: UUID) -> PatchTransactionReceipt? {
        guard let backupRoot = try? PatchProjectLibrary.backupRootURL() else { return nil }
        return PatchTransaction.latestReceipt(projectID: projectID, backupRoot: backupRoot)
    }

    static func hasActiveReceipt(projectID: UUID) throws -> Bool {
        let backupRoot = try PatchProjectLibrary.backupRootURL()
        return try PatchTransaction.hasActiveReceipt(projectID: projectID, backupRoot: backupRoot)
    }

    private static func orderedTargetBundleIdentifiers(in project: PatchProject) -> [String] {
        // Strict Schema 9 application validates every declared target, even
        // when a target currently has no file rule or directory entry.
        var identifiers = project.bundleIdentifiers
        identifiers.append(contentsOf: project.appGroups.map { "appGroup:" + $0 })
        identifiers.append(contentsOf: project.directories.map { directory in
            containerToken(bundleID: directory.bundleID, kind: directory.containerKind)
        })
        identifiers.append(contentsOf: project.rules.map { rule in
            containerToken(bundleID: rule.bundleID, kind: rule.containerKind)
        })
        var seen = Set<String>()
        return identifiers.filter { seen.insert($0).inserted }
    }

    private static func orderedBundleIdentifiers(in project: PatchProject) -> [String] {
        var identifiers = project.bundleIdentifiers
        identifiers.append(contentsOf: project.appGroups.map { "appGroup:" + $0 })
        identifiers.append(contentsOf: project.directories.map { directory in
            directory.containerKind == .appGroup ? "appGroup:" + directory.bundleID : directory.bundleID
        })
        identifiers.append(contentsOf: project.rules.map { rule in
            rule.containerKind == .appGroup ? "appGroup:" + rule.bundleID : rule.bundleID
        })
        var seen = Set<String>()
        return identifiers.filter { seen.insert($0).inserted }
    }

    private static func containerToken(bundleID: String, kind: PatchContainerKind) -> String {
        kind == .appGroup ? "appGroup:" + bundleID : bundleID
    }

    private static func withResolvedContainers<T>(
        bundleIDs: [String],
        skipUnavailable: Bool = false,
        operation: ([String: URL]) throws -> T
    ) throws -> T {
        var roots: [String: URL] = [:]

        for identifier in bundleIDs {
            let resolvedPath: String
            if identifier.hasPrefix("appGroup:") {
                let groupIdentifier = String(identifier.dropFirst("appGroup:".count))
                guard let path = ContainerStore.resolveAppGroupContainerPath(
                    groupIdentifier: groupIdentifier
                ), ContainerStore.isAppGroupContainerPath(path) else {
                    if skipUnavailable {
                        log("patch: skipping unavailable App Group \(groupIdentifier)")
                        continue
                    }
                    throw PatchPackageError.targetAppUnavailable(groupIdentifier)
                }
                resolvedPath = path
            } else {
                guard let path = ContainerStore.resolveAppContainerPath(bundleID: identifier),
                      ContainerStore.isApplicationContainerPath(path) else {
                    if skipUnavailable {
                        log("patch: skipping unavailable application \(identifier)")
                        continue
                    }
                    throw PatchPackageError.targetAppUnavailable(identifier)
                }
                resolvedPath = path
            }
            roots[identifier] = PatchPathValidator.canonicalFileURL(
                URL(fileURLWithPath: resolvedPath, isDirectory: true)
            )
        }
        return try operation(roots)
    }
}
