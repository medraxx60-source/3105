import Foundation

// Core integration tests run sequentially to keep filesystem transaction fixtures isolated.
import XCTest
@testable import FireSiXCore

final class Schema9DirectiveTests: XCTestCase {
    private func plist(_ value: [String: Any]) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0)
    }

    private func decodedPlist(_ data: Data) throws -> [String: Any] {
        try XCTUnwrap(PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any])
    }

    private func settings(_ json: String) throws -> PatchSettings {
        try JSONDecoder().decode(PatchSettings.self, from: Data(json.utf8))
    }

    func testMatchPrefixAllowsExactKeyWithEmptySuffix() throws {
        let current = try plist(["token_": "old", "untouched": "keep"])
        let patch = try plist(["%3105_MatchPrefix%token_": "{{replacement}}"])
        let fields = try settings(#"{"schemaVersion":1,"fields":[{"id":"replacement","label":"Replacement","type":"string","default":"new"}]}"#)
        let result = try PatchOperationProcessor.makeAppliedData(
            operation: .mergePlist, currentData: current, replacementData: patch, settings: fields
        )
        let output = try decodedPlist(result)
        XCTAssertEqual(output["token_"] as? String, "new")
        XCTAssertEqual(output["untouched"] as? String, "keep")
    }

    func testMatchPrefixRejectsAmbiguousMatchesWithoutProducingOutput() throws {
        let current = try plist(["token_a": "one", "token_b": "two"])
        let patch = try plist(["%3105_MatchPrefix%token_": "replacement"])
        XCTAssertThrowsError(try PatchOperationProcessor.makeAppliedData(
            operation: .mergePlist, currentData: current, replacementData: patch
        ))
    }

    func testOverwriteClearsDictionaryBeforeAddingPatchFields() throws {
        let current = try plist(["oldA": "a", "oldB": "b"])
        let patch = try plist(["%3105_Overwrite%": true, "new": "value"])
        let result = try PatchOperationProcessor.makeAppliedData(
            operation: .mergePlist, currentData: current, replacementData: patch
        )
        let output = try decodedPlist(result)
        XCTAssertEqual(output.count, 1)
        XCTAssertEqual(output["new"] as? String, "value")
    }

    func testRemoveDirectiveRespectsCanRemoveSetting() throws {
        let current = try plist(["removeMe": "old", "keep": "yes"])
        let patch = try plist(["removeMe": "{{optionalField}}"])
        var fields = try settings(#"{"schemaVersion":1,"fields":[{"id":"optionalField","label":"Optional","type":"string","default":"x","canRemove":true}]}"#)
        fields.removedFields.insert("optionalField")
        let result = try PatchOperationProcessor.makeAppliedData(
            operation: .mergePlist, currentData: current, replacementData: patch, settings: fields
        )
        let output = try decodedPlist(result)
        XCTAssertNil(output["removeMe"])
        XCTAssertEqual(output["keep"] as? String, "yes")
    }

    func testTypedDoubleDateAndDataPlaceholdersPreserveTypes() throws {
        let dateString = "2026-12-17T00:00:00Z"
        let date = try XCTUnwrap(ISO8601DateFormatter().date(from: dateString))
        let current = try plist([:])
        let patch = try plist([
            "ratio": "{{ratio}}",
            "scheduled": "{{scheduled}}",
            "binary": "{{binary}}",
            "utf8Data": "{{utf8Data}}"
        ])
        let fields = try settings(#"{"schemaVersion":1,"fields":[{"id":"ratio","label":"Ratio","type":"double","default":2.5},{"id":"scheduled","label":"Scheduled","type":"date","default":"2026-12-17T00:00:00Z"},{"id":"binary","label":"Binary","type":"data","encoding":"base64","default":"aGVsbG8="},{"id":"utf8Data","label":"UTF8 data","type":"data","encoding":"utf8","default":"hello"}]}"#)
        let result = try PatchOperationProcessor.makeAppliedData(
            operation: .mergePlist, currentData: current, replacementData: patch, settings: fields
        )
        let output = try decodedPlist(result)
        XCTAssertEqual(output["ratio"] as? Double, 2.5)
        XCTAssertEqual(output["scheduled"] as? Date, date)
        XCTAssertEqual(output["binary"] as? Data, Data("hello".utf8))
        XCTAssertEqual(output["utf8Data"] as? Data, Data("hello".utf8))
    }

    func testSettingsRejectOptionsWithMismatchedFieldTypes() throws {
        let fields = try settings(#"{"schemaVersion":1,"fields":[{"id":"count","label":"Count","type":"integer","default":1,"options":[{"label":"Invalid","value":"not-an-integer"}]}]}"#)
        XCTAssertThrowsError(try fields.validate())
    }

    func testSettingsAcceptOptionsWithMatchingFieldTypes() throws {
        let fields = try settings(#"{"schemaVersion":1,"fields":[{"id":"count","label":"Count","type":"integer","default":1,"options":[{"label":"One","value":1},{"label":"Two","value":2}]}]}"#)
        XCTAssertNoThrow(try fields.validate())
    }

    func testTypedWholePlaceholdersPreserveBooleanAndIntegerTypes() throws {
        let current = try plist([:])
        let patch = try plist(["enabled": "{{enabled}}", "count": "{{count}}"])
        let fields = try settings(#"{"schemaVersion":1,"fields":[{"id":"enabled","label":"Enabled","type":"boolean","default":true},{"id":"count","label":"Count","type":"integer","default":7}]}"#)
        let result = try PatchOperationProcessor.makeAppliedData(
            operation: .mergePlist, currentData: current, replacementData: patch, settings: fields
        )
        let output = try decodedPlist(result)
        XCTAssertTrue(output["enabled"] as? Bool == true)
        XCTAssertEqual(output["count"] as? Int, 7)
    }
}

final class Schema9ProjectDecodeTests: XCTestCase {
    private func decodeProject(settings: String) throws -> PatchProject {
        let json = """
        {
          "id": "D505A5DD-80E8-4FF5-A178-A8692F14FE0F",
          "name": "Schema 9 decoder",
          "createdAt": "2026-12-17T00:00:00Z",
          "updatedAt": "2026-12-17T00:00:00Z",
          "bundleIdentifiers": [],
          "appGroupIdentifiers": ["group.example.shared"],
          "directories": [{
            "id": "11111111-2222-3333-4444-555555555555",
            "bundleID": "group.example.shared",
            "relativePath": "Library/Preferences"
          }],
          "rules": [],
          "settings": \(settings)
        }
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(PatchProject.self, from: Data(json.utf8))
    }

    func testSchema9EmptySettingsCatalogAndAppGroupInferenceDecode() throws {
        let project = try decodeProject(settings: "[]")
        XCTAssertEqual(project.appGroups, ["group.example.shared"])
        XCTAssertEqual(project.directories.first?.containerKind, .appGroup)
        XCTAssertNil(project.settings)
    }

    func testSchema9NonEmptyUnmappedSettingsCatalogIsRejected() throws {
        XCTAssertThrowsError(try decodeProject(settings: #"[{"id":"legacy-setting"}]"#)) { error in
            guard case PatchPackageError.unsupportedVersion = error else {
                return XCTFail("Expected unsupportedVersion, got: \\(error)")
            }
        }
    }

    func testStrictTargetListIncludesDeclaredContainersWithoutRules() throws {
        let project = try decodeProject(settings: "[]")
        let complete = PatchProject(
            name: project.name,
            bundleIdentifiers: ["com.example.game"],
            appGroups: project.appGroups,
            directories: project.directories,
            rules: []
        )
        XCTAssertEqual(
            complete.allContainerTokens,
            ["com.example.game", "appGroup:group.example.shared"]
        )
    }
}

final class PatchTransactionSafetyTests: XCTestCase {
    private func temporaryRoots() throws -> (base: URL, app: URL, groups: URL, backups: URL) {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("firesix-tests-\(UUID().uuidString)", isDirectory: true)
        let app = base.appendingPathComponent("Application", isDirectory: true)
        let groups = base.appendingPathComponent("AppGroup", isDirectory: true)
        let backups = base.appendingPathComponent("Backups", isDirectory: true)
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: groups, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true)
        return (base, app, groups, backups)
    }

    private func rule(_ bundle: String, _ path: String, _ text: String, kind: PatchContainerKind = .app) -> PatchRule {
        PatchRule(
            bundleID: bundle,
            relativePath: path,
            replacementFilename: URL(fileURLWithPath: path).lastPathComponent,
            replacementData: Data(text.utf8),
            operation: .replace,
            containerKind: kind
        )
    }

    func testWorkspaceKeepsApplicationAndAppGroupSeparate() throws {
        let roots = try temporaryRoots()
        defer { try? FileManager.default.removeItem(at: roots.base) }
        let patchesRoot = roots.base.appendingPathComponent("Patches", isDirectory: true)
        let settings = try JSONDecoder().decode(
            PatchSettings.self,
            from: Data(#"{"schemaVersion":1,"fields":[{"id":"mode","label":"Mode","type":"string","default":"high","options":[{"label":"High","value":"high"},{"label":"Low","value":"low"}]}]}"#.utf8)
        )
        let project = PatchProject(
            name: "Workspace containers",
            bundleIdentifiers: ["com.example.game"],
            appGroups: ["group.example.shared"],
            rules: [
                rule("com.example.game", "prefs/app.txt", "app-data"),
                rule("group.example.shared", "prefs/group.txt", "group-data", kind: .appGroup)
            ],
            settings: settings
        )
        let workspace = try PatchWorkspaceService.createWorkspace(
            for: project, patchesRoot: patchesRoot
        )
        let appFile = workspace
            .appendingPathComponent("Application/com.example.game/prefs/app.txt")
        let groupFile = workspace
            .appendingPathComponent("AppGroup/group.example.shared/prefs/group.txt")
        XCTAssertEqual(try String(contentsOf: appFile, encoding: .utf8), "app-data")
        XCTAssertEqual(try String(contentsOf: groupFile, encoding: .utf8), "group-data")
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: workspace.appendingPathComponent("settings.json").path
        ))

        let snapshot = try PatchWorkspaceService.snapshot(
            baseProject: project, workspaceURL: workspace
        )
        XCTAssertEqual(snapshot.rules.count, 2)
        XCTAssertEqual(snapshot.settings, settings)
        XCTAssertEqual(snapshot.settings?.fields.first?.id, "mode")
        XCTAssertEqual(
            snapshot.rules.first(where: { $0.bundleID == "com.example.game" })?.containerKind,
            .app
        )
        XCTAssertEqual(
            snapshot.rules.first(where: { $0.bundleID == "group.example.shared" })?.containerKind,
            .appGroup
        )
    }

    func testApplyAndRestoreReturnsOriginalFile() throws {
        let roots = try temporaryRoots()
        defer { try? FileManager.default.removeItem(at: roots.base) }
        let target = roots.app.appendingPathComponent("prefs/config.txt")
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("original".utf8).write(to: target)
        let project = PatchProject(name: "Transaction test", rules: [rule("com.example.game", "prefs/config.txt", "patched")])
        let receipt = try PatchTransaction.apply(
            project: project, backupRoot: roots.backups,
            containerResolver: { token in
                guard token == "com.example.game" else { throw PatchPackageError.targetAppUnavailable(token) }
                return roots.app
            }
        )
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "patched")
        XCTAssertTrue(try PatchTransaction.inspectRestore(receipt: receipt, containerResolver: { _ in roots.app }).changedTargets.isEmpty)
        try PatchTransaction.restore(receipt: receipt, containerResolver: { _ in roots.app })
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "original")
    }

    func testApplyFailureRollsBackEarlierWrites() throws {
        let roots = try temporaryRoots()
        defer { try? FileManager.default.removeItem(at: roots.base) }
        let first = roots.app.appendingPathComponent("prefs/first.txt")
        let second = roots.app.appendingPathComponent("prefs/second.txt")
        try FileManager.default.createDirectory(at: first.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("first-original".utf8).write(to: first)
        try Data("second-original".utf8).write(to: second)
        let project = PatchProject(name: "Rollback test", rules: [
            rule("com.example.game", "prefs/first.txt", "first-patched"),
            rule("com.example.game", "prefs/second.txt", "second-patched")
        ])
        XCTAssertThrowsError(try PatchTransaction.apply(
            project: project, backupRoot: roots.backups,
            containerResolver: { _ in roots.app },
            beforeWrite: { index in
                if index == 1 { throw PatchPackageError.applyFailed }
            }
        ))
        XCTAssertEqual(try String(contentsOf: first, encoding: .utf8), "first-original")
        XCTAssertEqual(try String(contentsOf: second, encoding: .utf8), "second-original")
    }

    func testRestoreRefusesToOverwriteExternalChanges() throws {
        let roots = try temporaryRoots()
        defer { try? FileManager.default.removeItem(at: roots.base) }
        let target = roots.app.appendingPathComponent("prefs/config.txt")
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("original".utf8).write(to: target)
        let project = PatchProject(name: "Changed target test", rules: [
            rule("com.example.game", "prefs/config.txt", "patched")
        ])
        let receipt = try PatchTransaction.apply(
            project: project, backupRoot: roots.backups,
            containerResolver: { _ in roots.app }
        )
        try Data("external-change".utf8).write(to: target)
        let inspection = try PatchTransaction.inspectRestore(
            receipt: receipt, containerResolver: { _ in roots.app }
        )
        XCTAssertEqual(inspection.changedTargets.count, 1)
        XCTAssertThrowsError(try PatchTransaction.restore(
            receipt: receipt, containerResolver: { _ in roots.app }
        ))
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "external-change")
    }

    func testAppGroupUsesDistinctResolverTokenAndRestores() throws {
        let roots = try temporaryRoots()
        defer { try? FileManager.default.removeItem(at: roots.base) }
        let target = roots.groups.appendingPathComponent("prefs/group.txt")
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("group-original".utf8).write(to: target)
        let project = PatchProject(name: "App Group test", appGroups: ["group.example.shared"], rules: [
            rule("group.example.shared", "prefs/group.txt", "group-patched", kind: .appGroup)
        ])
        let receipt = try PatchTransaction.apply(
            project: project, backupRoot: roots.backups,
            containerResolver: { token in
                guard token == "appGroup:group.example.shared" else { throw PatchPackageError.targetAppUnavailable(token) }
                return roots.groups
            }
        )
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "group-patched")
        try PatchTransaction.restore(receipt: receipt, containerResolver: { token in
            guard token == "appGroup:group.example.shared" else { throw PatchPackageError.targetAppUnavailable(token) }
            return roots.groups
        })
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "group-original")
    }
}
