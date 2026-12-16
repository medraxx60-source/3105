import SwiftUI
import UniformTypeIdentifiers
import CryptoKit
import Compression

struct PatchProjectEditorView: View {
    @Environment(\.appLanguage) private var language
    @Environment(\.dismiss) private var dismiss
    let existingProject: PatchProject?
    let passwordIsProtected: Bool
    let initialDraft: PatchProjectDraft?
    let onSave: (PatchProject, String?) -> Void

    @State private var name: String
    @State private var author: String
    @State private var isPrivate: Bool
    @State private var bundleID: String
    @State private var bundleIdentifiers: [String]
    @State private var directories: [PatchDirectory]
    @State private var rules: [PatchRule]
    @State private var password = ""
    @State private var ruleEditor: PatchRuleEditorContext?
    @State private var validationMessageKey: String?
    @State private var showTargetFinder = false

    init(
        existingProject: PatchProject?,
        passwordIsProtected: Bool,
        initialDraft: PatchProjectDraft? = nil,
        onSave: @escaping (PatchProject, String?) -> Void
    ) {
        self.existingProject = existingProject
        self.passwordIsProtected = passwordIsProtected
        self.initialDraft = initialDraft
        self.onSave = onSave
        _name = State(initialValue: existingProject?.name ?? initialDraft?.name ?? "")
        _author = State(initialValue: existingProject?.author ?? "")
        _isPrivate = State(initialValue: existingProject?.isPrivate ?? false)
        _bundleID = State(initialValue: initialDraft?.bundleIdentifiers.first ?? "")
        _bundleIdentifiers = State(
            initialValue: existingProject?.bundleIdentifiers
                ?? initialDraft?.bundleIdentifiers
                ?? []
        )
        _directories = State(
            initialValue: existingProject?.directories ?? initialDraft?.directories ?? []
        )
        _rules = State(initialValue: existingProject?.rules ?? initialDraft?.rules ?? [])
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(language.text("patch.project")) {
                    TextField(language.text("patch.project_name"), text: $name)
                        .textInputAutocapitalization(.words)
                    TextField(language.text("patch.author_optional"), text: $author)
                        .textInputAutocapitalization(.words)
                        .autocorrectionDisabled()
                }

                if existingProject == nil {
                    Section {
                        if let capturedBundle = initialDraft?.bundleIdentifiers.first {
                            LabeledContent(language.text("patch.target_bundle")) {
                                Text(capturedBundle)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                        } else {
                            TextField("com.example.app", text: $bundleID)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .font(.body.monospaced())
                        }
                    } header: {
                        Text(language.text("patch.target_bundle"))
                    } footer: {
                        Text(language.text("patch.workspace_bundle_footer"))
                    }
                }

                Section {
                    Button {
                        showTargetFinder = true
                    } label: {
                        Label("Localizar AssetBundle e sugerir destino", systemImage: "scope")
                    }
                } footer: {
                    Text("Importe o AssetBundle e selecione uma pasta acessível para procurar o mesmo nome. O iOS não permite varrer automaticamente os dados privados de outros aplicativos.")
                }

                if existingProject != nil || !rules.isEmpty || !directories.isEmpty {
                    Section {
                    ForEach(rules) { rule in
                        Button {
                            ruleEditor = PatchRuleEditorContext(rule: rule)
                        } label: {
                            HStack(spacing: 10) {
                                ruleRow(rule)
                                Spacer(minLength: 8)
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint(language.text("patch.edit_rule_hint"))
                    }
                    .onDelete { rules.remove(atOffsets: $0) }

                        if existingProject != nil {
                            Button {
                                ruleEditor = PatchRuleEditorContext(rule: nil)
                            } label: {
                                Label(language.text("patch.add_rule"), systemImage: "plus.circle.fill")
                            }
                        }
                        if !directories.isEmpty {
                            LabeledContent(language.text("patch.folders")) {
                                Text("\(directories.count)")
                                    .foregroundStyle(.secondary)
                            }
                        }
                    } header: {
                        Text(language.text("patch.captured_content"))
                    } footer: {
                        Text(language.text("patch.workspace_edit_footer"))
                    }
                }

                Section {
                    if existingProject == nil {
                        SecureField(language.text("patch.password_optional"), text: $password)
                            .textContentType(.newPassword)
                    } else {
                        Label(
                            language.text(passwordIsProtected ? "patch.password_locked" : "patch.no_password"),
                            systemImage: passwordIsProtected ? "lock.fill" : "lock.open"
                        )
                    }
                } header: {
                    Text(language.text("patch.password"))
                } footer: {
                    Text(language.text(existingProject == nil
                        ? "patch.password_immutable_footer"
                        : "patch.password_existing_footer"))
                }

                Section {
                    Toggle(isOn: $isPrivate) {
                        Label(
                            language.text("patch.private"),
                            systemImage: "eye.slash.fill"
                        )
                    }
                    .disabled(existingProject != nil)
                } header: {
                    Text(language.text("patch.privacy"))
                } footer: {
                    Text(language.text(existingProject == nil
                        ? "patch.private_footer"
                        : "patch.private_existing_footer"))
                }

                if let validationMessageKey {
                    Section {
                        Label(language.text(validationMessageKey), systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle(language.text(existingProject == nil ? "patch.new" : "patch.edit"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(language.text("common.cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(language.text("common.done"), action: save)
                }
            }
            .sheet(item: $ruleEditor) { context in
                PatchRuleEditorView(rule: context.rule) { savedRule in
                    if let index = rules.firstIndex(where: { $0.id == savedRule.id }) {
                        rules[index] = savedRule
                    } else {
                        rules.append(savedRule)
                    }
                }
            }
            .sheet(isPresented: $showTargetFinder) {
                PatchTargetFinderView(
                    initialBundleID: initialDraft?.bundleIdentifiers.first ?? bundleIdentifiers.first ?? bundleID
                ) { suggestedRule in
                    if let index = rules.firstIndex(where: {
                        $0.bundleID == suggestedRule.bundleID &&
                        $0.relativePath == suggestedRule.relativePath
                    }) {
                        rules[index] = suggestedRule
                    } else {
                        rules.append(suggestedRule)
                    }
                    if !bundleIdentifiers.contains(suggestedRule.bundleID) {
                        bundleIdentifiers.append(suggestedRule.bundleID)
                    }
                    bundleID = suggestedRule.bundleID
                    validationMessageKey = nil
                }
            }
        }
    }

    private func ruleRow(_ rule: PatchRule) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(rule.bundleID)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
            Text(rule.relativePath)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(2)
            if rule.hasReplacement {
                Text(rule.replacementFilename)
                    .font(.caption)
                    .foregroundStyle(AppTheme.accent)
            } else {
                Label(language.text("patch.replacement_required"), systemImage: "exclamationmark.circle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.orange)
            }
        }
        .padding(.vertical, 3)
    }

    private func save() {
        let projectName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let projectAuthor = author.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !projectName.isEmpty, projectName.utf8.count <= 120 else {
            validationMessageKey = "patch.error.invalid_project"
            return
        }
        guard projectAuthor.utf8.count <= PatchPackageLimits.maximumAuthorBytes,
              !projectAuthor.unicodeScalars.contains(
                where: CharacterSet.controlCharacters.contains
              ) else {
            validationMessageKey = "patch.error.invalid_author"
            return
        }
        author = projectAuthor
        if existingProject == nil, isPrivate, password.isEmpty {
            validationMessageKey = "patch.error.private_password"
            return
        }
        if existingProject == nil, initialDraft == nil {
            do {
                let canonical = try PatchPathValidator.canonicalBundleIdentifier(bundleID)
                guard canonical == bundleID.trimmingCharacters(in: .whitespacesAndNewlines) else {
                    throw PatchPackageError.invalidBundleIdentifier
                }
                bundleID = canonical
                bundleIdentifiers = [canonical]
            } catch let error as PatchPackageError {
                validationMessageKey = error.localizationKey
                return
            } catch {
                validationMessageKey = "patch.error.invalid_bundle"
                return
            }
        }
        guard !bundleIdentifiers.isEmpty || !rules.isEmpty || !directories.isEmpty else {
            validationMessageKey = "patch.error.invalid_project"
            return
        }
        guard let incompleteRule = rules.first(where: { !$0.hasReplacement }) else {
            saveCompleteProject(named: projectName)
            return
        }
        validationMessageKey = "patch.error.replacement_required"
        ruleEditor = PatchRuleEditorContext(rule: incompleteRule)
    }

    private func saveCompleteProject(named projectName: String) {
        let project = PatchProject(
            id: existingProject?.id ?? UUID(),
            name: projectName,
            author: author,
            isPrivate: isPrivate,
            createdAt: existingProject?.createdAt ?? Date(),
            updatedAt: Date(),
            bundleIdentifiers: bundleIdentifiers,
            directories: directories,
            rules: rules
        )
        do {
            try PatchPackageCodec.validate(project)
            onSave(project, existingProject == nil && !password.isEmpty ? password : nil)
            dismiss()
        } catch let error as PatchPackageError {
            validationMessageKey = error.localizationKey
        } catch {
            validationMessageKey = "patch.error.invalid_project"
        }
    }
}

private struct PatchRuleEditorContext: Identifiable {
    let id = UUID()
    let rule: PatchRule?
}

struct PatchRuleEditorView: View {
    @Environment(\.appLanguage) private var language
    @Environment(\.dismiss) private var dismiss
    let originalRule: PatchRule?
    let onSave: (PatchRule) -> Void

    @State private var bundleID: String
    @State private var relativePath: String
    @State private var replacementFilename: String
    @State private var replacementData: Data
    @State private var showFileImporter = false
    @State private var isImporting = false
    @State private var validationMessageKey: String?

    init(rule: PatchRule?, onSave: @escaping (PatchRule) -> Void) {
        originalRule = rule
        self.onSave = onSave
        _bundleID = State(initialValue: rule?.bundleID ?? "")
        _relativePath = State(initialValue: rule?.relativePath ?? "")
        _replacementFilename = State(initialValue: rule?.replacementFilename ?? "")
        _replacementData = State(initialValue: rule?.replacementData ?? Data())
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("com.example.app", text: $bundleID)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.body.monospaced())
                    TextField("Library/path/file", text: $relativePath)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.body.monospaced())
                } header: {
                    Text(language.text("patch.destination"))
                } footer: {
                    Text(language.text("patch.bundle_not_uuid_footer"))
                }

                Section(language.text("patch.replacement_file")) {
                    Button {
                        showFileImporter = true
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: replacementFilename.isEmpty ? "doc.badge.plus" : "doc.fill")
                                .foregroundStyle(AppTheme.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(replacementFilename.isEmpty
                                     ? language.text("patch.choose_file")
                                     : replacementFilename)
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Text(language.text(replacementFilename.isEmpty
                                     ? "patch.replacement_required"
                                     : "patch.change_replacement"))
                                    .font(.caption)
                                    .foregroundStyle(replacementFilename.isEmpty ? Color.orange : Color.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .contentShape(Rectangle())
                    }
                    .disabled(isImporting)
                    if isImporting {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text(language.text("patch.importing_replacement"))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    if !replacementFilename.isEmpty {
                        LabeledContent(
                            language.text("patch.file_size"),
                            value: ByteCountFormatter.string(
                                fromByteCount: Int64(replacementData.count),
                                countStyle: .file
                            )
                        )
                    }
                }

                if let validationMessageKey {
                    Section {
                        Label(language.text(validationMessageKey), systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle(language.text(originalRule == nil ? "patch.add_rule" : "patch.edit_rule"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(language.text("common.cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(language.text("common.done"), action: save)
                        .disabled(isImporting)
                }
            }
            .sheet(isPresented: $showFileImporter) {
                FileDocumentPicker(
                    allowsMultipleSelection: false,
                    onSelection: { result in
                        showFileImporter = false
                        importFile(result)
                    },
                    onCancel: {
                        showFileImporter = false
                    }
                )
                .ignoresSafeArea()
            }
        }
    }

    private func importFile(_ result: Result<[URL], Error>) {
        guard case .success(let urls) = result, let url = urls.first else { return }
        isImporting = true
        validationMessageKey = nil
        DispatchQueue.global(qos: .userInitiated).async {
            let hasAccess = url.startAccessingSecurityScopedResource()
            defer { if hasAccess { url.stopAccessingSecurityScopedResource() } }
            do {
                let values = try url.resourceValues(
                    forKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey]
                )
                guard values.isDirectory != true,
                      values.isSymbolicLink != true,
                      values.isRegularFile == true else {
                    throw PatchPackageError.invalidProject
                }
                let importedData = try Data(contentsOf: url, options: .mappedIfSafe)
                DispatchQueue.main.async {
                    replacementData = importedData
                    replacementFilename = url.lastPathComponent
                    isImporting = false
                }
            } catch let error as PatchPackageError {
                DispatchQueue.main.async {
                    validationMessageKey = error.localizationKey
                    isImporting = false
                }
            } catch {
                DispatchQueue.main.async {
                    validationMessageKey = "patch.error.invalid_project"
                    isImporting = false
                }
            }
        }
    }

    private func save() {
        do {
            let canonicalBundle = try PatchPathValidator.canonicalBundleIdentifier(bundleID)
            let canonicalPath = try PatchPathValidator.canonicalRelativePath(relativePath)
            guard !replacementFilename.isEmpty else { throw PatchPackageError.invalidProject }
            onSave(PatchRule(
                id: originalRule?.id ?? UUID(),
                bundleID: canonicalBundle,
                relativePath: canonicalPath,
                replacementFilename: replacementFilename,
                replacementData: replacementData
            ))
            dismiss()
        } catch let error as PatchPackageError {
            validationMessageKey = error.localizationKey
        } catch {
            validationMessageKey = "patch.error.invalid_project"
        }
    }
}


// MARK: - UnityFS target finder

private struct UnityFSBlockInfo: Equatable {
    let uncompressedSize: UInt32
    let compressedSize: UInt32
    let flags: UInt16
}

private struct UnityFSNodeInfo: Equatable, Identifiable {
    let id: Int
    let offset: UInt64
    let size: UInt64
    let flags: UInt32
    let path: String
}

private struct UnityFSHeaderInfo: Equatable {
    let formatVersion: UInt32
    let unityVersion: String
    let unityRevision: String
    let declaredFileSize: UInt64
    let physicalFileSize: UInt64
    let compressedBlockInfoSize: UInt32
    let uncompressedBlockInfoSize: UInt32
    let flags: UInt32
    let blockCount: Int
    let nodeCount: Int
    let blockInfoHash: String
    let nodes: [UnityFSNodeInfo]
    let metadataStatus: String

    private var blockInfoCompression: String {
        switch flags & 0x3F {
        case 0: return "sem compressão"
        case 1: return "LZMA"
        case 2: return "LZ4"
        case 3: return "LZ4HC"
        default: return "tipo \(flags & 0x3F) (não reconhecido)"
        }
    }

    var summary: String {
        let location = (flags & 0x80) != 0 ? "no final do arquivo" : "após o cabeçalho"
        let declared = ByteCountFormatter.string(
            fromByteCount: Int64(clamping: declaredFileSize),
            countStyle: .file
        )
        let trailingBytes = physicalFileSize > declaredFileSize ? physicalFileSize - declaredFileSize : 0
        let trailingLine = trailingBytes > 0 ? " • Dados extras: \(ByteCountFormatter.string(fromByteCount: Int64(clamping: trailingBytes), countStyle: .file))" : ""
        let preview = nodes.prefix(3).map { $0.path }.joined(separator: " · ")
        let previewLine = preview.isEmpty ? "" : "\nConteúdo: " + preview
        return "UnityFS v\(formatVersion) • Unity \(unityVersion) \(unityRevision)\nArquivo: \(declared)\(trailingLine) • Blocos: \(blockInfoCompression) • Info: \(compressedBlockInfoSize)/\(uncompressedBlockInfoSize) bytes • \(location)\nMetadados: \(metadataStatus) • \(blockCount) blocos • \(nodeCount) arquivos" + previewLine
    }
}

private enum UnityFSHeaderParser {
    private static let maximumMetadataBytes = 256 * 1_024 * 1_024
    private static let maximumEntries = 100_000

    static func parse(_ data: Data) -> UnityFSHeaderInfo? {
        guard let header = parseHeader(data.prefix(4_096), fileSize: UInt64(data.count)) else {
            return nil
        }
        let metadataOffset: Int
        if (header.flags & 0x80) != 0 {
            guard header.compressedBlockInfoSize <= header.declaredFileSize else { return nil }
            metadataOffset = Int(header.declaredFileSize - UInt64(header.compressedBlockInfoSize))
        } else {
            metadataOffset = header.headerEnd
        }
        let metadataEnd = metadataOffset.addingReportingOverflow(Int(header.compressedBlockInfoSize))
        guard !metadataEnd.overflow, metadataOffset >= 0, metadataEnd.partialValue <= data.count else {
            return nil
        }
        let compressed = data.subdata(in: metadataOffset..<metadataEnd.partialValue)
        return finish(header: header, compressedMetadata: compressed)
    }

    static func parse(fileURL: URL) -> UnityFSHeaderInfo? {
        do {
            let handle = try FileHandle(forReadingFrom: fileURL)
            defer { try? handle.close() }
            let size = try fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size > 0, let headerBytes = try handle.read(upToCount: 4_096),
                  let header = parseHeader(headerBytes.prefix(4_096), fileSize: UInt64(size)) else {
                return nil
            }
            let offset: UInt64
            if (header.flags & 0x80) != 0 {
                guard UInt64(header.compressedBlockInfoSize) <= header.declaredFileSize else { return nil }
                offset = header.declaredFileSize - UInt64(header.compressedBlockInfoSize)
            } else {
                offset = UInt64(header.headerEnd)
            }
            try handle.seek(toOffset: offset)
            guard let metadata = try handle.read(upToCount: Int(header.compressedBlockInfoSize)),
                  metadata.count == Int(header.compressedBlockInfoSize) else { return nil }
            return finish(header: header, compressedMetadata: metadata)
        } catch {
            return nil
        }
    }

    private static func finish(header: Header, compressedMetadata: Data) -> UnityFSHeaderInfo {
        guard let decoded = decompressMetadata(
            compressedMetadata,
            expectedSize: Int(header.uncompressedBlockInfoSize),
            compression: header.flags & 0x3F
        ) else {
            return makeInfo(header: header, blockCount: 0, nodeCount: 0, hash: "", nodes: [],
                            status: "compressão não suportada ou metadados inválidos")
        }
        guard let metadata = parseMetadata(decoded) else {
            return makeInfo(header: header, blockCount: 0, nodeCount: 0, hash: "", nodes: [],
                            status: "estrutura interna inválida")
        }
        return makeInfo(header: header, blockCount: metadata.blocks, nodeCount: metadata.nodes.count,
                        hash: metadata.hash, nodes: metadata.nodes, status: "lidos e validados")
    }

    private struct Header {
        let formatVersion: UInt32
        let unityVersion: String
        let unityRevision: String
        let declaredFileSize: UInt64
        let compressedBlockInfoSize: UInt32
        let uncompressedBlockInfoSize: UInt32
        let flags: UInt32
        let headerEnd: Int
        let physicalFileSize: UInt64
    }

    private static func parseHeader(_ data: Data.SubSequence, fileSize: UInt64) -> Header? {
        let bytes = Array(data)
        guard bytes.count >= 8, Array(bytes.prefix(7)) == Array("UnityFS".utf8), bytes[7] == 0 else {
            return nil
        }
        var cursor = 8
        guard let version = readUInt32(bytes, cursor: &cursor), (1...100).contains(version),
              let unity = readCString(bytes, cursor: &cursor),
              let revision = readCString(bytes, cursor: &cursor),
              let declaredSize = readUInt64(bytes, cursor: &cursor),
              let compressed = readUInt32(bytes, cursor: &cursor),
              let uncompressed = readUInt32(bytes, cursor: &cursor),
              let flags = readUInt32(bytes, cursor: &cursor),
              declaredSize >= UInt64(cursor), declaredSize <= fileSize,
              fileSize - declaredSize <= 64 * 1_024 * 1_024,
              compressed > 0, uncompressed > 0,
              uncompressed <= maximumMetadataBytes,
              UInt64(compressed) <= declaredSize else { return nil }

        // UnityFS format v7+ aligns the data stream to a 16-byte boundary.
        if version >= 7 {
            cursor = (cursor + 15) & ~15
        }
        guard cursor <= bytes.count || (flags & 0x80) != 0 else { return nil }
        return Header(formatVersion: version, unityVersion: unity, unityRevision: revision,
                      declaredFileSize: declaredSize, compressedBlockInfoSize: compressed,
                      uncompressedBlockInfoSize: uncompressed, flags: flags, headerEnd: cursor,
                      physicalFileSize: fileSize)
    }

    private static func makeInfo(
        header: Header, blockCount: Int, nodeCount: Int, hash: String,
        nodes: [UnityFSNodeInfo], status: String
    ) -> UnityFSHeaderInfo {
        UnityFSHeaderInfo(formatVersion: header.formatVersion, unityVersion: header.unityVersion,
            unityRevision: header.unityRevision, declaredFileSize: header.declaredFileSize,
            physicalFileSize: header.physicalFileSize,
            compressedBlockInfoSize: header.compressedBlockInfoSize,
            uncompressedBlockInfoSize: header.uncompressedBlockInfoSize, flags: header.flags,
            blockCount: blockCount, nodeCount: nodeCount, blockInfoHash: hash,
            nodes: nodes, metadataStatus: status)
    }

    private static func decompressMetadata(_ input: Data, expectedSize: Int, compression: UInt32) -> Data? {
        guard expectedSize > 0, expectedSize <= maximumMetadataBytes else { return nil }
        if compression == 0 {
            return input.count == expectedSize ? input : nil
        }
        let algorithm: compression_algorithm
        switch compression {
        case 1: algorithm = COMPRESSION_LZMA
        case 2, 3: algorithm = COMPRESSION_LZ4
        default: return nil
        }
        var output = Data(count: expectedSize)
        let decodedCount = output.withUnsafeMutableBytes { destination in
            input.withUnsafeBytes { source in
                guard let destinationBase = destination.bindMemory(to: UInt8.self).baseAddress,
                      let sourceBase = source.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(
                    destinationBase, expectedSize, sourceBase, input.count, nil, algorithm
                )
            }
        }
        guard decodedCount == expectedSize else { return nil }
        return output
    }

    private static func parseMetadata(_ data: Data) -> (blocks: Int, nodes: [UnityFSNodeInfo], hash: String)? {
        let bytes = [UInt8](data)
        guard bytes.count >= 20 else { return nil }
        var cursor = 0
        let hashBytes = Array(bytes[0..<16])
        cursor = 16
        guard let blockCountRaw = readUInt32(bytes, cursor: &cursor),
              blockCountRaw <= maximumEntries else { return nil }
        let blockCount = Int(blockCountRaw)
        var totalUncompressedBytes: UInt64 = 0
        let blockBytes = blockCount.multipliedReportingOverflow(by: 10)
        guard !blockBytes.overflow, cursor + blockBytes.partialValue + 4 <= bytes.count else { return nil }
        for _ in 0..<blockCount {
            guard let uncompressed = readUInt32(bytes, cursor: &cursor),
                  readUInt32(bytes, cursor: &cursor) != nil,
                  readUInt16(bytes, cursor: &cursor) != nil else { return nil }
            let sum = totalUncompressedBytes.addingReportingOverflow(UInt64(uncompressed))
            guard !sum.overflow else { return nil }
            totalUncompressedBytes = sum.partialValue
        }
        guard let nodeCountRaw = readUInt32(bytes, cursor: &cursor),
              nodeCountRaw <= maximumEntries else { return nil }
        var nodes: [UnityFSNodeInfo] = []
        nodes.reserveCapacity(Int(nodeCountRaw))
        for index in 0..<Int(nodeCountRaw) {
            guard let offset = readUInt64(bytes, cursor: &cursor),
                  let size = readUInt64(bytes, cursor: &cursor),
                  let flags = readUInt32(bytes, cursor: &cursor),
                  let path = readCString(bytes, cursor: &cursor),
                  !path.isEmpty, !path.hasPrefix("/"),
                  !path.split(separator: "/").contains("..") else { return nil }
            let nodeEnd = offset.addingReportingOverflow(size)
            guard !nodeEnd.overflow, nodeEnd.partialValue <= totalUncompressedBytes else { return nil }
            nodes.append(UnityFSNodeInfo(id: index, offset: offset, size: size, flags: flags, path: path))
        }
        guard cursor == bytes.count else { return nil }
        let hash = hashBytes.map { String(format: "%02x", $0) }.joined()
        return (blockCount, nodes, hash)
    }

    private static func readCString(_ bytes: [UInt8], cursor: inout Int) -> String? {
        guard cursor < bytes.count else { return nil }
        let start = cursor
        while cursor < bytes.count, bytes[cursor] != 0, cursor - start <= 4_096 { cursor += 1 }
        guard cursor < bytes.count, cursor - start <= 4_096,
              let value = String(bytes: bytes[start..<cursor], encoding: .utf8) else { return nil }
        cursor += 1
        return value
    }

    private static func readUInt16(_ bytes: [UInt8], cursor: inout Int) -> UInt16? {
        guard cursor <= bytes.count - 2 else { return nil }
        let value = (UInt16(bytes[cursor]) << 8) | UInt16(bytes[cursor + 1])
        cursor += 2
        return value
    }

    private static func readUInt32(_ bytes: [UInt8], cursor: inout Int) -> UInt32? {
        guard cursor <= bytes.count - 4 else { return nil }
        let value = bytes[cursor..<(cursor + 4)].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        cursor += 4
        return value
    }

    private static func readUInt64(_ bytes: [UInt8], cursor: inout Int) -> UInt64? {
        guard cursor <= bytes.count - 8 else { return nil }
        let value = bytes[cursor..<(cursor + 8)].reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
        cursor += 8
        return value
    }
}

private struct PatchTargetCandidate: Identifiable {
    let id: String
    let relativePath: String
    let byteCount: Int64
    let isByteIdentical: Bool
    let unityFS: UnityFSHeaderInfo?
}

private struct PatchTargetFinderView: View {
    @Environment(\.dismiss) private var dismiss

    let initialBundleID: String
    let onSelect: (PatchRule) -> Void

    @State private var bundleID: String
    @State private var importedFilename = ""
    @State private var importedData: Data?
    @State private var importedDigest = Data()
    @State private var importedUnityFS: UnityFSHeaderInfo?
    @State private var selectedFolder: URL?
    @State private var candidates: [PatchTargetCandidate] = []
    @State private var showAssetImporter = false
    @State private var showFolderImporter = false
    @State private var isWorking = false
    @State private var statusMessage: String?
    @State private var scanWasLimited = false
    @State private var scanHadErrors = false

    init(initialBundleID: String, onSelect: @escaping (PatchRule) -> Void) {
        self.initialBundleID = initialBundleID
        self.onSelect = onSelect
        _bundleID = State(initialValue: initialBundleID)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("1. Arquivo de substituição") {
                    Button {
                        showAssetImporter = true
                    } label: {
                        Label(
                            importedFilename.isEmpty ? "Selecionar arquivo UnityFS" : importedFilename,
                            systemImage: "doc.badge.plus"
                        )
                    }
                    .disabled(isWorking)
                    .sheet(isPresented: $showAssetImporter) {
                        FileDocumentPicker(
                            allowedContentTypes: [.item],
                            copiesSelectedDocument: true,
                            allowsMultipleSelection: false,
                            onSelection: { result in
                                showAssetImporter = false
                                importAsset(result)
                            },
                            onCancel: { showAssetImporter = false }
                        )
                        .ignoresSafeArea()
                    }

                    if let importedData {
                        LabeledContent("Tamanho", value: ByteCountFormatter.string(
                            fromByteCount: Int64(importedData.count),
                            countStyle: .file
                        ))
                        if let importedUnityFS {
                            Text(importedUnityFS.summary)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        } else {
                            Label("Arquivo carregado, mas a análise UnityFS falhou. Verifique o formato e a compressão dos metadados.", systemImage: "exclamationmark.triangle")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                    }
                }

                Section("2. Pasta onde procurar") {
                    Button {
                        showFolderImporter = true
                    } label: {
                        Label(
                            selectedFolder?.lastPathComponent ?? "Selecionar pasta do jogo",
                            systemImage: "folder.badge.magnifyingglass"
                        )
                    }
                    .disabled(isWorking)
                    .sheet(isPresented: $showFolderImporter) {
                        FileDocumentPicker(
                            allowedContentTypes: [.folder],
                            copiesSelectedDocument: false,
                            allowsMultipleSelection: false,
                            onSelection: { result in
                                showFolderImporter = false
                                selectFolder(result)
                            },
                            onCancel: { showFolderImporter = false }
                        )
                        .ignoresSafeArea()
                    }

                    if selectedFolder != nil {
                        Button {
                            scanSelectedFolder()
                        } label: {
                            if isWorking {
                                Label("Analisando arquivos…", systemImage: "hourglass")
                            } else {
                                Label("Procurar pelo mesmo nome", systemImage: "magnifyingglass")
                            }
                        }
                        .disabled(isWorking || importedData == nil)
                    }
                    Text("A busca percorre somente a pasta selecionada e seus subdiretórios, respeitando as permissões concedidas pelo iOS.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("3. Identificação do destino") {
                    TextField("Bundle ID (ex.: com.exemplo.jogo)", text: $bundleID)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.footnote.monospaced())

                    if let statusMessage {
                        Text(statusMessage)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if scanWasLimited {
                        Label("A busca foi limitada por segurança (25.000 entradas ou 100 resultados).", systemImage: "info.circle")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                    if scanHadErrors {
                        Label("Alguns itens não puderam ser lidos. Os resultados podem estar incompletos.", systemImage: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                    Text("O Bundle ID pode não estar disponível no caminho escolhido. Se não for identificado automaticamente, informe o identificador exato do aplicativo de destino.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if let importedUnityFS, !importedUnityFS.nodes.isEmpty {
                    Section {
                        ForEach(importedUnityFS.nodes) { node in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(node.path)
                                    .font(.caption.monospaced())
                                    .textSelection(.enabled)
                                HStack(spacing: 10) {
                                    Text("Offset: \(node.offset)")
                                    Text("Tamanho: \(ByteCountFormatter.string(fromByteCount: Int64(clamping: node.size), countStyle: .file))")
                                    Text("Flags: 0x\(String(node.flags, radix: 16))")
                                }
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 3)
                        }
                    } header: {
                        Text("Conteúdo interno do UnityFS")
                    } footer: {
                        Text("Esses são os caminhos registrados nos metadados do AssetBundle. A leitura dos metadados não extrai nem reconstrói automaticamente os blocos de conteúdo.")
                    }
                }

                if !candidates.isEmpty {
                    Section {
                        ForEach(candidates) { candidate in
                            Button {
                                confirm(candidate)
                            } label: {
                                VStack(alignment: .leading, spacing: 5) {
                                    HStack {
                                        Text(candidate.relativePath)
                                            .font(.caption.monospaced())
                                            .foregroundStyle(.primary)
                                            .multilineTextAlignment(.leading)
                                        Spacer(minLength: 4)
                                        Image(systemName: "arrow.right.circle.fill")
                                            .foregroundStyle(.tint)
                                    }
                                    HStack(spacing: 8) {
                                        Text(ByteCountFormatter.string(
                                            fromByteCount: candidate.byteCount,
                                            countStyle: .file
                                        ))
                                        if candidate.isByteIdentical {
                                            Label("Idêntico", systemImage: "checkmark.seal.fill")
                                                .foregroundStyle(.green)
                                        } else {
                                            Label("Conteúdo diferente", systemImage: "doc.on.doc")
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    .font(.caption2)
                                    if let info = candidate.unityFS {
                                        Text(info.summary)
                                            .font(.caption2.monospaced())
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .padding(.vertical, 3)
                            }
                            .buttonStyle(.plain)
                        }
                    } header: {
                        Text("Resultados encontrados")
                    } footer: {
                        Text("O caminho exibido é relativo à pasta selecionada. Escolha como raiz a pasta correspondente ao diretório usado pelo patch. Toque no resultado para confirmar; o conteúdo importado será usado como substituição.")
                    }
                } else if selectedFolder != nil, !isWorking, statusMessage != nil {
                    Section {
                        Text("Nenhum arquivo com esse nome foi encontrado na pasta selecionada.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Localizar destino")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancelar") { dismiss() }
                }
            }
        }
    }

    private func importAsset(_ result: Result<[URL], Error>) {
        guard case .success(let urls) = result, let url = urls.first else { return }
        isWorking = true
        statusMessage = nil
        DispatchQueue.global(qos: .userInitiated).async {
            let hasAccess = url.startAccessingSecurityScopedResource()
            defer { if hasAccess { url.stopAccessingSecurityScopedResource() } }
            do {
                let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                guard values.isRegularFile == true, values.isSymbolicLink != true else {
                    throw PatchPackageError.invalidProject
                }
                let data = try Data(contentsOf: url, options: .mappedIfSafe)
                let digest = Data(SHA256.hash(data: data))
                let header = UnityFSHeaderParser.parse(data)
                DispatchQueue.main.async {
                    importedData = data
                    importedDigest = digest
                    importedFilename = url.lastPathComponent
                    importedUnityFS = header
                    candidates = []
                    isWorking = false
                    if header == nil {
                        statusMessage = "Arquivo importado, mas o cabeçalho UnityFS não foi reconhecido. A busca por nome ainda pode ser usada."
                    }
                }
            } catch {
                DispatchQueue.main.async {
                    statusMessage = "Não foi possível ler o arquivo selecionado."
                    isWorking = false
                }
            }
        }
    }

    private func selectFolder(_ result: Result<[URL], Error>) {
        guard case .success(let urls) = result, let url = urls.first else { return }
        selectedFolder = url
        candidates = []
        statusMessage = "Pasta selecionada. Importe o AssetBundle e inicie a busca."
        if let inferred = inferBundleID(from: url), !inferred.isEmpty {
            bundleID = inferred
        }
    }

    private func scanSelectedFolder() {
        guard let root = selectedFolder,
              !importedFilename.isEmpty,
              importedData != nil else { return }

        isWorking = true
        candidates = []
        statusMessage = "Procurando \(importedFilename)…"
        scanWasLimited = false
        scanHadErrors = false
        let expectedName = importedFilename
        let expectedDigest = importedDigest

        DispatchQueue.global(qos: .userInitiated).async {
            let hasAccess = root.startAccessingSecurityScopedResource()
            defer { if hasAccess { root.stopAccessingSecurityScopedResource() } }

            var matches: [PatchTargetCandidate] = []
            var visited = 0
            var limited = false
            var enumerationHadErrors = false
            let manager = FileManager.default
            if let enumerator = manager.enumerator(
                at: root,
                includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey],
                options: [.skipsHiddenFiles],
                errorHandler: { _, _ in
                    enumerationHadErrors = true
                    return true
                }
            ) {
                while let fileURL = enumerator.nextObject() as? URL {
                    visited += 1
                    if visited > 25_000 {
                        limited = true
                        break
                    }
                    guard fileURL.lastPathComponent.caseInsensitiveCompare(expectedName) == .orderedSame,
                          let values = try? fileURL.resourceValues(
                            forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
                          ),
                          values.isRegularFile == true,
                          values.isSymbolicLink != true,
                          let size = values.fileSize,
                          size >= 0,
                          size <= 1_073_741_824,
                          let relativePath = relativePath(of: fileURL, under: root),
                          let digest = sha256(of: fileURL) else {
                        continue
                    }
                    matches.append(PatchTargetCandidate(
                        id: relativePath,
                        relativePath: relativePath,
                        byteCount: Int64(size),
                        isByteIdentical: digest == expectedDigest,
                        unityFS: unityFSHeader(of: fileURL)
                    ))
                    if matches.count >= 100 {
                        limited = true
                        break
                    }
                }
            }

            DispatchQueue.main.async {
                candidates = matches.sorted {
                    if $0.isByteIdentical != $1.isByteIdentical {
                        return $0.isByteIdentical
                    }
                    return $0.relativePath.localizedCaseInsensitiveCompare($1.relativePath) == .orderedAscending
                }
                scanWasLimited = limited
                scanHadErrors = enumerationHadErrors
                isWorking = false
                statusMessage = matches.isEmpty
                    ? "Nenhuma correspondência encontrada pelo nome."
                    : "\(matches.count) correspondência(s) encontrada(s)."
            }
        }
    }

    private func confirm(_ candidate: PatchTargetCandidate) {
        do {
            let canonicalBundle = try PatchPathValidator.canonicalBundleIdentifier(bundleID)
            let canonicalPath = try PatchPathValidator.canonicalRelativePath(candidate.relativePath)
            guard let data = importedData else { return }
            onSelect(PatchRule(
                bundleID: canonicalBundle,
                relativePath: canonicalPath,
                replacementFilename: importedFilename,
                replacementData: data
            ))
            dismiss()
        } catch {
            statusMessage = "Bundle ID ou caminho inválido. Revise os dados antes de confirmar."
        }
    }

    private func inferBundleID(from folder: URL) -> String? {
        let components = folder.standardizedFileURL.pathComponents
        if let applicationIndex = components.lastIndex(of: "Application"),
           components.indices.contains(applicationIndex + 1) {
            let candidate = components[applicationIndex + 1]
            if (try? PatchPathValidator.canonicalBundleIdentifier(candidate)) == candidate {
                return candidate
            }
        }
        let last = folder.lastPathComponent
        if (try? PatchPathValidator.canonicalBundleIdentifier(last)) == last {
            return last
        }
        return nil
    }

    private func unityFSHeader(of fileURL: URL) -> UnityFSHeaderInfo? {
        UnityFSHeaderParser.parse(fileURL: fileURL)
    }

    private func sha256(of fileURL: URL) -> Data? {
        do {
            let handle = try FileHandle(forReadingFrom: fileURL)
            defer { try? handle.close() }
            var hasher = SHA256()
            while let chunk = try handle.read(upToCount: 1_048_576), !chunk.isEmpty {
                hasher.update(data: chunk)
            }
            return Data(hasher.finalize())
        } catch {
            return nil
        }
    }

    private func relativePath(of file: URL, under root: URL) -> String? {
        let rootPath = root.standardizedFileURL.path
        let filePath = file.standardizedFileURL.path
        guard filePath.hasPrefix(rootPath + "/") else { return nil }
        let value = String(filePath.dropFirst(rootPath.count + 1))
        return try? PatchPathValidator.canonicalRelativePath(value)
    }
}
