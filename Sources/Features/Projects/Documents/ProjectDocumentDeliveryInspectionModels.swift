import SwiftUI
import UIKit
import UniformTypeIdentifiers

enum ProjectDocumentDeliveryInspectionIssueKind: CaseIterable {
    case missingCategories
    case missingFiles
    case returnedDocuments
    case unarchivedDocuments
    case missingResponsiblePerson
    case missingFormedDate

    var title: String {
        switch self {
        case .missingCategories: return AppLocalization.string("project.deliveryInspection.issue.missingCategories")
        case .missingFiles: return AppLocalization.string("project.deliveryInspection.issue.missingFiles")
        case .returnedDocuments: return AppLocalization.string("project.deliveryInspection.issue.returnedDocuments")
        case .unarchivedDocuments: return AppLocalization.string("project.deliveryInspection.issue.unarchivedDocuments")
        case .missingResponsiblePerson: return AppLocalization.string("project.deliveryInspection.issue.missingResponsiblePerson")
        case .missingFormedDate: return AppLocalization.string("project.deliveryInspection.issue.missingFormedDate")
        }
    }

    var systemImage: String {
        switch self {
        case .missingCategories: return "folder.badge.questionmark"
        case .missingFiles: return "exclamationmark.triangle.fill"
        case .returnedDocuments: return "arrow.uturn.backward.circle.fill"
        case .unarchivedDocuments: return "archivebox"
        case .missingResponsiblePerson: return "person.crop.circle.badge.exclamationmark"
        case .missingFormedDate: return "calendar.badge.exclamationmark"
        }
    }

    var tint: Color {
        switch self {
        case .missingCategories, .missingFiles, .returnedDocuments:
            return .appRisk
        case .unarchivedDocuments, .missingResponsiblePerson, .missingFormedDate:
            return .appWarning
        }
    }

    var preferredHealthFilter: ProjectFileHealthFilter {
        switch self {
        case .missingCategories:
            return .all
        case .missingFiles:
            return .missing
        case .returnedDocuments:
            return .returnedDocuments
        case .unarchivedDocuments:
            return .unarchivedDocuments
        case .missingResponsiblePerson, .missingFormedDate:
            return .incompleteDocumentLedger
        }
    }

    var preferredCategory: ProjectFileCategory? {
        switch self {
        case .returnedDocuments, .unarchivedDocuments, .missingResponsiblePerson, .missingFormedDate:
            return .documents
        case .missingCategories, .missingFiles:
            return nil
        }
    }

    var actionTitle: String {
        switch self {
        case .missingCategories:
            return AppLocalization.string("project.deliveryInspection.action.viewCategories")
        case .missingFiles:
            return AppLocalization.string("project.deliveryInspection.action.filterMissingFiles")
        case .returnedDocuments:
            return AppLocalization.string("project.deliveryInspection.action.filterReturnedDocuments")
        case .unarchivedDocuments:
            return AppLocalization.string("project.deliveryInspection.action.filterUnarchivedDocuments")
        case .missingResponsiblePerson, .missingFormedDate:
            return AppLocalization.string("project.deliveryInspection.action.filterLedgerIssues")
        }
    }
}

struct ProjectDocumentDeliveryInspectionIssue: Identifiable {
    let kind: ProjectDocumentDeliveryInspectionIssueKind
    let count: Int
    let samples: [String]

    var id: ProjectDocumentDeliveryInspectionIssueKind { kind }
}

struct ProjectDocumentDeliveryInspection: Identifiable {
    let project: Project
    let missingCategories: [ProjectDocumentCategory]
    let missingFiles: [String]
    let returnedDocuments: [ProjectDocument]
    let unarchivedDocuments: [ProjectDocument]
    let missingResponsibleDocuments: [ProjectDocument]
    let missingFormedDateDocuments: [ProjectDocument]

    var id: UUID { project.id }

    @MainActor
    init(project: Project, projectStore: ProjectStore) {
        self.init(
            project: project,
            documents: projectStore.projectDocuments(for: project.id),
            drawings: projectStore.projectDrawings(for: project.id),
            logs: projectStore.dailyLogs(for: project.id),
            quickNotes: projectStore.quickNotes(for: project.id),
            todos: projectStore.siteTodos(for: project.id)
        )
    }

    @MainActor
    init(project: Project, store: DataStore) {
        self.init(project: project, projectStore: store.projectStore)
    }

    init(
        project: Project,
        documents: [ProjectDocument],
        drawings: [ProjectDrawing],
        logs: [DailyLog],
        quickNotes: [QuickNote],
        todos: [SiteTodo] = [],
        available: ProjectFileAvailability? = nil
    ) {
        let projectDocuments = documents.sorted { $0.createdAt > $1.createdAt }
        let checklist = DocumentArchiveChecklistSnapshot(
            documents: projectDocuments,
            requiredCategories: project.requiredDocumentCategories
        )

        self.project = project
        missingCategories = checklist.items.filter(\.isMissing).map(\.category)
        let references = ReportBuilder.projectPackageSourceReferences(
            documents: projectDocuments, drawings: drawings, logs: logs, quickNotes: quickNotes, todos: todos,
            acceptanceRecords: project.acceptanceRecords
        )
        missingFiles = references.compactMap { reference in
            let exists = available?.contains(reference) ?? reference.exists
            return exists ? nil : reference.missingDescription
        }
        returnedDocuments = projectDocuments.filter { $0.submissionStatus == .returned }
        unarchivedDocuments = projectDocuments.filter { $0.submissionStatus != .archived }
        missingResponsibleDocuments = projectDocuments.filter {
            Self.isBlank($0.responsiblePerson)
        }
        missingFormedDateDocuments = projectDocuments.filter {
            $0.formedAt.isEmpty
        }
    }

    var issues: [ProjectDocumentDeliveryInspectionIssue] {
        [
            makeIssue(
                kind: .missingCategories,
                count: missingCategories.count,
                samples: missingCategories.map(\.displayName)
            ),
            makeIssue(
                kind: .missingFiles,
                count: missingFiles.count,
                samples: missingFiles
            ),
            makeIssue(
                kind: .returnedDocuments,
                count: returnedDocuments.count,
                samples: returnedDocuments.map(\.title)
            ),
            makeIssue(
                kind: .unarchivedDocuments,
                count: unarchivedDocuments.count,
                samples: unarchivedDocuments.map { "\($0.title) · \($0.submissionStatus.displayName)" }
            ),
            makeIssue(
                kind: .missingResponsiblePerson,
                count: missingResponsibleDocuments.count,
                samples: missingResponsibleDocuments.map(\.title)
            ),
            makeIssue(
                kind: .missingFormedDate,
                count: missingFormedDateDocuments.count,
                samples: missingFormedDateDocuments.map(\.title)
            )
        ].compactMap { $0 }
    }

    var issueDetailCount: Int {
        issues.reduce(0) { $0 + $1.count }
    }

    var isReadyForDelivery: Bool {
        issues.isEmpty
    }

    private func makeIssue(
        kind: ProjectDocumentDeliveryInspectionIssueKind,
        count: Int,
        samples: [String]
    ) -> ProjectDocumentDeliveryInspectionIssue? {
        guard count > 0 else { return nil }
        return ProjectDocumentDeliveryInspectionIssue(
            kind: kind,
            count: count,
            samples: samples
        )
    }

    private static func isBlank(_ value: String) -> Bool {
        value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

struct ProjectDocumentDeliveryInspectionTodoDraft: Identifiable, Equatable {
    let id: String
    let title: String
    let note: String
    let priority: TodoPriority
    let issueType: TodoIssueType
}

extension ProjectDocumentDeliveryInspection {
    var remediationTodoDrafts: [ProjectDocumentDeliveryInspectionTodoDraft] {
        var drafts: [ProjectDocumentDeliveryInspectionTodoDraft] = []

        for missingFile in missingFiles {
            drafts.append(ProjectDocumentDeliveryInspectionTodoDraft(
                id: "missing-file-\(missingFile)",
                title: String(format: AppLocalization.string("project.deliveryInspection.todo.missingFile.title.format"), missingFile),
                note: String(format: AppLocalization.string("project.deliveryInspection.todo.missingFile.note.format"), missingFile),
                priority: .high,
                issueType: .general
            ))
        }

        for document in returnedDocuments {
            let title = Self.documentDisplayName(document)
            drafts.append(ProjectDocumentDeliveryInspectionTodoDraft(
                id: "returned-\(document.id.uuidString)",
                title: String(format: AppLocalization.string("project.deliveryInspection.todo.returnedDocument.title.format"), title),
                note: String(format: AppLocalization.string("project.deliveryInspection.todo.returnedDocument.note.format"), Self.documentLedgerDetail(document)),
                priority: .high,
                issueType: .quality
            ))
        }

        for document in unarchivedDocuments where document.submissionStatus != .returned {
            let title = Self.documentDisplayName(document)
            drafts.append(ProjectDocumentDeliveryInspectionTodoDraft(
                id: "unarchived-\(document.id.uuidString)",
                title: String(format: AppLocalization.string("project.deliveryInspection.todo.unarchivedDocument.title.format"), title),
                note: String(format: AppLocalization.string("project.deliveryInspection.todo.unarchivedDocument.note.format"), Self.documentLedgerDetail(document)),
                priority: .medium,
                issueType: .general
            ))
        }

        for document in missingResponsibleDocuments {
            let title = Self.documentDisplayName(document)
            drafts.append(ProjectDocumentDeliveryInspectionTodoDraft(
                id: "missing-owner-\(document.id.uuidString)",
                title: String(format: AppLocalization.string("project.deliveryInspection.todo.missingResponsiblePerson.title.format"), title),
                note: String(format: AppLocalization.string("project.deliveryInspection.todo.missingResponsiblePerson.note.format"), Self.documentLedgerDetail(document)),
                priority: .medium,
                issueType: .general
            ))
        }

        for document in missingFormedDateDocuments {
            let title = Self.documentDisplayName(document)
            drafts.append(ProjectDocumentDeliveryInspectionTodoDraft(
                id: "missing-formed-date-\(document.id.uuidString)",
                title: String(format: AppLocalization.string("project.deliveryInspection.todo.missingFormedDate.title.format"), title),
                note: String(format: AppLocalization.string("project.deliveryInspection.todo.missingFormedDate.note.format"), Self.documentLedgerDetail(document)),
                priority: .medium,
                issueType: .general
            ))
        }

        return drafts
    }

    static func documentDisplayName(_ document: ProjectDocument) -> String {
        let title = document.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !title.isEmpty { return title }
        let fileName = document.fileName.trimmingCharacters(in: .whitespacesAndNewlines)
        return fileName.isEmpty ? AppLocalization.string("project.deliveryInspection.document.untitled") : fileName
    }

    static func documentLedgerDetail(_ document: ProjectDocument) -> String {
        [
            document.category.displayName,
            document.versionDisplayText,
            document.submissionStatus.displayName,
            document.formedAt.isEmpty ? nil : String(format: AppLocalization.string("project.deliveryInspection.document.formedAt.format"), document.formedAt.storageText),
            document.responsiblePerson.isEmpty ? nil : String(format: AppLocalization.string("project.deliveryInspection.document.responsiblePerson.format"), document.responsiblePerson),
            document.workSection.isEmpty ? nil : document.workSection
        ]
        .compactMap { $0 }
        .joined(separator: " · ")
    }
}
