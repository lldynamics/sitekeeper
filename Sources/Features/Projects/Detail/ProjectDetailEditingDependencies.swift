import SwiftUI

struct ProjectDetailEditingCoordinatorDependencies<AttachmentSheet: View> {
    let useMetric: Bool
    let projects: [Project]
    let constructionMethods: [ConstructionMethod]
    let relatedLogs: [DailyLog]
    let relatedTodos: [SiteTodo]
    let relatedDrawings: [ProjectDrawing]
    let relatedFinancialRecords: [ProjectFinancialRecord]
    let relatedDocuments: [ProjectDocument]
    let linkedDocuments: (ProjectFinancialRecord) -> [ProjectDocument]
    let attachmentSheetBuilder: (ProjectFinancialRecord) -> AttachmentSheet
    let timelineDrawings: (String) -> [ProjectDrawing]
}

struct ProjectDetailEditingCoordinatorHandlers {
    let onSaveMaterial: (MaterialItem) -> Void
    let onDeleteMaterial: (UUID) -> Void
    let onSaveQuote: (QuoteItem) -> Void
    let onDeleteQuote: (UUID) -> Void
    let onSaveLabor: (LaborRecord) -> Void
    let onDeleteLabor: (LaborRecord) -> Void
    let onSaveProgress: (ProgressTask) -> Void
    let onDeleteProgress: (UUID) -> Void
    let onUpdatePhoto: (ProjectPhotoContext, String, PhotoTag) -> Void
    let onDeletePhoto: (ProjectPhotoContext) -> Void
    let onSaveDrawing: (ProjectDrawing) -> Void
    let onDeleteDrawing: (ProjectDrawing) -> Void
    let onPreviewDrawing: (ProjectDrawing) -> Void
    let onSaveDocument: (ProjectDocument) -> Bool
    let onDeleteDocument: (ProjectDocument) -> Void
    let onPreviewDocument: (ProjectDocument) -> Void
    let onSaveContact: (ProjectContact) -> Void
    let onDeleteContact: (ProjectContact) -> Void
    let onSaveFinancialRecord: (ProjectFinancialRecord) -> Void
    let onDeleteFinancialRecord: (ProjectFinancialRecord) -> Void
    let onScanFinancialRecord: (ProjectFinancialRecord) -> Void
    let onManageAttachments: (ProjectFinancialRecord) -> Void
    let onSetDrawingCurrentVersion: (ProjectDrawing) -> Void
    let onEditDrawingFromTimeline: (ProjectDrawing) -> Void
}
