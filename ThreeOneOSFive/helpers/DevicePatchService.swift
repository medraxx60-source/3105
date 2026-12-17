import Foundation

enum DevicePatchService {
    static func apply(project: PatchProject) throws -> PatchTransactionReceipt {
        let bundleIDs = orderedBundleIdentifiers(in: project)
        return try withResolvedContainers(bundleIDs: bundleIDs, skipUnavailable: true) { roots in
            var applicableProject = project
            applicableProject.bundleIdentifiers = project.bundleIdentifiers.filter { roots[$0] != nil }
            applicableProject.appGroups = project.appGroups.filter { roots["appGroup:" + $0] != nil }
            applicableProject.directories = project.directories.filter { directory in
                roots[containerToken(bundleID: directory.bundleID, kind: directory.containerKind)] != nil
            }
            applicableProject.rules = project.rules.filter { rule in
                roots[containerToken(bundleID: rule.bundleID, kind: rule.containerKind)] != nil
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
