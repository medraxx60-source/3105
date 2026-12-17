import Foundation

enum PatchWorkspaceService {
    private struct Manifest: Codable {
        let schemaVersion: Int
        let projectID: UUID
        var displayName: String
    }

    private static let manifestFilename = ".3105-project.plist"
    private static let manifestSchemaVersion = 1

    static func documentsRootURL(fileManager: FileManager = .default) throws -> URL {
        try fileManager.url(
            for: .documentDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
    }

    static func patchesRootURL(fileManager: FileManager = .default) throws -> URL {
        let documents = try documentsRootURL(fileManager: fileManager)
        let root = documents.appendingPathComponent("Patches", isDirectory: true)
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    static func createWorkspace(
        for project: PatchProject,
        patchesRoot: URL? = nil,
        fileManager: FileManager = .default
    ) throws -> URL {
        try PatchPackageCodec.validate(project)
        let root = try patchesRoot ?? patchesRootURL(fileManager: fileManager)
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        if let existing = workspaceURL(
            projectID: project.id,
            patchesRoot: root,
            fileManager: fileManager
        ) {
            return existing
        }

        let destination = uniqueWorkspaceURL(named: project.name, in: root, fileManager: fileManager)
        let staging = root.appendingPathComponent(".3105-workspace-\\(UUID().uuidString)", isDirectory: true)
        defer { try? fileManager.removeItem(at: staging) }

        do {
            try fileManager.createDirectory(at: staging, withIntermediateDirectories: false)
            let applicationRoot = staging.appendingPathComponent("Application", isDirectory: true)
            let appGroupRoot = staging.appendingPathComponent("AppGroup", isDirectory: true)
            try fileManager.createDirectory(at: applicationRoot, withIntermediateDirectories: true)
            try fileManager.createDirectory(at: appGroupRoot, withIntermediateDirectories: true)

            let appIDs = Set(project.bundleIdentifiers
                + project.directories.filter { $0.containerKind == .app }.map(\\.bundleID)
                + project.rules.filter { $0.containerKind == .app }.map(\\.bundleID))
            for bundleID in appIDs.sorted() {
                let canonical = try PatchPathValidator.canonicalBundleIdentifier(bundleID)
                guard canonical == bundleID else { throw PatchPackageError.invalidProject }
                try fileManager.createDirectory(
                    at: applicationRoot.appendingPathComponent(bundleID, isDirectory: true),
                    withIntermediateDirectories: true
                )
            }
            let groupIDs = Set(project.appGroups
                + project.directories.filter { $0.containerKind == .appGroup }.map(\\.bundleID)
                + project.rules.filter { $0.containerKind == .appGroup }.map(\\.bundleID))
            for groupID in groupIDs.sorted() {
                let canonical = try PatchPathValidator.canonicalBundleIdentifier(groupID)
                guard canonical == groupID, groupID.hasPrefix("group.") else {
                    throw PatchPackageError.invalidProject
                }
                try fileManager.createDirectory(
                    at: appGroupRoot.appendingPathComponent(groupID, isDirectory: true),
                    withIntermediateDirectories: true
                )
            }

            for directory in project.directories {
                let target = try workspaceTarget(
                    bundleID: directory.bundleID,
                    relativePath: directory.relativePath,
                    containerKind: directory.containerKind,
                    workspaceRoot: staging,
                    isDirectory: true
                )
                try fileManager.createDirectory(at: target, withIntermediateDirectories: true)
            }
            for rule in project.rules {
                let target = try workspaceTarget(
                    bundleID: rule.bundleID,
                    relativePath: workspaceRelativePath(for: rule),
                    containerKind: rule.containerKind,
                    workspaceRoot: staging,
                    isDirectory: false
                )
                try fileManager.createDirectory(
                    at: target.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                guard !fileManager.fileExists(atPath: target.path) else {
                    throw PatchPackageError.duplicateTarget
                }
                try rule.replacementData.write(to: target, options: [.atomic, .completeFileProtection])
            }

            let settings = project.settings ?? PatchSettings(schemaVersion: 1, fields: [])
            let settingsEncoder = JSONEncoder()
            settingsEncoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            settingsEncoder.dateEncodingStrategy = .iso8601
            let settingsData = try settingsEncoder.encode(settings)
            try settingsData.write(
                to: staging.appendingPathComponent("settings.json"),
                options: [.atomic, .completeFileProtection]
            )

            try writeManifest(
                Manifest(schemaVersion: manifestSchemaVersion, projectID: project.id, displayName: project.name),
                workspaceURL: staging
            )
            try fileManager.moveItem(at: staging, to: destination)
            return destination
        } catch let error as PatchPackageError {
            throw error
        } catch {
            throw PatchPackageError.invalidProject
        }
    }

    static func ensureWorkspace(
        for project: PatchProject,
        patchesRoot: URL? = nil,
        fileManager: FileManager = .default
    ) throws -> URL {
        let root = try patchesRoot ?? patchesRootURL(fileManager: fileManager)
        if let existing = workspaceURL(
            projectID: project.id,
            patchesRoot: root,
            fileManager: fileManager
        ) {
            return existing
        }
        return try createWorkspace(for: project, patchesRoot: root, fileManager: fileManager)
    }

    static func replaceWorkspace(
        with project: PatchProject,
        patchesRoot: URL? = nil,
        fileManager: FileManager = .default
    ) throws -> URL {
        let root = try patchesRoot ?? patchesRootURL(fileManager: fileManager)
        let existing = workspaceURL(
            projectID: project.id,
            patchesRoot: root,
            fileManager: fileManager
        )
        let displaced = root.appendingPathComponent(
            ".3105-displaced-workspace-\(UUID().uuidString)",
            isDirectory: true
        )

        if let existing {
            try fileManager.moveItem(at: existing, to: displaced)
        }
        do {
            let replacement = try createWorkspace(
                for: project,
                patchesRoot: root,
                fileManager: fileManager
            )
            if fileManager.fileExists(atPath: displaced.path) {
                try fileManager.removeItem(at: displaced)
            }
            return replacement
        } catch {
            if let replacement = workspaceURL(
                projectID: project.id,
                patchesRoot: root,
                fileManager: fileManager
            ) {
                try? fileManager.removeItem(at: replacement)
            }
            if let existing, fileManager.fileExists(atPath: displaced.path) {
                try? fileManager.moveItem(at: displaced, to: existing)
            }
            throw error
        }
    }

    static func workspaceURL(
        projectID: UUID,
        patchesRoot: URL? = nil,
        fileManager: FileManager = .default
    ) -> URL? {
        guard let root = try? patchesRoot ?? patchesRootURL(fileManager: fileManager),
              let candidates = try? fileManager.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                options: [.skipsHiddenFiles]
              ) else { return nil }

        for candidate in candidates {
            guard let values = try? candidate.resourceValues(
                forKeys: [.isDirectoryKey, .isSymbolicLinkKey]
            ), values.isDirectory == true, values.isSymbolicLink != true,
                  let manifest = try? readManifest(workspaceURL: candidate),
                  manifest.schemaVersion == manifestSchemaVersion,
                  manifest.projectID == projectID else { continue }
            return candidate
        }
        return nil
    }

    static func snapshot(
        baseProject: PatchProject,
        workspaceURL: URL,
        fileManager: FileManager = .default
    ) throws -> PatchProject {
        let root = workspaceURL.standardizedFileURL
        let rootValues = try root.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard rootValues.isDirectory == true, rootValues.isSymbolicLink != true else {
            throw PatchPackageError.invalidProject
        }
        let manifest = try readManifest(workspaceURL: root)
        guard manifest.schemaVersion == manifestSchemaVersion,
              manifest.projectID == baseProject.id else {
            throw PatchPackageError.invalidProject
        }

        let oldRuleIDs = Dictionary(uniqueKeysWithValues: baseProject.rules.map {
            (targetKey(bundleID: $0.bundleID, kind: $0.containerKind, relativePath: $0.relativePath), $0)
        })
        let oldDirectoryIDs = Dictionary(uniqueKeysWithValues: baseProject.directories.map {
            (targetKey(bundleID: $0.bundleID, kind: $0.containerKind, relativePath: $0.relativePath), $0.id)
        })

        let settingsURL = root.appendingPathComponent("settings.json")
        let settings: PatchSettings?
        if fileManager.fileExists(atPath: settingsURL.path) {
            let settingsValues = try settingsURL.resourceValues(
                forKeys: [.isRegularFileKey, .isSymbolicLinkKey]
            )
            guard settingsValues.isRegularFile == true, settingsValues.isSymbolicLink != true else {
                throw PatchPackageError.invalidProject
            }
            let data = try Data(contentsOf: settingsURL, options: .mappedIfSafe)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            settings = try decoder.decode(PatchSettings.self, from: data)
        } else {
            settings = baseProject.settings
        }

        let topLevel = try fileManager.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey],
            options: []
        ).filter {
            $0.lastPathComponent != manifestFilename &&
            $0.lastPathComponent != "settings.json"
        }

        var containerRoots: [(bundleID: String, kind: PatchContainerKind, url: URL)] = []
        for entry in topLevel.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let values = try entry.resourceValues(
                forKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey]
            )
            guard values.isSymbolicLink != true else { throw PatchPackageError.symbolicLinkUnsupported }
            guard values.isDirectory == true else { throw PatchPackageError.invalidProject }

            if entry.lastPathComponent == "Application" || entry.lastPathComponent == "AppGroup" {
                let kind: PatchContainerKind = entry.lastPathComponent == "AppGroup" ? .appGroup : .app
                let children = try fileManager.contentsOfDirectory(
                    at: entry,
                    includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                    options: []
                )
                for child in children {
                    let childValues = try child.resourceValues(
                        forKeys: [.isDirectoryKey, .isSymbolicLinkKey]
                    )
                    guard childValues.isDirectory == true, childValues.isSymbolicLink != true else {
                        throw PatchPackageError.invalidProject
                    }
                    let identifier = try PatchPathValidator.canonicalBundleIdentifier(child.lastPathComponent)
                    guard identifier == child.lastPathComponent,
                          kind != .appGroup || identifier.hasPrefix("group.") else {
                        throw PatchPackageError.invalidProject
                    }
                    containerRoots.append((identifier, kind, child))
                }
            } else {
                // Read pre-schema-9 workspaces that stored identifier folders at the root.
                let identifier = try PatchPathValidator.canonicalBundleIdentifier(entry.lastPathComponent)
                let kind: PatchContainerKind = identifier.hasPrefix("group.") ? .appGroup : .app
                containerRoots.append((identifier, kind, entry))
            }
        }

        var discoveredBundles: [String] = []
        var discoveredAppGroups: [String] = []
        var directories: [PatchDirectory] = []
        var rules: [PatchRule] = []

        for container in containerRoots.sorted(by: {
            targetKey(bundleID: $0.bundleID, kind: $0.kind, relativePath: "")
                < targetKey(bundleID: $1.bundleID, kind: $1.kind, relativePath: "")
        }) {
            if container.kind == .appGroup {
                discoveredAppGroups.append(container.bundleID)
            } else {
                discoveredBundles.append(container.bundleID)
            }

            var enumerationFailed = false
            guard let enumerator = fileManager.enumerator(
                at: container.url,
                includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey],
                options: [],
                errorHandler: { _, _ in enumerationFailed = true; return false }
            ) else {
                throw PatchPackageError.invalidProject
            }

            while let item = enumerator.nextObject() as? URL {
                let itemValues = try item.resourceValues(
                    forKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey]
                )
                if itemValues.isSymbolicLink == true {
                    if itemValues.isDirectory == true { enumerator.skipDescendants() }
                    throw PatchPackageError.symbolicLinkUnsupported
                }
                let workspacePath = try relativePath(for: item, bundleRoot: container.url)
                let hasMergePrefix = itemValues.isRegularFile == true &&
                    item.lastPathComponent.hasPrefix("%3105_Overwrite%")
                let relativePath: String
                if hasMergePrefix {
                    let strippedName = String(item.lastPathComponent.dropFirst("%3105_Overwrite%".count))
                    guard !strippedName.isEmpty else { throw PatchPackageError.invalidProject }
                    relativePath = try PatchPathValidator.canonicalRelativePath(
                        (workspacePath as NSString).deletingLastPathComponent == "." ?
                            strippedName :
                            ((workspacePath as NSString).deletingLastPathComponent as NSString)
                                .appendingPathComponent(strippedName)
                    )
                } else {
                    relativePath = workspacePath
                }
                let key = targetKey(
                    bundleID: container.bundleID,
                    kind: container.kind,
                    relativePath: relativePath
                )

                if itemValues.isDirectory == true {
                    directories.append(PatchDirectory(
                        id: oldDirectoryIDs[key] ?? UUID(),
                        bundleID: container.bundleID,
                        relativePath: relativePath,
                        containerKind: container.kind
                    ))
                } else if itemValues.isRegularFile == true {
                    let oldRule = oldRuleIDs[key]
                    let operation: PatchRuleOperation
                    if hasMergePrefix {
                        switch (relativePath as NSString).pathExtension.lowercased() {
                        case "plist": operation = .mergePlist
                        case "json": operation = .mergeJson
                        default: operation = oldRule?.operation ?? .replace
                        }
                    } else {
                        operation = .replace
                    }
                    let replacementFilename = (relativePath as NSString).lastPathComponent
                    rules.append(PatchRule(
                        id: oldRule?.id ?? UUID(),
                        bundleID: container.bundleID,
                        relativePath: relativePath,
                        replacementFilename: replacementFilename,
                        replacementData: try Data(contentsOf: item, options: .mappedIfSafe),
                        operation: operation,
                        containerKind: container.kind
                    ))
                } else {
                    throw PatchPackageError.invalidProject
                }
            }
            guard !enumerationFailed else { throw PatchPackageError.invalidProject }
        }

        let project = PatchProject(
            id: baseProject.id,
            name: manifest.displayName,
            author: baseProject.author,
            isPrivate: baseProject.isPrivate,
            createdAt: baseProject.createdAt,
            updatedAt: Date(),
            bundleIdentifiers: discoveredBundles,
            appGroups: discoveredAppGroups,
            directories: directories.sorted {
                targetKey(bundleID: $0.bundleID, kind: $0.containerKind, relativePath: $0.relativePath)
                    < targetKey(bundleID: $1.bundleID, kind: $1.containerKind, relativePath: $1.relativePath)
            },
            rules: rules.sorted {
                targetKey(bundleID: $0.bundleID, kind: $0.containerKind, relativePath: $0.relativePath)
                    < targetKey(bundleID: $1.bundleID, kind: $1.containerKind, relativePath: $1.relativePath)
            },
            settings: settings
        )
        try PatchPackageCodec.validate(project)
        try project.settings?.validate()
        return project
    }

    static func deleteWorkspace(
        projectID: UUID,
        fileManager: FileManager = .default
    ) throws {
        let root = try patchesRootURL(fileManager: fileManager).standardizedFileURL
        let rootValues = try root.resourceValues(
            forKeys: [.isDirectoryKey, .isSymbolicLinkKey]
        )
        guard rootValues.isDirectory == true, rootValues.isSymbolicLink != true else {
            throw PatchPackageError.invalidProject
        }
        let candidates = try fileManager.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        )
        for candidate in candidates {
            let values = try candidate.resourceValues(
                forKeys: [.isDirectoryKey, .isSymbolicLinkKey]
            )
            guard values.isDirectory == true, values.isSymbolicLink != true else { continue }
            let manifestURL = candidate.appendingPathComponent(manifestFilename)
            guard fileManager.fileExists(atPath: manifestURL.path) else { continue }
            let manifestValues = try manifestURL.resourceValues(
                forKeys: [.isRegularFileKey, .isSymbolicLinkKey]
            )
            guard manifestValues.isRegularFile == true,
                  manifestValues.isSymbolicLink != true else {
                throw PatchPackageError.invalidProject
            }
            let manifest = try readManifest(workspaceURL: candidate)
            guard manifest.schemaVersion == manifestSchemaVersion,
                  manifest.projectID == projectID else { continue }
            try fileManager.removeItem(at: candidate)
            guard !fileManager.fileExists(atPath: candidate.path) else {
                throw PatchPackageError.invalidProject
            }
        }
    }

    private static func workspaceTarget(
        bundleID: String,
        relativePath: String,
        containerKind: PatchContainerKind,
        workspaceRoot: URL,
        isDirectory: Bool
    ) throws -> URL {
        let bundle = try PatchPathValidator.canonicalBundleIdentifier(bundleID)
        let path = try PatchPathValidator.canonicalRelativePath(relativePath)
        if containerKind == .appGroup && !bundle.hasPrefix("group.") {
            throw PatchPackageError.invalidBundleIdentifier
        }
        let folder = containerKind == .appGroup ? "AppGroup" : "Application"
        let bundleRoot = workspaceRoot
            .appendingPathComponent(folder, isDirectory: true)
            .appendingPathComponent(bundle, isDirectory: true)
        let target = bundleRoot.appendingPathComponent(path, isDirectory: isDirectory).standardizedFileURL
        guard target.path.hasPrefix(bundleRoot.path + "/") else {
            throw PatchPackageError.unsafeTargetPath
        }
        return target
    }

    private static func workspaceRelativePath(for rule: PatchRule) -> String {
        guard rule.operation == .mergePlist || rule.operation == .mergeJson else {
            return rule.relativePath
        }
        let parent = (rule.relativePath as NSString).deletingLastPathComponent
        let filename = (rule.relativePath as NSString).lastPathComponent
        let prefixed = "%3105_Overwrite%" + filename
        return parent == "." ? prefixed : (parent as NSString).appendingPathComponent(prefixed)
    }

    private static func relativePath(for item: URL, bundleRoot: URL) throws -> String {
        let rootPath = bundleRoot.standardizedFileURL.path
        let itemPath = item.standardizedFileURL.path
        guard itemPath.hasPrefix(rootPath + "/") else {
            throw PatchPackageError.unsafeTargetPath
        }
        return try PatchPathValidator.canonicalRelativePath(
            String(itemPath.dropFirst(rootPath.count + 1))
        )
    }

    private static func targetKey(
        bundleID: String,
        kind: PatchContainerKind,
        relativePath: String
    ) -> String {
        kind.rawValue + "\0" + bundleID + "\0" + relativePath
    }

    private static func uniqueWorkspaceURL(
        named rawName: String,
        in root: URL,
        fileManager: FileManager
    ) -> URL {
        let base = sanitizedName(rawName)
        var candidate = root.appendingPathComponent(base, isDirectory: true)
        var suffix = 2
        while fileManager.fileExists(atPath: candidate.path) {
            candidate = root.appendingPathComponent("\(base) \(suffix)", isDirectory: true)
            suffix += 1
        }
        return candidate
    }

    private static func sanitizedName(_ rawName: String) -> String {
        let forbidden = CharacterSet(charactersIn: "/:\0").union(.controlCharacters)
        let scalars = rawName.unicodeScalars.map { forbidden.contains($0) ? "-" : String($0) }
        let result = scalars.joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .prefix(80)
        return result.isEmpty ? "Patch" : String(result)
    }

    private static func writeManifest(_ manifest: Manifest, workspaceURL: URL) throws {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let data = try encoder.encode(manifest)
        try data.write(
            to: workspaceURL.appendingPathComponent(manifestFilename),
            options: [.atomic, .completeFileProtection]
        )
    }

    private static func readManifest(workspaceURL: URL) throws -> Manifest {
        let data = try Data(
            contentsOf: workspaceURL.appendingPathComponent(manifestFilename),
            options: .mappedIfSafe
        )
        return try PropertyListDecoder().decode(Manifest.self, from: data)
    }
}
