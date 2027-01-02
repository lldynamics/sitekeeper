import Foundation

enum ProjectConstructionMethodLoopChecklistBuilder {
    static func makeGeneratedDocuments(
        from methods: [ConstructionMethod],
        stage: ProjectDocumentRecommendationStage,
        project: Project,
        tradeFilter: String,
        allTradesToken: String,
        existingDocuments: [ProjectDocument] = [],
        now: Date = Date(),
        saveText: (Data, UUID) throws -> String = { try ProjectDocumentStorage.saveDataOrThrow(data: $0, projectId: $1, fileExtension: "txt") }
    ) throws -> [ProjectDocument] {
        let dateText = Formatters.date.string(from: now)
        let createdAt = Formatters.timestamp(now)
        let selectedMethodIDs = methods.map(\.id)
        let tradeName = ProjectConstructionMethodLoopRecommendationSupport.tradeDisplayName(
            tradeFilter,
            allTradesToken: allTradesToken
        )
        let workSection = tradeFilter == allTradesToken ? "" : tradeFilter
        let owner = ProjectConstructionMethodLoopRecommendationSupport.normalizeText(project.managerName)
        let responsible = owner.isEmpty ? AppLocalization.string("现场操作") : owner

        let context = ChecklistContext(
            projectID: project.id, selectedMethodIDs: selectedMethodIDs,
            responsible: responsible, workSection: workSection,
            dateText: dateText, createdAt: createdAt, existingDocuments: existingDocuments
        )
        var generated: [ProjectDocument] = []

        do {
            try context.generateIfMissing(
                generated: &generated, saveText: saveText,
                title: String(
                    format: AppLocalization.string("construction_method_loop_quality_checklist_document_title_format"),
                    stage.displayName, tradeName, dateText
                ),
                category: .constructionRecord,
                note: AppLocalization.string("construction_method_loop_quality_checklist_note")
            ) {
                qualityChecklistDocumentText(
                    methods, generatedAt: Formatters.dateTime.string(from: now), stage: stage, project: project,
                    tradeFilter: tradeFilter, allTradesToken: allTradesToken
                )
            }
            try context.generateIfMissing(
                generated: &generated, saveText: saveText,
                title: String(
                    format: AppLocalization.string("construction_method_loop_handover_document_title_format"),
                    stage.displayName, tradeName, dateText
                ),
                category: .constructionTechnical,
                note: AppLocalization.string("construction_method_loop_handover_note")
            ) {
                handoverDocumentText(
                    methods, generatedAt: Formatters.dateTime.string(from: now), stage: stage, project: project,
                    tradeFilter: tradeFilter, allTradesToken: allTradesToken
                )
            }
            return generated
        } catch {
            context.rollback(generated)
            throw error
        }
    }

    private struct ChecklistContext {
        let projectID: UUID
        let selectedMethodIDs: [UUID]
        let responsible: String
        let workSection: String
        let dateText: String
        let createdAt: String
        let existingDocuments: [ProjectDocument]

        func rollback(_ generated: [ProjectDocument]) {
            // Only roll back uncommitted output. An existing document may reference a filesystem alias.
            let orphaned = generated.map(\.fileName).filter { name in
                let key = AttachmentStoragePath.comparisonKey(name)
                return !existingDocuments.contains { AttachmentStoragePath.comparisonKey($0.fileName) == key }
            }
            DataStoreDeferredFileCleanup.permanentlyDeleteProjectDocumentFiles(orphaned)
        }

        func generateIfMissing(
            generated: inout [ProjectDocument], saveText: (Data, UUID) throws -> String,
            title: String, category: ProjectDocumentCategory, note: String, text: () -> String
        ) throws {
            let methodIDs = Set(selectedMethodIDs)
            // Check the same business key before creating a file, including on a partial retry.
            guard !existingDocuments.contains(where: {
                $0.projectId == projectID && $0.title == title && $0.category == category &&
                Set($0.linkedConstructionMethodIDs) == methodIDs
            }) else { return }

            let fileName = try saveText(Data(text().utf8), projectID)
            generated.append(ProjectDocument(
                projectId: projectID,
                title: title,
                category: category,
                fileName: fileName,
                fileType: "txt",
                pageCount: 1,
                linkedConstructionMethodIDs: selectedMethodIDs,
                submissionStatus: .pending,
                responsiblePerson: responsible,
                formedAt: BusinessDateValue(legacyText: dateText),
                workSection: workSection,
                createdAt: BusinessDateValue(legacyText: createdAt),
                note: note
            ))
        }
    }

    private static func qualityChecklistDocumentText(
        _ methods: [ConstructionMethod],
        generatedAt: String,
        stage: ProjectDocumentRecommendationStage,
        project: Project,
        tradeFilter: String,
        allTradesToken: String
    ) -> String {
        var lines: [String] = [
            AppLocalization.string("construction_method_loop_quality_checklist_heading"),
            String(format: AppLocalization.string("construction_method_loop_document_project_format"), project.name),
            String(format: AppLocalization.string("construction_method_loop_document_stage_format"), stage.displayName),
            String(
                format: AppLocalization.string("construction_method_loop_document_trade_format"),
                ProjectConstructionMethodLoopRecommendationSupport.tradeDisplayName(tradeFilter, allTradesToken: allTradesToken)
            ),
            String(format: AppLocalization.string("construction_method_loop_document_generated_at_format"), generatedAt),
            ""
        ]
        for (index, method) in methods.enumerated() {
            lines.append("\(index + 1). \(methodDisplayTitle(method))")
            let checkItems = method.qualityChecklist.isEmpty
                ? [AppLocalization.string("construction_method_loop_quality_checklist_default_item")]
                : method.qualityChecklist
            for item in checkItems {
                lines.append("   [ ] \(item)")
            }
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    private static func handoverDocumentText(
        _ methods: [ConstructionMethod],
        generatedAt: String,
        stage: ProjectDocumentRecommendationStage,
        project: Project,
        tradeFilter: String,
        allTradesToken: String
    ) -> String {
        var lines: [String] = [
            AppLocalization.string("construction_method_loop_handover_heading"),
            String(format: AppLocalization.string("construction_method_loop_document_project_format"), project.name),
            String(format: AppLocalization.string("construction_method_loop_document_stage_format"), stage.displayName),
            String(
                format: AppLocalization.string("construction_method_loop_document_trade_format"),
                ProjectConstructionMethodLoopRecommendationSupport.tradeDisplayName(tradeFilter, allTradesToken: allTradesToken)
            ),
            String(format: AppLocalization.string("construction_method_loop_document_generated_at_format"), generatedAt),
            ""
        ]
        for (index, method) in methods.enumerated() {
            lines.append("\(index + 1). \(methodDisplayTitle(method))")
            let trade = ProjectConstructionMethodLoopRecommendationSupport.normalizeText(method.trade)
            if !trade.isEmpty {
                lines.append("   " + String(format: AppLocalization.string("construction_method_loop_document_trade_format"), trade))
            }
            let version = ProjectConstructionMethodLoopRecommendationSupport.normalizeText(method.versionName)
            lines.append("   " + String(format: AppLocalization.string("construction_method_loop_document_version_format"), version.isEmpty ? "V1" : version))
            if !method.procedureSteps.isEmpty {
                lines.append("   " + AppLocalization.string("construction_method_loop_document_procedure_steps_label"))
                for item in method.procedureSteps {
                    lines.append("   - \(item)")
                }
            }
            if !method.qualityChecklist.isEmpty {
                lines.append("   " + AppLocalization.string("construction_method_loop_document_quality_points_label"))
                for item in method.qualityChecklist {
                    lines.append("   - \(item)")
                }
            }
            if !method.safetyChecklist.isEmpty {
                lines.append("   " + AppLocalization.string("construction_method_loop_document_safety_notes_label"))
                for item in method.safetyChecklist {
                    lines.append("   - \(item)")
                }
            }
            let tutorial = ProjectConstructionMethodLoopRecommendationSupport.normalizeText(method.tutorialBody)
            if !tutorial.isEmpty {
                lines.append("   " + String(format: AppLocalization.string("construction_method_loop_document_tutorial_format"), tutorial))
            }
            let sourceURL = ProjectConstructionMethodLoopRecommendationSupport.normalizeText(method.sourceURL)
            if !sourceURL.isEmpty {
                lines.append("   " + String(format: AppLocalization.string("construction_method_loop_document_source_format"), sourceURL))
            }
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }
}
