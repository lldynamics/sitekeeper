import SwiftUI

/// Blueprint suggestions are reversible. Keep the user's own values separate
/// so switching sources never turns a previous suggestion into a manual edit.
struct ProjectBlueprintForm {
    var startDate: Date
    var options = ProjectCloneOptions()
    private(set) var sourceProjectID: UUID?
    private var sourceDuration: Int?
    private var sourceCategories: Set<ProjectDocumentCategory>?
    private var manualCategories = Set(ProjectDocumentRecommendationStage.preConstruction.recommendedCategories)
    private var manualEndDate: Date?
    private let initialEndDate: Date

    init(startDate: Date = Date()) {
        self.startDate = startDate
        initialEndDate = Calendar.current.date(byAdding: .day, value: 30, to: startDate) ?? startDate
    }

    mutating func selectSource(_ project: Project?) {
        sourceProjectID = project?.id
        sourceDuration = project.flatMap { ProjectBlueprintCloningService.suggestedDurationDays(for: $0) }
        sourceCategories = project.map {
            Set(ProjectDocumentCategory.normalizedConstructionArchiveRequirements($0.requiredDocumentCategories))
        }
    }

    var expectedEndDate: Date {
        get {
            if let manualEndDate { return manualEndDate }
            guard let sourceDuration else { return initialEndDate }
            return Calendar.current.date(byAdding: .day, value: sourceDuration, to: startDate) ?? initialEndDate
        }
        set { manualEndDate = newValue }
    }

    var requiredDocumentCategories: Set<ProjectDocumentCategory> {
        get {
            if options.copyDocumentRequirements, let sourceCategories { return sourceCategories }
            return manualCategories
        }
        set {
            manualCategories = newValue
            if sourceProjectID != nil { options.copyDocumentRequirements = false }
        }
    }

    @MainActor
    func create(_ draft: Project, in store: DataStore) throws -> (project: Project, clonedRecordCount: Int) {
        var project = draft
        project.startDate = .day(CalendarDay(date: startDate))
        project.expectedEndDate = .day(CalendarDay(date: expectedEndDate))
        project.requiredDocumentCategories = ProjectDocumentCategory.normalizedConstructionArchiveRequirements(
            Array(requiredDocumentCategories)
        )
        guard let sourceProjectID else {
            try store.createProject(project)
            return (project, 0)
        }
        guard let source = store.projectStore.projectsByID[sourceProjectID] else {
            throw DataStore.PersistenceBlockedError(message: AppLocalization.string("项目不存在"))
        }
        let plan = ProjectBlueprintCloningService.buildPlan(
            sourceProject: source, newProjectID: project.id, newStartDate: startDate, options: options,
            allProgressTasks: store.progressTasks, allQuoteItems: store.quoteItems,
            allMaterialItems: store.materialItems, allContacts: store.projectContacts
        )
        try ProjectBlueprintCloningService.apply(plan, newProject: project, to: store)
        return (project, plan.totalClonedRecordCount)
    }
}

struct ProjectCloneSectionView: View {
    let projects: [Project]
    let allProgressTasks: [ProgressTask]
    let allQuoteItems: [QuoteItem]
    let allMaterialItems: [MaterialItem]
    let allContacts: [ProjectContact]
    @Binding var blueprint: ProjectBlueprintForm

    private var selectedProject: Project? {
        guard let sourceProjectID = blueprint.sourceProjectID else { return nil }
        return projects.first(where: { $0.id == sourceProjectID })
    }

    private var sourceSelection: Binding<UUID?> {
        Binding(
            get: { blueprint.sourceProjectID },
            set: { id in blueprint.selectSource(projects.first { $0.id == id }) }
        )
    }

    var body: some View {
        if !projects.isEmpty {
            Section(AppLocalization.string("project.clone.sectionTitle")) {
                Picker(AppLocalization.string("project.clone.sourcePicker"), selection: sourceSelection) {
                    Text(AppLocalization.string("project.clone.none")).tag(nil as UUID?)
                    ForEach(projects) { project in
                        Text(project.name).tag(project.id as UUID?)
                    }
                }
                .accessibilityIdentifier("project-create-clone-source")

                if let source = selectedProject {
                    let taskCount = allProgressTasks.filter { $0.projectId == source.id }.count
                    let quoteCount = allQuoteItems.filter { $0.projectId == source.id }.count
                    let materialCount = allMaterialItems.filter { $0.projectId == source.id }.count
                    let contactCount = allContacts.filter {
                        $0.projectId == source.id || $0.relatedProjectIds.contains(source.id)
                    }.count

                    Toggle(
                        String(format: AppLocalization.string("project.clone.copyTasksFormat"), Int64(taskCount)),
                        isOn: $blueprint.options.copyProgressTasks
                    )
                    .disabled(taskCount == 0)

                    Toggle(
                        String(format: AppLocalization.string("project.clone.copyQuotesFormat"), Int64(quoteCount)),
                        isOn: $blueprint.options.copyQuoteItems
                    )
                    .disabled(quoteCount == 0)

                    Toggle(
                        String(format: AppLocalization.string("project.clone.copyMaterialsFormat"), Int64(materialCount)),
                        isOn: $blueprint.options.copyMaterialItems
                    )
                    .disabled(materialCount == 0)

                    Toggle(
                        AppLocalization.string("project.clone.copyDocumentRequirements"),
                        isOn: $blueprint.options.copyDocumentRequirements
                    )

                    Toggle(
                        String(format: AppLocalization.string("project.clone.copyContactsFormat"), Int64(contactCount)),
                        isOn: $blueprint.options.copyContacts
                    )
                    .disabled(contactCount == 0)

                    Text(AppLocalization.string("project.clone.safetyHint"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}
