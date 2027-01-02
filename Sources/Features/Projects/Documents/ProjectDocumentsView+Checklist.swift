import SwiftUI

extension ProjectDocumentsView {
    var checklistSnapshot: DocumentArchiveChecklistSnapshot {
        DocumentArchiveChecklistSnapshot(
            documents: documents,
            requiredCategories: requiredCategories
        )
    }

    var recommendedStage: ProjectDocumentRecommendationStage {
        ProjectDocumentCategory.recommendedStage(for: project, progressTasks: progressTasks)
    }

    private var savedDocumentChecklistTemplates: [ProjectDocumentChecklistTemplate] {
        ProjectDocumentChecklistTemplate.customTemplates(from: store.templates)
    }

    private var missingRecommendedCategories: [ProjectDocumentCategory] {
        let enabledCategories = Set(checklistSnapshot.requiredCategories)
        return ProjectDocumentCategory
            .recommendedConstructionArchiveRequirements(for: recommendedStage)
            .filter { !enabledCategories.contains($0) }
    }

    var primaryDocumentCategoryForEmptyAction: ProjectDocumentCategory {
        missingRecommendedCategories.first
            ?? checklistSnapshot.items.first(where: { $0.documentCount == 0 })?.category
            ?? .receipt
    }

    private var outsideTemplateChecklistItems: [DocumentArchiveChecklistItem] {
        let enabledCategories = Set(checklistSnapshot.requiredCategories)
        return outsideTemplateCategoryOrder(enabledCategories: enabledCategories).compactMap { category in
            let categoryDocuments = documents.filter { $0.category == category }
            guard !categoryDocuments.isEmpty else { return nil }
            return DocumentArchiveChecklistItem(category: category, documents: categoryDocuments)
        }
    }

    private var outsideTemplateDocumentCount: Int {
        outsideTemplateChecklistItems.reduce(0) { $0 + $1.documentCount }
    }

    func inspectFiles(key: ProjectFileScanKey) async {
        let files = ProjectFileCollectionSnapshot(projectId: key.projectID, projectStore: store.projectStore)
        let task = Task.detached(priority: .utility) { [project] in
            ProjectDocumentDeliveryInspection(
                project: project, documents: files.documents, drawings: files.drawings,
                logs: files.logs, quickNotes: files.quickNotes, todos: files.todos
            )
        }
        let result = await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
        guard !Task.isCancelled, store.projectStore.fileSearchVersion == key.version else { return }
        inspectedFiles = (key, result)
    }

    var checklistSection: some View {
        let snapshot = checklistSnapshot
        let key = ProjectFileScanKey(projectID: project.id, version: store.projectStore.fileSearchVersion)
        let inspection = inspectedFiles?.key == key ? inspectedFiles?.result : nil
        return Section(AppLocalization.string("资料清单")) {
            VStack(alignment: .leading, spacing: AppSpacing.tight) {
                HStack(alignment: .firstTextBaseline) {
                    Label(
                        String(format: AppLocalization.string("覆盖 %lld/%lld 类"), Int64(snapshot.coveredCount), Int64(snapshot.requiredCount)),
                        systemImage: "checklist"
                    )
                    .font(.callout.weight(.semibold))
                    Spacer()
                    Text(snapshot.statusLine)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(snapshot.hasAttention ? Color.appWarning : Color.appSuccess)
                }
                ProgressView(
                    value: Double(snapshot.coveredCount),
                    total: Double(max(snapshot.requiredCount, 1))
                )
                HStack(spacing: AppSpacing.normal) {
                    Text(String(format: AppLocalization.string("缺项 %lld"), Int64(snapshot.missingCount)))
                    Text(String(format: AppLocalization.string("待处理 %lld"), Int64(snapshot.actionCount)))
                    Text(String(format: AppLocalization.string("已归档 %lld"), Int64(snapshot.archivedDocumentCount)))
                    if outsideTemplateDocumentCount > 0 {
                        Text(String(format: AppLocalization.string("模板外 %lld"), Int64(outsideTemplateDocumentCount)))
                    }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
                if snapshot.legacyDocumentCount > 0 {
                    Text(String(format: AppLocalization.string("旧类资料 %lld 份待细分"), Int64(snapshot.legacyDocumentCount)))
                        .font(.caption2)
                        .foregroundStyle(Color.appWarning)
                }
                HStack(spacing: AppSpacing.tight) {
                    checklistTemplateMenu
                    Button {
                        beginSaveCurrentChecklistTemplate()
                    } label: {
                        Label(AppLocalization.string("保存为模板"), systemImage: "tray.and.arrow.down.fill")
                    }
                    .buttonStyle(.bordered)
                }
                .font(.caption.weight(.semibold))
                if !missingRecommendedCategories.isEmpty {
                    ProjectDocumentStageRecommendationCard(
                        stageDisplayName: recommendedStage.displayName,
                        missingCategories: missingRecommendedCategories
                    ) {
                        applyStageRecommendation(missingRecommendedCategories)
                    }
                }
                if !missingChecklistItemsWithoutOpenTodo(snapshot.items).isEmpty {
                    Button {
                        createMissingDocumentTodos(from: snapshot.items)
                    } label: {
                        Label(AppLocalization.string("生成缺项待办"), systemImage: "checklist.checked")
                    }
                    .buttonStyle(.bordered)
                    .font(.caption.weight(.semibold))
                }
                if let inspection, !remediationTodoDraftsWithoutOpenTodo(inspection.remediationTodoDrafts).isEmpty {
                    Button {
                        createDeliveryInspectionTodos(from: inspection)
                    } label: {
                        Label(AppLocalization.string("生成体检整改待办"), systemImage: "wrench.and.screwdriver.fill")
                    }
                    .buttonStyle(.bordered)
                    .font(.caption.weight(.semibold))
                }
            }

            ForEach(snapshot.items) { item in
                HStack(spacing: AppSpacing.tight) {
                    Button {
                        categoryFilter = DocumentCategoryFilter(category: item.category)
                    } label: {
                        ProjectDocumentChecklistRowView(item: item)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)

                    Button {
                        onScanCategory(item.category)
                    } label: {
                        Image(systemName: "plus.circle.fill")
                            .font(.title3)
                            .foregroundStyle(Color.appPrimaryAction)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(String(format: AppLocalization.string("补录%@"), item.category.displayName))
                }
            }

            if !outsideTemplateChecklistItems.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Label(
                        String(format: AppLocalization.string("模板外资料 %lld 份"), Int64(outsideTemplateDocumentCount)),
                        systemImage: "tray.full.fill"
                    )
                    .font(.callout.weight(.semibold))
                    Text(AppLocalization.string("不计入当前施工资料模板覆盖率，仍保留在项目资料台账中。"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .padding(.top, AppSpacing.tight)

                ForEach(outsideTemplateChecklistItems) { item in
                    Button {
                        categoryFilter = DocumentCategoryFilter(category: item.category)
                    } label: {
                        ProjectDocumentChecklistRowView(item: item)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var checklistTemplateMenu: some View {
        Menu {
            Section(AppLocalization.string("项目类型")) {
                ForEach(ProjectDocumentChecklistTemplate.builtInPresets) { template in
                    Button {
                        applyChecklistTemplate(template)
                    } label: {
                        Text(template.name)
                    }
                }
            }
            if !savedDocumentChecklistTemplates.isEmpty {
                Section(AppLocalization.string("我的模板")) {
                    ForEach(savedDocumentChecklistTemplates) { template in
                        Button {
                            applyChecklistTemplate(template)
                        } label: {
                            Text(template.name)
                        }
                    }
                }
            }
        } label: {
            Label(AppLocalization.string("套用模板"), systemImage: "square.stack.3d.up.fill")
        }
        .buttonStyle(.bordered)
    }

    private func outsideTemplateCategoryOrder(enabledCategories: Set<ProjectDocumentCategory>) -> [ProjectDocumentCategory] {
        var seen = Set<ProjectDocumentCategory>()
        let constructionOutsideTemplate = ProjectDocumentCategory.defaultConstructionArchiveRequirements
            .filter { !enabledCategories.contains($0) }
        let fixedOutsideCategories: [ProjectDocumentCategory] = [
            .construction,
            .acceptance,
            .contract,
            .invoice,
            .receipt,
            .paymentRequest,
            .other
        ]
        return (constructionOutsideTemplate + fixedOutsideCategories).filter { seen.insert($0).inserted }
    }
}
