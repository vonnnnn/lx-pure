import SwiftUI
import UniformTypeIdentifiers

private struct SourceBundleExportDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    let data: Data

    init(json: String) {
        self.data = Data(json.utf8)
    }

    init(configuration: ReadConfiguration) throws {
        self.data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct SourceManagerView: View {
    @ObservedObject var userApiManager: UserApiManager
    let bottomInset: CGFloat
    let onMessage: (String) -> Void

    @Environment(\.lxPalette) private var lx
    @State private var showUrlSheet = false
    @State private var urlInput = ""
    @State private var showPasteSheet = false
    @State private var pasteInput = ""
    @State private var showJsFilePicker = false
    @State private var isImporting = false
    @State private var isUpdatingAll = false
    @State private var isExportMode = false
    @State private var selectedExportIds: Set<String> = []
    @State private var showBundleExporter = false
    @State private var exportDocument: SourceBundleExportDocument?
    @State private var exportFilename = LxScriptParser.defaultExportFileName()
    @State private var pendingExportSummary: (exported: Int, skipped: Int)?
    @State private var testingIds: Set<String> = []
    @State private var updatingIds: Set<String> = []
    @State private var pendingDeleteSource: UserApiSource?

    private var activeSelectedCount: Int {
        userApiManager.sources.filter { selectedExportIds.contains($0.id) }.count
    }

    private var allSelectedForExport: Bool {
        !userApiManager.sources.isEmpty && activeSelectedCount == userApiManager.sources.count
    }

    var body: some View {
        ZStack {
            lx.background
                .ignoresSafeArea()
                .fileExporter(
                    isPresented: $showBundleExporter,
                    document: exportDocument,
                    contentType: .json,
                    defaultFilename: exportFilename
                ) { result in
                    let summary = pendingExportSummary
                    exportDocument = nil
                    pendingExportSummary = nil
                    switch result {
                    case .success:
                        isExportMode = false
                        selectedExportIds = []
                        if let summary {
                            if summary.skipped > 0 {
                                onMessage("已导出 \(summary.exported) 个音源（跳过 \(summary.skipped) 个无效项）")
                            } else {
                                onMessage("已导出 \(summary.exported) 个音源")
                            }
                        } else {
                            onMessage("音源已导出")
                        }
                    case .failure(let err):
                        let nsErr = err as NSError
                        let isCancel = (nsErr.domain == NSCocoaErrorDomain && nsErr.code == NSUserCancelledError)
                        if !isCancel {
                            onMessage("导出失败：\(err.localizedDescription)")
                        }
                    }
                }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    // 3 Quick Import Methods
                    HStack(alignment: .center, spacing: 10) {
                        importTile(icon: "link", title: "在线链接", subtitle: "粘贴 .js / .json", disabled: isImporting || isExportMode) {
                            urlInput = ""
                            showUrlSheet = true
                        }
                        importTile(icon: "folder", title: "本地文件", subtitle: "选择 .js / .json", disabled: isImporting || isExportMode) {
                            showJsFilePicker = true
                        }
                        importTile(icon: "chevron.left.forwardslash.chevron.right", title: "粘贴脚本", subtitle: "源码 / 音源包", disabled: isImporting || isExportMode) {
                            pasteInput = ""
                            showPasteSheet = true
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)

                    if userApiManager.sources.isEmpty {
                        GlassCard(cornerRadius: 18) {
                            Text("尚未添加任何音源")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundColor(lx.textPrimary)
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: .infinity)
                                .padding(.horizontal, 20)
                                .padding(.vertical, 28)
                        }
                    } else {
                        ForEach(Array(userApiManager.sources.enumerated()), id: \.element.id) { index, source in
                            sourceCard(source: source, isTopPriority: index == 0)
                        }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 12)
                .padding(.bottom, bottomInset)
            }
        }
        .navigationTitle(isExportMode ? "已选 \(activeSelectedCount)/\(userApiManager.sources.count)" : "自定义音源管理")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(isExportMode)
        .onChange(of: showBundleExporter) { presented in
            if !presented {
                DispatchQueue.main.async {
                    if !showBundleExporter {
                        exportDocument = nil
                        pendingExportSummary = nil
                    }
                }
            }
        }
        .onDisappear {
            exportDocument = nil
            pendingExportSummary = nil
        }
        .onChange(of: userApiManager.sources.map(\.id)) { newIds in
            guard isExportMode else { return }
            let validSet = Set(newIds)
            if validSet.isEmpty {
                isExportMode = false
                selectedExportIds = []
                exportDocument = nil
                pendingExportSummary = nil
            } else {
                selectedExportIds = selectedExportIds.intersection(validSet)
            }
        }
        .toolbar {
            if isExportMode {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("取消") {
                        isExportMode = false
                        selectedExportIds = []
                        exportDocument = nil
                        pendingExportSummary = nil
                    }
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(lx.textPrimary)
                }
            }
            ToolbarItem(placement: .navigationBarTrailing) {
                if isExportMode {
                    HStack(spacing: 12) {
                        Button(allSelectedForExport ? "全不选" : "全选") {
                            if allSelectedForExport {
                                selectedExportIds = []
                            } else {
                                selectedExportIds = Set(userApiManager.sources.map(\.id))
                            }
                        }
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(lx.textSecondary)

                        Button("导出") {
                            let chosen = userApiManager.sources.filter { selectedExportIds.contains($0.id) }
                            switch LxScriptParser.buildExportBundle(sources: chosen) {
                            case .success(let bundle):
                                exportDocument = SourceBundleExportDocument(json: bundle.json)
                                exportFilename = LxScriptParser.defaultExportFileName()
                                pendingExportSummary = (bundle.exportedCount, bundle.skippedCount)
                                showBundleExporter = true
                            case .failure(let err):
                                onMessage(err.localizedDescription)
                            }
                        }
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(activeSelectedCount > 0 ? lx.accent : lx.textTertiary)
                        .disabled(activeSelectedCount == 0)
                    }
                } else if isImporting || isUpdatingAll {
                    ProgressView().tint(lx.accent)
                } else if !userApiManager.sources.isEmpty {
                    HStack(spacing: 12) {
                        Button {
                            guard !isUpdatingAll && !isImporting && testingIds.isEmpty && updatingIds.isEmpty else { return }
                            selectedExportIds = Set(userApiManager.sources.map(\.id))
                            isExportMode = true
                        } label: {
                            Image(systemName: "square.and.arrow.up")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundColor(lx.textSecondary)
                        }
                        .disabled(!testingIds.isEmpty || !updatingIds.isEmpty)
                        .accessibilityLabel("导出音源")

                        Button {
                            guard !isUpdatingAll && !isImporting && testingIds.isEmpty && updatingIds.isEmpty else { return }
                            isUpdatingAll = true
                            Task {
                                defer { isUpdatingAll = false }
                                let summary = await userApiManager.updateAllSources()
                                onMessage(summary.formatUserMessage())
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "arrow.clockwise")
                                Text("更新音源")
                            }
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(lx.accent)
                        }
                        .disabled(!testingIds.isEmpty || !updatingIds.isEmpty)
                    }
                }
            }
        }
        .fileImporter(
            isPresented: $showJsFilePicker,
            allowedContentTypes: [.javaScript, .json, .plainText, .data],
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case .success(let urls):
                guard !urls.isEmpty, !isImporting else { return }
                isImporting = true
                Task {
                    defer { isImporting = false }
                    let maxBytes = LxScriptParser.maxBundlePayloadBytes
                    let maxFiles = LxScriptParser.maxBundleScriptCount
                    let cappedUrls = Array(urls.prefix(maxFiles))
                    let overflowSkipped = max(0, urls.count - cappedUrls.count)

                    var importedOrder: [String] = []
                    var importedById: [String: UserApiSource] = [:]
                    var skippedTotal = overflowSkipped
                    var firstError: String?

                    for url in cappedUrls {
                        let fileReadResult: Result<String, Error> = await Task.detached(priority: .userInitiated) {
                            let accessed = url.startAccessingSecurityScopedResource()
                            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                            let values = try? url.resourceValues(forKeys: [.fileSizeKey])
                            if let size = values?.fileSize, size > maxBytes {
                                return .failure(NSError(
                                    domain: "SourceImport",
                                    code: -1,
                                    userInfo: [NSLocalizedDescriptionKey: "文件过大（超过 4 MB），请选择标准 .js 脚本或 .json 音源包"]
                                ))
                            }
                            do {
                                let data = try Data(contentsOf: url, options: .mappedIfSafe)
                                if data.count > maxBytes {
                                    return .failure(NSError(
                                        domain: "SourceImport",
                                        code: -1,
                                        userInfo: [NSLocalizedDescriptionKey: "文件过大（超过 4 MB），请选择标准 .js 脚本或 .json 音源包"]
                                    ))
                                }
                                if data.contains(0) {
                                    return .failure(NSError(
                                        domain: "SourceImport",
                                        code: -2,
                                        userInfo: [NSLocalizedDescriptionKey: "文件包含非文本二进制内容，请确认选择的是 UTF-8 编码 .js 脚本或 .json 音源包"]
                                    ))
                                }
                                guard let text = String(data: data, encoding: .utf8) else {
                                    return .failure(NSError(
                                        domain: "SourceImport",
                                        code: -3,
                                        userInfo: [NSLocalizedDescriptionKey: "无法读取该文件（请确认 UTF-8 编码）"]
                                    ))
                                }
                                return .success(text)
                            } catch {
                                return .failure(error)
                            }
                        }.value

                        switch fileReadResult {
                        case .success(let content):
                            let res = await userApiManager.importRawPayload(
                                content,
                                fallbackName: url.deletingPathExtension().lastPathComponent
                            )
                            switch res {
                            case .success(let batch):
                                for item in batch.imported {
                                    if importedById[item.id] == nil {
                                        importedOrder.append(item.id)
                                    }
                                    importedById[item.id] = item
                                }
                                skippedTotal += batch.skippedCount
                            case .failure(let err):
                                skippedTotal += 1
                                if firstError == nil {
                                    firstError = err.localizedDescription
                                }
                            }
                        case .failure(let err):
                            skippedTotal += 1
                            if firstError == nil {
                                firstError = err.localizedDescription
                            }
                        }
                    }

                    let finalImported = importedOrder.compactMap { importedById[$0] }
                    if !finalImported.isEmpty {
                        let summary = SourceImportBatchResult(imported: finalImported, skippedCount: skippedTotal)
                        onMessage(summary.formatUserMessage())
                    } else {
                        onMessage("导入失败：\(firstError ?? "未找到有效的音源脚本")")
                    }
                }
            case .failure(let err):
                onMessage("文件选择失败：\(err.localizedDescription)")
            }
        }
        .sheet(isPresented: $showUrlSheet) {
            NavigationStack {
                VStack(alignment: .leading, spacing: 12) {
                    Text("请输入有效的 http:// 或 https:// 洛雪 .js 脚本直链或 Melora .json 音源包链接。")
                        .font(.system(size: 13))
                        .foregroundColor(lx.textSecondary)

                    TextField("https://example.com/source.js", text: $urlInput)
                        .foregroundColor(lx.textPrimary)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .padding(12)
                        .background(lx.surfaceElevated)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(lx.hairline, lineWidth: 1))

                    Spacer()
                }
                .padding(18)
                .background(lx.background)
                .navigationTitle("在线链接导入")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { showUrlSheet = false }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("导入") {
                            guard !isImporting else { return }
                            let targetUrl = urlInput.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !targetUrl.isEmpty else { return }
                            showUrlSheet = false
                            isImporting = true
                            Task {
                                defer { isImporting = false }
                                let res = await userApiManager.importFromUrlPayload(targetUrl)
                                switch res {
                                case .success(let batch): onMessage(batch.formatUserMessage())
                                case .failure(let err): onMessage("导入失败：\(err.localizedDescription)")
                                }
                            }
                        }
                        .disabled(isImporting || urlInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
            .preferredColorScheme(lx.isDark ? .dark : .light)
            .presentationDetents([.height(260)])
            .presentationBackground(.ultraThinMaterial)
        }
        .sheet(isPresented: $showPasteSheet) {
            NavigationStack {
                VStack(alignment: .leading, spacing: 12) {
                    Text("将完整的洛雪 .js 自定义源脚本或 Melora JSON 音源包粘贴至下方。")
                        .font(.system(size: 13))
                        .foregroundColor(lx.textSecondary)

                    TextEditor(text: $pasteInput)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundColor(lx.textPrimary)
                        .scrollContentBackground(.hidden)
                        .padding(8)
                        .background(lx.surfaceElevated)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(lx.hairline, lineWidth: 1))
                }
                .padding(18)
                .background(lx.background)
                .navigationTitle("粘贴脚本或音源包")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { showPasteSheet = false }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("导入") {
                            guard !isImporting else { return }
                            let code = pasteInput
                            guard !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                            showPasteSheet = false
                            isImporting = true
                            Task {
                                defer { isImporting = false }
                                let res = await userApiManager.importRawPayload(code)
                                switch res {
                                case .success(let batch): onMessage(batch.formatUserMessage())
                                case .failure(let err): onMessage("导入失败：\(err.localizedDescription)")
                                }
                            }
                        }
                        .disabled(isImporting || pasteInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
            .preferredColorScheme(lx.isDark ? .dark : .light)
        }
        .alert(
            "删除音源",
            isPresented: Binding(
                get: { pendingDeleteSource != nil },
                set: { if !$0 { pendingDeleteSource = nil } }
            ),
            presenting: pendingDeleteSource
        ) { target in
            Button("取消", role: .cancel) {
                pendingDeleteSource = nil
            }
            Button("删除", role: .destructive) {
                pendingDeleteSource = nil
                Task {
                    await userApiManager.removeSource(id: target.id)
                    onMessage("已移除音源：\(target.name)")
                }
            }
        } message: { target in
            Text("确定要移除自定义音源「\(target.name)」吗？移除后需重新导入。")
        }
    }

    private func importTile(icon: String, title: String, subtitle: String, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            GlassCard(cornerRadius: 16) {
                VStack(alignment: .center, spacing: 6) {
                    Image(systemName: icon)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundColor(lx.accent)
                        .frame(width: 22, height: 22)
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(lx.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Text(subtitle)
                        .font(.system(size: 10))
                        .foregroundColor(lx.textTertiary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 88, maxHeight: .infinity)
                .padding(.horizontal, 8)
                .padding(.vertical, 12)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.55 : 1)
    }

    @ViewBuilder
    private func sourceCard(source: UserApiSource, isTopPriority: Bool) -> some View {
        let statusColor: Color = {
            switch source.status {
            case .ready: return lx.success
            case .initializing: return lx.warning
            case .error: return lx.danger
            case .idle: return lx.textTertiary
            }
        }()

        let statusText: String = {
            switch source.status {
            case .ready:
                if let err = source.errorMessage, !err.isEmpty { return err }
                if let ms = source.latencyMs { return "就绪 · \(ms)ms" }
                return "就绪"
            case .initializing: return "初始化中..."
            case .error: return source.errorMessage ?? "异常"
            case .idle: return "已停用"
            }
        }()

        let isSelected = selectedExportIds.contains(source.id)

        let card = GlassCard(cornerRadius: 18) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 10) {
                    if isExportMode {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 20))
                            .foregroundColor(isSelected ? lx.accent : lx.textTertiary)
                    }

                    Circle()
                        .fill(statusColor)
                        .frame(width: 9, height: 9)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(source.name)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundColor(lx.textPrimary)
                                .lineLimit(1)
                            SmallPillBadge(
                                text: LxScriptParser.formatVersionBadge(source.version),
                                color: lx.accent,
                                background: lx.accentSoft
                            )
                        }
                        Text("\(source.author) · \(statusText)")
                            .font(.system(size: 12))
                            .foregroundColor(source.status == .error ? lx.danger : lx.textSecondary)
                            .lineLimit(2)
                    }

                    Spacer()

                    if !isExportMode {
                        Toggle("", isOn: Binding(
                            get: { source.enabled },
                            set: { enabled in
                                Task { await userApiManager.toggleEnabled(id: source.id, enabled: enabled) }
                            }
                        ))
                        .labelsHidden()
                        .tint(lx.accent)
                    }
                }

                if !source.supportedPlatforms.isEmpty {
                    let sortedCodes = source.supportedPlatforms.keys.sorted()
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 42), spacing: 6)],
                        alignment: .leading,
                        spacing: 6
                    ) {
                        ForEach(sortedCodes, id: \.self) { code in
                            let label = MusicSource(rawValue: code.lowercased())?.shortLabel ?? code.uppercased()
                            SmallPillBadge(
                                text: label,
                                color: lx.textSecondary,
                                background: lx.hairline
                            )
                        }
                    }
                }

                if !isExportMode {
                    Divider().overlay(lx.hairline)

                    let isTesting = testingIds.contains(source.id)
                    let isUpdating = updatingIds.contains(source.id)

                    HStack(spacing: 14) {
                        if !isTopPriority {
                            actionButton(icon: "arrow.up", title: "优先", disabled: isUpdatingAll) {
                                Task { await userApiManager.movePriorityUp(id: source.id) }
                            }
                        }

                        actionButton(
                            icon: "speedometer",
                            title: isTesting ? "测速中..." : "测速",
                            disabled: !source.enabled || isTesting || isUpdating || isUpdatingAll
                        ) {
                            guard !testingIds.contains(source.id) && !updatingIds.contains(source.id) else { return }
                            testingIds.insert(source.id)
                            Task {
                                defer { testingIds.remove(source.id) }
                                let res = await userApiManager.testSourceHealth(id: source.id)
                                switch res {
                                case .success(let ms): onMessage("\(source.name) 解析可用 (\(ms)ms)")
                                case .failure(let err): onMessage("\(source.name) 测试失败：\(err.localizedDescription)")
                                }
                            }
                        }

                        if !SourceUrlUtils.buildUpdateCandidateUrls(source.sourceUrl).isEmpty {
                            actionButton(
                                icon: "arrow.clockwise",
                                title: isUpdating ? "检查中..." : "更新",
                                disabled: isUpdating || isTesting || isUpdatingAll
                            ) {
                                guard !updatingIds.contains(source.id) && !testingIds.contains(source.id) else { return }
                                updatingIds.insert(source.id)
                                Task {
                                    defer { updatingIds.remove(source.id) }
                                    let res = await userApiManager.updateSingleSource(id: source.id)
                                    if res.updated {
                                        onMessage("\(res.sourceName) 已更新至 \(LxScriptParser.formatVersionBadge(res.newVersion))")
                                    } else if res.alreadyLatest {
                                        onMessage("\(res.sourceName) 已是最新版本")
                                    } else {
                                        onMessage(res.errorMessage ?? "更新失败")
                                    }
                                }
                            }
                        }

                        Spacer()

                        Button(role: .destructive) {
                            pendingDeleteSource = source
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 14))
                                .foregroundColor(lx.danger.opacity(0.85))
                                .frame(width: 30, height: 30)
                        }
                        .buttonStyle(.plain)
                        .disabled(isUpdatingAll)
                    }
                }
            }
            .padding(14)
        }
        if isExportMode {
            card
                .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .onTapGesture {
                    if selectedExportIds.contains(source.id) {
                        selectedExportIds.remove(source.id)
                    } else {
                        selectedExportIds.insert(source.id)
                    }
                }
        } else {
            card
        }
    }

    private func actionButton(icon: String, title: String, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                Text(title)
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundColor(lx.textSecondary)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }
}
