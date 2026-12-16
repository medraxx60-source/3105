import SwiftUI
import UniformTypeIdentifiers
import CryptoKit

@main
struct PatchBuilderTestApp: App {
    var body: some Scene {
        WindowGroup {
            PatchBuilderTestView()
                .preferredColorScheme(.dark)
        }
    }
}

struct PatchBuilderTestView: View {
    private let testBundleID = "com.firesix.patchtest"
    @State private var showingImporter = false
    @State private var project: PatchProject?
    @State private var status = "Importe um pacote .3105 criado pelo FireSiX Patch Builder."
    @State private var appliedFiles: [String] = []
    @State private var isWorking = false
    private var displayedBundleIDs: String { project?.allBundleIdentifiers.joined(separator: ", ") ?? "" }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("FireSiX").font(.system(size: 30, weight: .black))
                        Text("PATCH BUILDER TEST").font(.caption.weight(.bold)).foregroundStyle(.green)
                        Text("Aplicação isolada para validar importação e gravação no próprio sandbox.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    GroupBox("Destino controlado") {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(testBundleID).font(.system(.body, design: .monospaced))
                            Text("Documents/FireSiXPatchTest/").font(.caption).foregroundStyle(.secondary)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Button {
                        showingImporter = true
                    } label: {
                        Label("Importar pacote .3105", systemImage: "square.and.arrow.down")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isWorking)
                    if let project {
                        GroupBox("Pacote validado") {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(project.name).font(.headline)
                                Text("Regras: \(project.rules.count)")
                                Text("Bundle ID: \(displayedBundleIDs)")
                                    .font(.caption.monospaced()).foregroundStyle(.secondary)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }
                        Button {
                            applyToSandbox()
                        } label: {
                            Label("Aplicar no sandbox de teste", systemImage: "checkmark.shield")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .disabled(isWorking)
                    }
                    GroupBox("Resultado") {
                        Text(status).frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                    if !appliedFiles.isEmpty {
                        GroupBox("Arquivos gravados no app") {
                            VStack(alignment: .leading, spacing: 8) {
                                ForEach(appliedFiles, id: \.self) { path in
                                    Text(path).font(.caption.monospaced()).textSelection(.enabled)
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    Text("Este app não acessa outros aplicativos, jogos ou diretórios externos. A aplicação ocorre exclusivamente dentro do Documents deste app de teste.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .padding()
            }
            .navigationTitle("Patch Test")
            .fileImporter(
                isPresented: $showingImporter,
                allowedContentTypes: [.data],
                allowsMultipleSelection: false,
                onCompletion: importPackage
            )
        }
        .task {
            refreshAppliedFiles()
            if ProcessInfo.processInfo.arguments.contains("--run-smoke-test") {
                runAutomatedSmokeTest()
            }
        }
    }

    private func importPackage(_ result: Result<[URL], Error>) {
        do {
            guard let url = try result.get().first else {
                status = "Nenhum arquivo selecionado."
                return
            }
            let hasAccess = url.startAccessingSecurityScopedResource()
            defer { if hasAccess { url.stopAccessingSecurityScopedResource() } }
            try loadPackage(Data(contentsOf: url, options: .mappedIfSafe))
        } catch {
            project = nil
            status = "Falha ao importar: \(error.localizedDescription)"
        }
    }

    private func loadPackage(_ data: Data) throws {
        let summary = try PatchPackageCodec.inspect(data)
        guard !summary.isPasswordProtected else {
            throw PatchPackageError.invalidPasswordOrCorruptedPackage
        }
        let decoded = try PatchPackageCodec.decode(data, password: nil)
        try PatchPackageCodec.validate(decoded.project)
        guard decoded.project.allBundleIdentifiers == [testBundleID],
              decoded.project.rules.allSatisfy({ $0.bundleID == testBundleID }),
              !decoded.project.rules.isEmpty else {
            throw PatchPackageError.invalidProject
        }
        project = decoded.project
        status = "Pacote aberto pelo codec nativo. Schema \(summary.schemaVersion), \(decoded.project.rules.count) regra(s). Pronto para aplicar no sandbox."
    }

    private func runAutomatedSmokeTest() {
        do {
            guard let fixture = Bundle.main.url(forResource: "SmokeTest", withExtension: "3105") else {
                throw PatchPackageError.invalidPasswordOrCorruptedPackage
            }
            try loadPackage(Data(contentsOf: fixture, options: .mappedIfSafe))
            applyToSandbox()
            guard status.hasPrefix("SUCESSO:") else {
                throw PatchPackageError.applyFailed
            }
            let documents = try FileManager.default.url(
                for: .documentDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
            )
            let root = documents.appendingPathComponent("FireSiXPatchTest", isDirectory: true)
            let payloadURL = root.appendingPathComponent("Assets/patch-builder-smoke-test.txt")
            let payload = try Data(contentsOf: payloadURL)
            guard String(data: payload, encoding: .utf8) == "FireSiX Patch Builder cross-runtime codec test" else {
                throw PatchPackageError.invalidPasswordOrCorruptedPackage
            }
            try Data("PASS".utf8).write(to: root.appendingPathComponent("SMOKE_TEST_OK"), options: .atomic)
            status = "SUCESSO: importação, decode nativo, aplicação no sandbox e leitura do conteúdo confirmados no Simulator."
            refreshAppliedFiles()
        } catch {
            status = "FALHA NO SMOKE TEST DO SIMULATOR: \(error.localizedDescription)"
        }
    }

    private func applyToSandbox() {
        guard let project else { return }
        isWorking = true
        defer { isWorking = false }
        let fileManager = FileManager.default
        var staging: URL?
        var backup: URL?
        do {
            try PatchPackageCodec.validate(project)
            guard project.allBundleIdentifiers == [testBundleID] else {
                throw PatchPackageError.invalidProject
            }
            let documents = try fileManager.url(
                for: .documentDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
            )
            let destination = documents.appendingPathComponent("FireSiXPatchTest", isDirectory: true)
            let stage = documents.appendingPathComponent(".FireSiXPatchTest-stage-\(UUID().uuidString)", isDirectory: true)
            let previous = documents.appendingPathComponent(".FireSiXPatchTest-backup-\(UUID().uuidString)", isDirectory: true)
            staging = stage
            backup = previous
            try fileManager.createDirectory(at: stage, withIntermediateDirectories: false)

            for directory in project.directories {
                guard directory.bundleID == testBundleID else { throw PatchPackageError.invalidProject }
                let target = try PatchPathValidator.resolveContainedTargetURL(
                    relativePath: directory.relativePath,
                    containerRoot: stage
                )
                try fileManager.createDirectory(at: target, withIntermediateDirectories: true)
            }

            for rule in project.rules {
                guard rule.bundleID == testBundleID else { throw PatchPackageError.invalidProject }
                let target = try PatchPathValidator.resolveContainedTargetURL(
                    relativePath: rule.relativePath,
                    containerRoot: stage
                )
                try fileManager.createDirectory(
                    at: target.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                try rule.replacementData.write(to: target, options: [.atomic])
                let readBack = try Data(contentsOf: target, options: .mappedIfSafe)
                guard Data(SHA256.hash(data: readBack)) == Data(SHA256.hash(data: rule.replacementData)) else {
                    throw PatchPackageError.invalidPasswordOrCorruptedPackage
                }
            }

            if fileManager.fileExists(atPath: destination.path) {
                let values = try destination.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                guard values.isDirectory == true, values.isSymbolicLink != true else {
                    throw PatchPackageError.unsafeTargetPath
                }
                try fileManager.moveItem(at: destination, to: previous)
            }
            do {
                try fileManager.moveItem(at: stage, to: destination)
                staging = nil
            } catch {
                if fileManager.fileExists(atPath: previous.path) {
                    try? fileManager.moveItem(at: previous, to: destination)
                    backup = nil
                }
                throw error
            }
            if fileManager.fileExists(atPath: previous.path) {
                try? fileManager.removeItem(at: previous)
            }
            backup = nil
            status = "SUCESSO: \(project.rules.count) arquivo(s) aplicados e relidos com SHA-256 dentro do sandbox do app de teste."
            refreshAppliedFiles()
        } catch {
            if let staging, fileManager.fileExists(atPath: staging.path) {
                try? fileManager.removeItem(at: staging)
            }
            if let backup, fileManager.fileExists(atPath: backup.path) {
                let documents = try? fileManager.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
                let destination = documents?.appendingPathComponent("FireSiXPatchTest", isDirectory: true)
                if let destination, !fileManager.fileExists(atPath: destination.path) {
                    try? fileManager.moveItem(at: backup, to: destination)
                }
            }
            status = "Falha ao aplicar no sandbox: \(error.localizedDescription)"
        }
    }

    private func refreshAppliedFiles() {
        guard let documents = try? FileManager.default.url(
            for: .documentDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ) else { return }
        let root = documents.appendingPathComponent("FireSiXPatchTest", isDirectory: true)
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) else {
            appliedFiles = []
            return
        }
        var paths: [String] = []
        while let url = enumerator.nextObject() as? URL {
            guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
                  values.isRegularFile == true, values.isSymbolicLink != true else { continue }
            paths.append(String(url.path.dropFirst(root.path.count + 1)))
        }
        appliedFiles = paths.sorted()
    }
}
