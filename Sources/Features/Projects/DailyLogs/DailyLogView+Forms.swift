import SwiftUI
import PhotosUI
import UIKit

extension DailyLogView {
    var addLogForm: some View {
        AppBusinessFormSheet(
            title: AppLocalization.string("写日志"),
            isPrimaryActionDisabled: !canSaveLog,
            onCancel: {
                guard !photoImportSession.processingCapture else { return }
                dictation.stop()
                persistComposerDraft()
                if draftError == nil || !draftLoaded { closeComposer() }
            },
            onPrimaryAction: {
                save()
            }
        ) {
                draftStatusSection
                if composer.hasDraftContent || draftError != nil || store.dailyLogs.contains(where: { $0.id == draftRecordID }) {
                    Button(AppLocalization.string("丢弃草稿"), role: .destructive) { showDiscardLogDraft = true }
                        .accessibilityIdentifier("daily-log-discard-draft")
                        .disabled(dictation.isBusy)
                }
                if let previous = previousProjectLog {
                    Section {
                        Button {
                            composer.reuse(previous)
                            AppHaptics.impact()
                        } label: {
                            Label(AppLocalization.string("沿用该工程上一条日志"), systemImage: "doc.on.doc")
                        }
                        .accessibilityIdentifier("daily-log-reuse-previous")
                        .disabled(!draftLoaded || dictation.isBusy || (!composer.content.isEmpty && !composer.workers.isEmpty && !composer.confirmer.isEmpty))
                    } footer: {
                        Text(AppLocalization.string("仅补齐空白的施工内容、人数和确认人。"))
                    }
                }
                Section(AppLocalization.string("基础信息")) {
                    DatePicker(AppLocalization.string("日期"), selection: $composer.date.daySelection, displayedComponents: .date)
                    weatherField(selection: $composer.weather)
                    TextField(AppLocalization.string("人数"), text: $composer.workers)
                        .keyboardType(.decimalPad)
                    if isWorkersInputInvalid(composer.workers) {
                        Text(AppLocalization.string("dailylog.workers.invalidHint"))
                            .font(.caption)
                            .foregroundStyle(Color.appRisk)
                    }
                    DraftProjectPicker(
                        label: AppLocalization.string("选择工程"), unassigned: AppLocalization.string("无归属"),
                        projects: store.projects, selected: composer.projectId, hasContent: composer.hasDraftContent,
                        canCopy: { !businessDraftStore.hasDraft(.daily(projectID: $0)) },
                        select: switchComposerDraftScope
                    )
                    .disabled(!draftLoaded || dictation.isBusy || photoImportSession.isImporting)
                }
                Section(AppLocalization.string("施工内容")) {
                    Menu(AppLocalization.string("套用内容模板")) {
                        ForEach(contentTemplates, id: \.self) { tpl in
                            Button(tpl) { composer.content = tpl }
                        }
                    }
                    if !store.templates.filter({ $0.category == .dailyLog }).isEmpty {
                        Menu(AppLocalization.string("套用我的日志模板")) {
                            ForEach(store.templates.filter { $0.category == .dailyLog }) { template in
                                Button(template.name) { applyDailyLogTemplate(template) }
                            }
                        }
                    }
                    TextField(AppLocalization.string("内容"), text: $composer.content, axis: .vertical)
                        .lineLimit(3...6)
                        .accessibilityIdentifier("daily-log-compose-content")
                        .dictationInput(dictation, field: "log-content", title: AppLocalization.string("内容"), text: $composer.content)
                }
                Section(AppLocalization.string("安全与材料")) {
                    Menu(AppLocalization.string("套用安全模板")) {
                        ForEach(safetyTemplates, id: \.self) { tpl in
                            Button(tpl) { composer.safety = tpl }
                        }
                    }
                    TextField(AppLocalization.string("安全事项"), text: $composer.safety, axis: .vertical)
                        .lineLimit(2...4)
                        .dictationInput(dictation, field: "log-safety", title: AppLocalization.string("安全事项"), text: $composer.safety)
                    Menu(AppLocalization.string("套用材料模板")) {
                        ForEach(materialTemplates, id: \.self) { tpl in
                            Button(tpl) { composer.materials = tpl }
                        }
                    }
                    TextField(AppLocalization.string("材料进场"), text: $composer.materials, axis: .vertical)
                        .lineLimit(2...4)
                        .dictationInput(dictation, field: "log-materials", title: AppLocalization.string("材料进场"), text: $composer.materials)
                }
                Section(AppLocalization.string("计划与质量")) {
                    Button {
                        composer.tomorrowPlan = generateTomorrowPlanFromTodos(for: composer.projectId)
                    } label: {
                        Label(AppLocalization.string("从今日待办生成明日计划"), systemImage: "wand.and.stars")
                    }
                    TextField(AppLocalization.string("明日计划"), text: $composer.tomorrowPlan, axis: .vertical)
                        .lineLimit(2...4)
                        .dictationInput(dictation, field: "log-tomorrowPlan", title: AppLocalization.string("明日计划"), text: $composer.tomorrowPlan)
                    TextField(AppLocalization.string("质量问题"), text: $composer.qualityIssue, axis: .vertical)
                        .lineLimit(2...4)
                        .dictationInput(dictation, field: "log-qualityIssue", title: AppLocalization.string("质量问题"), text: $composer.qualityIssue)
                    TextField(AppLocalization.string("整改记录"), text: $composer.rectification, axis: .vertical)
                        .lineLimit(2...4)
                        .dictationInput(dictation, field: "log-rectification", title: AppLocalization.string("整改记录"), text: $composer.rectification)
                    TextField(AppLocalization.string("现场确认人"), text: $composer.confirmer)
                        .dictationInput(dictation, field: "log-confirmer", title: AppLocalization.string("现场确认人"), text: $composer.confirmer, singleLine: true)
                }
                ConstructionMethodPickerSection(methods: store.constructionMethods, selection: $composer.linkedMethodIDs)
                DailyLogWatermarkPhotoSection(
                    cameraPhotoTag: $composer.cameraPhotoTag,
                    selectedPhotos: $composer.selectedPhotos,
                    photoDrafts: $composer.photoDrafts,
                    isImporting: photoImportSession.isImporting,
                    onOpenCamera: { composer.showLogCamera = true }
                )
                .disabled(dictation.isBusy)
        }
        .disabled(isSavingLog)
        .interactiveDismissDisabled(isSavingLog || draftError != nil || dictation.isBusy || photoImportSession.processingCapture)
        .onChange(of: draftScenePhase) { _, phase in if phase == .background { dictation.stop() } }
        .onDisappear { dictation.stop() }
        .confirmationDialog(AppLocalization.string("丢弃草稿？"), isPresented: $showDiscardLogDraft, titleVisibility: .visible) {
            Button(AppLocalization.string("丢弃草稿"), role: .destructive) { discardComposerDraft() }
        }
        .onChange(of: composer.selectedPhotos) { _, newItems in
            importSelectedPhotos(newItems)
        }
        .sheet(isPresented: $composer.showLogCamera) {
            ImagePickerView(
                sourceType: .camera,
                onPickedWithTimestamp: { image, capturedAt in
                    appendCameraPhoto(image, capturedAt: capturedAt)
                },
                onPicked: { image in
                    appendCameraPhoto(image, capturedAt: Date())
                }
            )
        }
    }

    func canSaveEditedLog(_ session: DailyLogEditSession) -> Bool {
        session.isReady && !isSavingLog && !dictation.isBusy
            && !session.fields.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !isWorkersInputInvalid(session.fields.workers)
    }

    func editLogForm(_ session: DailyLogEditSession) -> some View {
        AppBusinessFormSheet(
            title: AppLocalization.string("编辑日志"),
            isPrimaryActionDisabled: !canSaveEditedLog(session),
            onCancel: {
                dictation.stop()
                guard session === editSession else { return }
                persistEditorDraft()
                if session.errorMessage == nil || !session.isReady { editSession = nil }
            },
            onPrimaryAction: {
                saveEditedLog(session)
            }
        ) {
            editDraftStatus(session)
            editBasicInformation(session)
            editConstructionDetails(session)
        }
        .disabled(isSavingLog)
        .interactiveDismissDisabled(isSavingLog || session.errorMessage != nil || dictation.isBusy)
        .onChange(of: draftScenePhase) { _, phase in if phase == .background { dictation.stop() } }
        .onDisappear { dictation.stop() }
    }

    @ViewBuilder
    private func editDraftStatus(_ session: DailyLogEditSession) -> some View {
        Section {
            if let editorDraftError = session.errorMessage {
                Text(editorDraftError).foregroundStyle(Color.appRisk)
            } else {
                Text(AppLocalization.string("自动保留草稿，关闭后可继续填写。")).foregroundStyle(.secondary)
            }
            if isSavingLog { ProgressView(AppLocalization.string("正在保存，请稍候…")) }
        }
        if session.hasPendingDraft {
            Section(AppLocalization.string("发现未完成的编辑草稿")) {
                Text(AppLocalization.string("恢复草稿只会填入表单；请核对当前记录后再保存。"))
                Button(AppLocalization.string("恢复草稿")) {
                    session.restoreDraft(from: store.dailyLogs)
                }
                Button(AppLocalization.string("丢弃草稿"), role: .destructive) {
                    session.discardDraft()
                }
            }
        }
    }

    private func editBasicInformation(_ session: DailyLogEditSession) -> some View {
        @Bindable var editor = session
        return Section(AppLocalization.string("基础信息")) {
            DatePicker(AppLocalization.string("日期"), selection: $editor.fields.date.daySelection, displayedComponents: .date)
            weatherField(selection: $editor.fields.weather)
            TextField(AppLocalization.string("人数"), text: $editor.fields.workers)
                .keyboardType(.decimalPad)
            if isWorkersInputInvalid(editor.fields.workers) {
                Text(AppLocalization.string("dailylog.workers.invalidHint"))
                    .font(.caption)
                    .foregroundStyle(Color.appRisk)
            }
            Picker(AppLocalization.string("选择工程"), selection: $editor.fields.projectId) {
                Text(AppLocalization.string("无归属")).tag(nil as UUID?)
                ForEach(store.projects) { p in Text(p.name).tag(p.id as UUID?) }
            }
            .disabled(dictation.isBusy)
        }
    }

    @ViewBuilder
    private func editConstructionDetails(_ session: DailyLogEditSession) -> some View {
        @Bindable var editor = session
        Section(AppLocalization.string("施工内容")) {
            TextField(AppLocalization.string("内容"), text: $editor.fields.content, axis: .vertical)
                .lineLimit(3...6)
                .dictationInput(dictation, field: "log-content", title: AppLocalization.string("内容"), text: $editor.fields.content)
        }
        Section(AppLocalization.string("安全与材料")) {
            TextField(AppLocalization.string("安全事项"), text: $editor.fields.safety, axis: .vertical)
                .lineLimit(2...4)
                .dictationInput(dictation, field: "log-safety", title: AppLocalization.string("安全事项"), text: $editor.fields.safety)
            TextField(AppLocalization.string("材料进场"), text: $editor.fields.materials, axis: .vertical)
                .lineLimit(2...4)
                .dictationInput(dictation, field: "log-materials", title: AppLocalization.string("材料进场"), text: $editor.fields.materials)
        }
        Section(AppLocalization.string("计划与质量")) {
            Button {
                editor.fields.tomorrowPlan = generateTomorrowPlanFromTodos(for: editor.fields.projectId)
            } label: {
                Label(AppLocalization.string("从今日待办生成明日计划"), systemImage: "wand.and.stars")
            }
            TextField(AppLocalization.string("明日计划"), text: $editor.fields.tomorrowPlan, axis: .vertical)
                .lineLimit(2...4)
                .dictationInput(dictation, field: "log-tomorrowPlan", title: AppLocalization.string("明日计划"), text: $editor.fields.tomorrowPlan)
            TextField(AppLocalization.string("质量问题"), text: $editor.fields.qualityIssue, axis: .vertical)
                .lineLimit(2...4)
                .dictationInput(dictation, field: "log-qualityIssue", title: AppLocalization.string("质量问题"), text: $editor.fields.qualityIssue)
            TextField(AppLocalization.string("整改记录"), text: $editor.fields.rectification, axis: .vertical)
                .lineLimit(2...4)
                .dictationInput(dictation, field: "log-rectification", title: AppLocalization.string("整改记录"), text: $editor.fields.rectification)
            TextField(AppLocalization.string("现场确认人"), text: $editor.fields.confirmer)
                .dictationInput(dictation, field: "log-confirmer", title: AppLocalization.string("现场确认人"), text: $editor.fields.confirmer, singleLine: true)
        }
        ConstructionMethodPickerSection(methods: store.constructionMethods, selection: $editor.fields.linkedMethodIDs)
    }

    @ViewBuilder
    func weatherField(selection: Binding<String>) -> some View {
        Picker(AppLocalization.string("天气"), selection: selection) {
            Text(AppLocalization.string("待填写")).tag("")
            ForEach(weatherOptions, id: \.self) { option in
                Text(AppLocalization.string(String.LocalizationValue(option))).tag(option)
            }
            if !selection.wrappedValue.isEmpty, !weatherOptions.contains(selection.wrappedValue) {
                Text(selection.wrappedValue).tag(selection.wrappedValue)
            }
        }
        .accessibilityIdentifier("daily-log-weather-picker")
        .accessibilityValue(selection.wrappedValue.isEmpty ? AppLocalization.string("待填写") : AppLocalization.string(String.LocalizationValue(selection.wrappedValue)))
        if selection.wrappedValue.isEmpty {
            Text(AppLocalization.string("请按日志日期的现场实况选择天气；未选择时将留空保存。"))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    var previousProjectLog: DailyLog? {
        guard let project = composer.projectId, let day = composer.date.date(),
              let end = Calendar.current.dateInterval(of: .day, for: day)?.end else { return nil }
        var result: DailyLog?
        var lastDate = Date.distantPast
        for log in store.dailyLogs where log.projectId == project {
            guard let date = log.date.date(), date < end, date > lastDate else { continue }
            result = log
            lastDate = date
        }
        return result
    }

    func isWorkersInputInvalid(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && !InputValidator.nonNegativeNumber(trimmed)
    }

    var canSaveLog: Bool {
        let contentReady = !composer.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let workersReady = !isWorkersInputInvalid(composer.workers)
        return !dictation.isBusy && contentReady && workersReady && !photoImportSession.isImporting && !isSavingLog && draftLoaded && !store.dailyLogs.contains(where: { $0.id == draftRecordID })
    }
}
