import Foundation

/// Isolated codec smoke test. It deliberately accepts only the dedicated
/// FireSiX test bundle identifier and never targets a third-party application.
@main
enum PatchBuilderTestHarness {
    static func main() throws {
        let testBundleID = "com.firesix.patchtest"
        let payload = Data("FireSiX Patch Builder controlled test".utf8)
        let project = PatchProject(
            name: "FireSiX Controlled Test",
            author: "FireSiX",
            isPrivate: false,
            bundleIdentifiers: [testBundleID],
            rules: [
                PatchRule(
                    bundleID: testBundleID,
                    relativePath: "Documents/patch-builder-smoke-test.txt",
                    replacementFilename: "patch-builder-smoke-test.txt",
                    replacementData: payload
                )
            ]
        )

        let encoded = try PatchPackageCodec.encodeNew(
            project: project,
            password: nil
        )
        let summary = try PatchPackageCodec.inspect(encoded.data)
        let decoded = try PatchPackageCodec.decode(
            encoded.data,
            contentKey: encoded.contentKey
        )

        guard decoded.project == project,
              summary.schemaVersion == PatchPackageCodec.latestSchemaVersion,
              summary.packageID == project.id,
              !summary.isPasswordProtected
        else {
            fputs("FAIL: generated package did not round-trip through the real 3105 codec.\n", stderr)
            exit(EXIT_FAILURE)
        }

        let output = CommandLine.arguments.dropFirst().first
            ?? "FireSiX-Controlled-Test.3105"
        let outputURL = URL(fileURLWithPath: output).standardizedFileURL
        try encoded.data.write(to: outputURL, options: [.atomic])

        // Re-open the exact bytes written to disk, not only the in-memory value.
        let diskData = try Data(contentsOf: outputURL)
        let diskDecoded = try PatchPackageCodec.decode(
            diskData,
            contentKey: encoded.contentKey
        )
        guard diskDecoded.project == project else {
            throw PatchPackageError.invalidPasswordOrCorruptedPackage
        }

        print("PASS: real PatchPackageCodec encode/inspect/decode round-trip")
        print("Bundle ID: \(testBundleID)")
        print("Schema: \(summary.schemaVersion)")
        print("Package ID: \(summary.packageID.uuidString)")
        print("Output: \(outputURL.path)")
        print("Bytes: \(diskData.count)")
    }
}
