import SwiftUI
import CoreText

struct QuickNoteTodoConversionSheet: View {
    @Environment(DataStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let projectId: UUID
    let initialTitle: String
    let initialNote: String
    let firstImageAttachment: QuickNoteAttachment?
    let onCommit: @MainActor (SiteTodo) async throws -> Void

    @State private var title: String
    @State private var owner: String
    @State private var noteText: String
    @State private var priority: TodoPriority = .medium
    @State private var issueType: TodoIssueType = .general
    @State private var dueDate = Date()
    @State private var includeFirstPhoto: Bool
    @State private var isSaving = false
    @State private var errorMessage = ""

    init(
        projectId: UUID,
        initialTitle: String,
        initialNote: String,
        firstImageAttachment: QuickNoteAttachment?,
        prefill: QuickNoteParsedTodo? = nil,
        onCommit: @escaping @MainActor (SiteTodo) async throws -> Void
    ) {
        self.projectId = projectId
        self.initialTitle = initialTitle
        self.initialNote = initialNote
        self.firstImageAttachment = firstImageAttachment
        self.onCommit = onCommit
        _title = State(initialValue: prefill?.title.isEmpty == false ? (prefill?.title ?? initialTitle) : initialTitle)
        _owner = State(initialValue: prefill?.owner ?? "")
        _noteText = State(initialValue: initialNote)
        _priority = State(initialValue: prefill?.priority ?? .medium)
        _issueType = State(initialValue: prefill?.issueType ?? .general)
        _dueDate = State(initialValue: prefill?.dueDate ?? Date())
        _includeFirstPhoto = State(initialValue: firstImageAttachment != nil)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(AppLocalization.string("待办信息")) {
                    TextField(AppLocalization.string("标题"), text: $title)
                    TextField(AppLocalization.string("负责人"), text: $owner)
                    Picker(AppLocalization.string("优先级"), selection: $priority) {
                        ForEach(TodoPriority.allCases, id: \.self) { item in
                            Text(item.displayName).tag(item)
                        }
                    }
                    Picker(AppLocalization.string("问题类型"), selection: $issueType) {
                        ForEach(TodoIssueType.allCases, id: \.self) { item in
                            Text(item.displayName).tag(item)
                        }
                    }
                    DatePicker(AppLocalization.string("截止日期"), selection: $dueDate, displayedComponents: .date)
                }
                Section(AppLocalization.string("备注")) {
                    TextField(AppLocalization.string("补充说明"), text: $noteText, axis: .vertical)
                        .lineLimit(3 ... 8)
                }
                if let attachment = firstImageAttachment {
                    Section(AppLocalization.string("附件")) {
                        Toggle(AppLocalization.string("quick_note_todo_attach_photo"), isOn: $includeFirstPhoto)
                        Text(attachment.displayName)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                if !errorMessage.isEmpty {
                    Section {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(Color.appRisk)
                    }
                }
            }
            .disabled(isSaving)
            .interactiveDismissDisabled(isSaving)
            .navigationTitle(AppLocalization.string("转为现场待办"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppLocalization.string("取消")) { dismiss() }.disabled(isSaving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(AppLocalization.string("保存")) { saveTodo() }
                        .disabled(isSaving || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func saveTodo() {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else { return }
        guard store.canEditBusinessData else {
            errorMessage = AppLocalization.string("本地数据尚未安全加载或正在恢复，已暂停保存。")
            return
        }
        let epoch = store.persistenceEpoch
        isSaving = true
        Task { @MainActor in
            defer { isSaving = false }
            var beforePhotoFileName: String?
            if includeFirstPhoto, let attachment = firstImageAttachment {
                guard let data = await QuickNoteAttachmentStorage.dataAsync(for: attachment.fileName),
                      store.canEditBusinessData, epoch == store.persistenceEpoch else {
                    errorMessage = AppLocalization.string("照片加载失败")
                    return
                }
                do {
                    beforePhotoFileName = try PhotoStorage.saveOrThrow(
                        original: data,
                        fileName: "todo-qn-\(UUID().uuidString).jpg"
                    )
                } catch {
                    errorMessage = error.localizedDescription
                    return
                }
            }
            let todo = SiteTodo(
                title: trimmedTitle,
                owner: owner.trimmingCharacters(in: .whitespacesAndNewlines),
                dueDate: .day(CalendarDay(date: dueDate)),
                priority: priority,
                issueType: issueType,
                rectificationBeforePhotoFileName: beforePhotoFileName,
                note: noteText.trimmingCharacters(in: .whitespacesAndNewlines),
                projectId: projectId
            )
            do {
                guard epoch == store.persistenceEpoch else { throw BusinessWorkflowError.staleSource }
                try await onCommit(todo)
                dismiss()
            } catch {
                if let beforePhotoFileName, epoch == store.persistenceEpoch {
                    DataStoreDeferredFileCleanup.photoFiles(
                        store.unreferencedPhotos([beforePhotoFileName]), summary: "quickNote.todo.rollback"
                    )?.perform()
                }
                errorMessage = error.localizedDescription
            }
        }
    }
}

extension QuickNoteEditSheet {
    func convertToTodo() {
        guard projectId != nil else { return showNeedProject() }
        showTodoDraft = true
    }

    func convertToDailyLog() {
        guard projectId != nil else { return showNeedProject() }
        dailyLogPreparationTask?.cancel()
        isPreparingDailyLogDraft = true
        dailyLogPreparationTask = Task {
            guard let seedPhotos = await buildDailyLogSeedPhotos() else {
                if !Task.isCancelled {
                    isPreparingDailyLogDraft = false
                    dailyLogPreparationTask = nil
                    showMessage(AppLocalization.string("照片加载失败"))
                }
                return
            }
            guard !Task.isCancelled else { return }
            await MainActor.run {
                preparedDailyLogSeedPhotos = seedPhotos
                isPreparingDailyLogDraft = false
                showDailyLogDraft = true
                dailyLogPreparationTask = nil
            }
        }
    }

    func buildDailyLogSeedPhotos() async -> [DailyLogSeedPhoto]? {
        let candidates = attachments.filter { [.photo, .drawing].contains($0.attachmentKind) }.prefix(6)
        let seedNote = String(
            format: AppLocalization.string("来源: 随手记\n记录时间: %@"),
            Formatters.displayDateText(note.createdAt)
        )
        let capturedAt = Formatters.parseDateOrDateTime(note.createdAt)
        var seedPhotos: [DailyLogSeedPhoto] = []
        for attachment in candidates {
            guard !Task.isCancelled else { break }
            guard let data = await QuickNoteAttachmentStorage.dataAsync(for: attachment.fileName) else { return nil }
            seedPhotos.append(
                DailyLogSeedPhoto(
                    data: data,
                    note: seedNote,
                    tag: .general,
                    capturedAt: capturedAt
                )
            )
        }
        return seedPhotos
    }

    func convertToProjectDocument() {
        guard let projectId else { return showNeedProject() }
        guard store.canEditBusinessData, !isPreparingProjectDocument else { return }
        let epoch = store.persistenceEpoch
        let imageNames = attachments.filter { [.photo, .drawing].contains($0.attachmentKind) }.map(\.fileName)
        let projectName = projects.first { $0.id == projectId }?.name
        let text = currentText.isEmpty ? updatedNote.title : currentText
        isPreparingProjectDocument = true
        projectDocumentGenerationTask = Task {
            defer {
                isPreparingProjectDocument = false
                projectDocumentGenerationTask = nil
            }
            let render = Task.detached(priority: .userInitiated) {
                Self.makeProjectDocumentPDF(projectName: projectName, text: text, imageNames: imageNames)
            }
            let result = await withTaskCancellationHandler { await render.value } onCancel: { render.cancel() }
            guard !Task.isCancelled else { return }
            guard let result else { return showMessage(AppLocalization.string("照片加载失败")) }
            do {
                try store.requireBusinessWritesAllowed()
                guard epoch == store.persistenceEpoch else { throw BusinessWorkflowError.staleSource }
                try await saveProjectDocument(data: result.data, pageCount: result.pageCount, projectID: projectId)
                markConverted(.document)
                showMessage(AppLocalization.string("已生成项目资料 PDF。"))
            } catch {
                showMessage(String(format: AppLocalization.string("项目资料生成失败：%@"), error.localizedDescription))
            }
        }
    }

    private func saveProjectDocument(data: Data, pageCount: Int, projectID: UUID) async throws {
        let epoch = store.persistenceEpoch
        let fileName = try ProjectDocumentStorage.savePDFOrThrow(data: data, projectId: projectID)
        let document = ProjectDocument(
            projectId: projectID,
            title: updatedNote.title.isEmpty ? AppLocalization.string("随手记资料") : updatedNote.title,
            category: .constructionRecord, fileName: fileName, fileType: "pdf",
            pageCount: pageCount, note: AppLocalization.string("由随手记转入")
        )
        do {
            try await store.commitQuickNoteConversion(
                [document], noteID: note.id, projectID: projectID,
                current: { store.projectDocuments }, append: store.appendProjectDocument,
                remove: { store.removeProjectDocuments(ids: $0) }
            )
        } catch {
            let key = AttachmentStoragePath.comparisonKey(fileName)
            if epoch == store.persistenceEpoch,
               !store.projectDocuments.contains(where: { AttachmentStoragePath.comparisonKey($0.fileName) == key }) {
                DataStoreDeferredFileCleanup.projectDocumentFiles([fileName], summary: "quickNote.document.rollback")?.perform()
            }
            throw error
        }
    }

    func convertToFinancialMemo() {
        guard projectId != nil else { return showNeedProject() }
        showFinancialDraft = true
    }

    var currentText: String {
        content.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func showNeedProject() {
        showMessage(AppLocalization.string("请先关联工程。"))
    }

    func showMessage(_ message: String) {
        alertMessage = message
        showAlert = true
    }

    nonisolated static func makeProjectDocumentPDF(projectName: String?, text: String, imageNames: [String]) -> (data: Data, pageCount: Int)? {
        let page = CGRect(x: 0, y: 0, width: 595, height: 842)
        let margin: CGFloat = 36
        let renderer = UIGraphicsPDFRenderer(bounds: page)
        var totalPages = 1
        var missingImage = false
        let data = renderer.pdfData { context in
            context.beginPage()
            var y = margin
            y = drawText(AppLocalization.string("随手记资料"), atY: y, font: .boldSystemFont(ofSize: 22), page: page, margin: margin, context: context, pageCount: &totalPages)
            y = drawText(String(format: AppLocalization.string("生成时间: %@"), Formatters.displayNow()), atY: y + 8, font: .systemFont(ofSize: 11), color: UIColor(white: 0.35, alpha: 1), page: page, margin: margin, context: context, pageCount: &totalPages)
            if let projectName {
                y = drawText(String(format: AppLocalization.string("关联工程: %@"), projectName), atY: y + 4, font: .systemFont(ofSize: 11), color: UIColor(white: 0.35, alpha: 1), page: page, margin: margin, context: context, pageCount: &totalPages)
            }
            y = drawText(text, atY: y + 18, font: .systemFont(ofSize: 14), page: page, margin: margin, context: context, pageCount: &totalPages)
            for name in imageNames {
                guard !Task.isCancelled else { return }
                let drawn = autoreleasepool {
                    guard let url = try? QuickNoteAttachmentStorage.validatedFileURL(for: name),
                          let image = ImageDownsampleService.downsampledImage(at: url, maxPixelSize: 1600),
                          image.size.width > 0, image.size.height > 0 else { return false }
                    let ratio = min((page.width - margin * 2) / image.size.width, 220 / image.size.height, 1)
                    let size = CGSize(width: image.size.width * ratio, height: image.size.height * ratio)
                    if y + 12 + size.height > page.height - margin {
                        context.beginPage()
                        totalPages += 1
                        y = margin
                    }
                    image.draw(in: CGRect(x: margin, y: y + 12, width: size.width, height: size.height))
                    y += size.height + 22
                    return true
                }
                if !drawn {
                    missingImage = true
                    return
                }
            }
        }
        guard !missingImage, !Task.isCancelled else { return nil }
        return (data, totalPages)
    }

    nonisolated static func drawText(
        _ text: String,
        atY y: CGFloat,
        font: UIFont,
        color: UIColor = .black,
        page: CGRect,
        margin: CGFloat,
        context: UIGraphicsPDFRendererContext,
        pageCount: inout Int
    ) -> CGFloat {
        let attributed = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
        let typesetter = CTTypesetterCreateWithAttributedString(attributed)
        let width = Double(page.width - margin * 2)
        var currentY = y
        var index = 0
        while index < attributed.length, !Task.isCancelled {
            let length = CTTypesetterSuggestLineBreak(typesetter, index, width)
            let count = length > 0 ? length : (text as NSString).rangeOfComposedCharacterSequence(at: index).length
            let range = CFRange(location: index, length: count)
            let line = CTTypesetterCreateLine(typesetter, range)
            var ascent: CGFloat = 0
            var descent: CGFloat = 0
            var leading: CGFloat = 0
            CTLineGetTypographicBounds(line, &ascent, &descent, &leading)
            let height = ceil(max(font.lineHeight, ascent + descent + leading))
            if currentY > margin && currentY + height > page.height - margin {
                context.beginPage()
                pageCount += 1
                currentY = margin
            }
            let graphics = context.cgContext
            graphics.saveGState()
            graphics.textMatrix = .identity
            graphics.translateBy(x: margin, y: currentY + ascent)
            graphics.scaleBy(x: 1, y: -1)
            graphics.textPosition = .zero
            CTLineDraw(line, graphics)
            graphics.restoreGState()
            currentY += height + 2
            index += range.length
        }
        return currentY
    }
}
