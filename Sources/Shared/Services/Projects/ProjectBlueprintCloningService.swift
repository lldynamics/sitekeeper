import Foundation

struct ProjectCloneOptions: Equatable, Sendable {
    var copyProgressTasks = true
    var copyQuoteItems = true
    var copyMaterialItems = true
    var copyDocumentRequirements = true
    var copyContacts = false

    var hasAnySelection: Bool {
        copyProgressTasks || copyQuoteItems || copyMaterialItems || copyDocumentRequirements || copyContacts
    }
}

struct ProjectClonePlan: Sendable {
    let sourceProjectID: UUID
    let progressTasks: [ProgressTask]
    let quoteItems: [QuoteItem]
    let materialItems: [MaterialItem]
    let contacts: [ProjectContact]
    let requiredDocumentCategories: [ProjectDocumentCategory]

    var totalClonedRecordCount: Int {
        progressTasks.count + quoteItems.count + materialItems.count + contacts.count
    }
}

enum ProjectBlueprintCloningService {
    static func suggestedDurationDays(for sourceProject: Project) -> Int? {
        guard let start = sourceProject.startDate.date(),
              let end = sourceProject.expectedEndDate.date() else {
            return nil
        }
        let days = Calendar.current.dateComponents([.day], from: start, to: end).day ?? 0
        return days > 0 ? days : nil
    }

    static func buildPlan(
        sourceProject: Project,
        newProjectID: UUID,
        newStartDate: Date,
        options: ProjectCloneOptions,
        allProgressTasks: [ProgressTask],
        allQuoteItems: [QuoteItem],
        allMaterialItems: [MaterialItem],
        allContacts: [ProjectContact]
    ) -> ProjectClonePlan {
        let sourceID = sourceProject.id
        let clonedTasks = options.copyProgressTasks
            ? cloneProgressTasks(
                sourceProject: sourceProject, newProjectID: newProjectID, newStartDate: newStartDate,
                tasks: allProgressTasks.filter { $0.projectId == sourceID }
            ) : []
        let clonedQuotes = options.copyQuoteItems
            ? cloneQuoteItems(allQuoteItems.filter { $0.projectId == sourceID }, newProjectID: newProjectID) : []
        let clonedMaterials = options.copyMaterialItems
            ? cloneMaterialItems(allMaterialItems.filter { $0.projectId == sourceID }, newProjectID: newProjectID) : []
        let clonedContacts = options.copyContacts
            ? cloneContacts(
                allContacts.filter { $0.projectId == sourceID || $0.relatedProjectIds.contains(sourceID) },
                newProjectID: newProjectID
            ) : []
        let categories = options.copyDocumentRequirements
            ? ProjectDocumentCategory.normalizedConstructionArchiveRequirements(sourceProject.requiredDocumentCategories)
            : ProjectDocumentCategory.defaultConstructionArchiveRequirements

        return ProjectClonePlan(
            sourceProjectID: sourceID,
            progressTasks: clonedTasks,
            quoteItems: clonedQuotes,
            materialItems: clonedMaterials,
            contacts: clonedContacts,
            requiredDocumentCategories: categories
        )
    }

    private static func cloneQuoteItems(_ items: [QuoteItem], newProjectID: UUID) -> [QuoteItem] {
        // A single source version starts a fresh V1 draft. Keep distinct
        // historical versions separate when cloning a multi-version project.
        let versions = Set(items.map { QuotationContractWritePlanner.normalizedVersion($0.versionName) })
        return items.map { item in
            let version = versions.count > 1 ? QuotationContractWritePlanner.normalizedVersion(item.versionName) : "V1"
            return QuoteItem(
                name: item.name, unitPrice: item.unitPrice, quantity: item.quantity, unit: item.unit,
                notes: item.notes, taxRate: item.taxRate, discountRate: item.discountRate,
                versionName: version, status: .draft, customerConfirmedDate: .empty,
                contractAmount: .empty, projectId: newProjectID, sectionName: item.sectionName
            )
        }
    }

    private static func cloneMaterialItems(_ items: [MaterialItem], newProjectID: UUID) -> [MaterialItem] {
        items.map { item in
            MaterialItem(
                name: item.name, quantity: item.quantity, unit: item.unit, unitPrice: item.unitPrice,
                specification: item.specification, brand: item.brand, supplier: item.supplier,
                purchaseStatus: .notPurchased, arrivalDate: .empty, projectId: newProjectID
            )
        }
    }

    private static func cloneContacts(_ contacts: [ProjectContact], newProjectID: UUID) -> [ProjectContact] {
        contacts.map { contact in
            ProjectContact(
                projectId: newProjectID, relatedProjectIds: [], name: contact.name,
                role: contact.role, company: contact.company, phone: contact.phone, note: contact.note
            )
        }
    }

    @MainActor
    static func apply(
        _ plan: ProjectClonePlan,
        newProject: Project,
        to store: DataStore
    ) throws {
        try store.createProject(newProject)
        for task in plan.progressTasks {
            store.appendProgressTask(task)
        }
        for quote in plan.quoteItems {
            store.appendQuoteItem(quote)
        }
        for material in plan.materialItems {
            store.appendMaterialItem(material)
        }
        for contact in plan.contacts {
            store.appendProjectContact(contact)
        }
        store.scheduleSave()
    }

    private static func cloneProgressTasks(
        sourceProject: Project,
        newProjectID: UUID,
        newStartDate: Date,
        tasks: [ProgressTask]
    ) -> [ProgressTask] {
        guard !tasks.isEmpty else { return [] }
        let calendar = Calendar.current
        let targetStart = calendar.startOfDay(for: newStartDate)
        let anchorDate = sourceProject.startDate.date()
            ?? tasks.compactMap { $0.startDate.date() }.min()
            ?? targetStart
        let anchorDay = calendar.startOfDay(for: anchorDate)
        let dayShift = calendar.dateComponents([.day], from: anchorDay, to: targetStart).day ?? 0

        return tasks.map { task in
            let shiftedStart = shiftDate(task.startDate, byDays: dayShift, fallback: targetStart, calendar: calendar)
            let shiftedDue = shiftDate(task.dueDate, byDays: dayShift, fallback: shiftedStart, calendar: calendar)
            let safeDue = max(shiftedStart, shiftedDue)
            return ProgressTask(
                projectId: newProjectID,
                title: task.title,
                startDate: .day(CalendarDay(date: shiftedStart)),
                dueDate: .day(CalendarDay(date: safeDue)),
                completion: 0,
                note: task.note
            )
        }
    }

    private static func shiftDate(
        _ value: BusinessDateValue,
        byDays days: Int,
        fallback: Date,
        calendar: Calendar
    ) -> Date {
        guard let original = value.date() else { return fallback }
        return calendar.date(byAdding: .day, value: days, to: calendar.startOfDay(for: original)) ?? fallback
    }
}
