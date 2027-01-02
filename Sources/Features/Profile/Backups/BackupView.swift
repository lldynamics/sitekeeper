import SwiftUI
import Foundation
import UniformTypeIdentifiers

enum BackupSection: CaseIterable {
    case local
    case cloud
    case overview

    var displayName: String {
        switch self {
        case .local:
            return AppLocalization.string("本地备份与恢复")
        case .cloud:
            return AppLocalization.string("iCloud 同步备份")
        case .overview:
            return AppLocalization.string("备份健康概览")
        }
    }
    var systemImage: String {
        switch self {
        case .local: "externaldrive"
        case .cloud: "icloud"
        case .overview: "info.circle"
        }
    }
}

struct BackupView: View {
    @Environment(DataStore.self) var store
    @Environment(\.horizontalSizeClass) var horizontalSizeClass
    @Environment(\.dynamicTypeSize) var dynamicTypeSize
    @ScaledMetric(relativeTo: .body) var minimumSplitWidth: CGFloat = 680
    @AppStorage(UserPreferenceKeys.hasCompletedBackupExportTask) var hasCompletedBackupExportTask = false
    @AppStorage(UserPreferenceKeys.hasSeenBackupGuide) var hasSeenBackupGuide = false
    @AppStorage(UserPreferenceKeys.cloudBackupIncludeBusinessRecords) var cloudIncludeBusinessRecords = true
    @AppStorage(UserPreferenceKeys.cloudBackupIncludeProjectRecords) var cloudIncludeProjectRecords = true
    @AppStorage(UserPreferenceKeys.cloudBackupIncludeProjectFilesAndNotes) var cloudIncludeProjectFilesAndNotes = true
    @AppStorage(UserPreferenceKeys.cloudBackupIncludeKnowledgeBase) var cloudIncludeKnowledgeBase = true
    @AppStorage(UserPreferenceKeys.cloudBackupIncludeAttachments) var cloudIncludeAttachments = true
    @AppStorage(UserPreferenceKeys.cloudBackupAutoInterval) var cloudAutoIntervalRawValue = CloudBackupAutoInterval.disabled.rawValue
    @AppStorage(UserPreferenceKeys.cloudBackupAutoRequiresWiFi) private var cloudAutoBackupRequiresWiFi = false
    @AppStorage(UserPreferenceKeys.cloudBackupRetentionCount) var cloudBackupRetentionCount = CloudBackupRetentionCountOption.defaultValue
    @AppStorage(UserPreferenceKeys.localBackupLastExportAt) var localLastExportAt = 0.0
    @AppStorage(UserPreferenceKeys.cloudCompleteBackupAt) var completeCloudBackupAt = 0.0
    @AppStorage(UserPreferenceKeys.localBackupLastSuccessAt) var localBackupLastSuccessAt = 0.0
    @AppStorage(UserPreferenceKeys.cloudBackupLastSuccessAt) var cloudLastSuccessAt = 0.0
    @AppStorage(UserPreferenceKeys.cloudBackupAutoLastStatus) var cloudAutoLastStatus = ""
    @State var statusMessage = ""
    @State var showExporter = false
    @State var showImporter = false
    @State var showIncrementalBackup = false
    @State var exportFileURL: URL?
    @State var previewVersion: UUID?
    @State var verifiedExportVersion: UUID?
    @State var exportSummary = ""
    @State var pendingImportPreview: BackupImportPreview?
    @State var pendingImportFileURL: URL?
    @State var pendingImportByteCount: Int64 = 1
    @State var showPreview = false
    @State var importMode: ImportMode = .merge
    @State var isOverwriteImportArmed = false
    @State var showUITestOverwriteImportConfirm = false
    @State var didAutoOpenImporter = false
    @State var cloudRequestID: UUID?
    @State var importRequestID = UUID()
    @State var exportRequestID = UUID()
    @State var exportTask: Task<Void, Never>?
    @State var applyingImport = false
    @State var importTask: Task<Void, Never>?
    @State var isExportingArchive = false
    @State var exportProgress = BackupArchiveProgress(completedSteps: 0, totalSteps: 1, currentItem: AppLocalization.string("准备导出"))
    @State var isImportingBackup = false
    @State var importProgress = BackupImportProgress(completedBytes: 0, totalBytes: 1, currentItem: AppLocalization.string("准备导入"))
    @State var importProgressTitle = AppLocalization.string("正在读取备份")
    @State var lastExportSucceeded = false
    @State var lastImportSucceeded = false
    @State var estimateState = BackupEstimateState()
    @State var cloudState = BackupCloudState()
    @State var selectedBackupSection: BackupSection = .local
    let autoOpenImporter: Bool
    let initialPreparedArchiveURL: URL?
    let showsNavigationTitle: Bool
    let bottomContentInset: CGFloat
    let onMobileScrollOffsetChange: ((CGFloat) -> Void)?
    let onAutoOpenImporterConsumed: (() -> Void)?
    private let cloudBackupScopeHint = AppLocalization.string("可按业务模块选择备份范围。关闭“原文件附件”可显著减小体积。")
    private let cloudCellularTrafficHint = AppLocalization.string("提示：在蜂窝网络下手动或自动备份 iCloud 会消耗移动数据流量，建议大包资料优先在 Wi‑Fi 下操作。")

    init(
        initialSection: BackupSection = .local,
        initialPreparedArchiveURL: URL? = nil,
        autoOpenImporter: Bool = false,
        showsNavigationTitle: Bool = true,
        bottomContentInset: CGFloat = 0,
        onMobileScrollOffsetChange: ((CGFloat) -> Void)? = nil,
        onAutoOpenImporterConsumed: (() -> Void)? = nil
    ) {
        _selectedBackupSection = State(initialValue: initialSection)
        self.autoOpenImporter = autoOpenImporter
        self.initialPreparedArchiveURL = initialPreparedArchiveURL
        self.showsNavigationTitle = showsNavigationTitle
        self.bottomContentInset = bottomContentInset
        self.onMobileScrollOffsetChange = onMobileScrollOffsetChange
        self.onAutoOpenImporterConsumed = onAutoOpenImporterConsumed
    }

    // All mutations, successful restores and initial loads publish a new version.
    // Progress redraws must not enumerate every attachment on the main actor.
    var backupEstimateSignature: UUID { store.dataVersion }

    var shouldShowFirstBackupGuide: Bool {
        !hasCompletedBackupExportTask && !hasSeenBackupGuide && !lastImportSucceeded
    }

    var shouldShowMicroGuides: Bool {
        !isExportingArchive
            && !isImportingBackup
            && (estimateState.backupEstimate.missingFiles.count > 0 || lastExportSucceeded || lastImportSucceeded)
    }

    var showsUITestPreviewShortcut: Bool {
#if DEBUG
        ProcessInfo.processInfo.arguments.contains("-uitest-backup-preview")
            || ProcessInfo.processInfo.environment["UITEST_BACKUP_PREVIEW"] == "1"
#else
        false
#endif
    }

    var runtimeState: BackupRuntimeState {
        BackupRuntimeState(
            isExportingArchive: isExportingArchive,
            isImportingBackup: isImportingBackup,
            isUploadingCloudBackup: cloudState.isUploadingCloudBackup,
            isRefreshingCloudBackups: cloudState.isRefreshingCloudBackups
        )
    }

    var isBusy: Bool {
        runtimeState.isBusy
    }

    var cloudBackupOptions: CloudBackupContentOptions {
        CloudBackupContentOptions(
            includeBusinessRecords: cloudIncludeBusinessRecords,
            includeProjectRecords: cloudIncludeProjectRecords,
            includeProjectFilesAndNotes: cloudIncludeProjectFilesAndNotes,
            includeKnowledgeBase: cloudIncludeKnowledgeBase,
            includeAttachments: cloudIncludeAttachments
        ).normalized()
    }

    var cloudAutoInterval: CloudBackupAutoInterval {
        StringEnumFallback.value(cloudAutoIntervalRawValue, default: CloudBackupAutoInterval.disabled)
    }

    var cloudNextAutoBackupDate: Date? {
        guard let interval = cloudAutoInterval.minimumInterval else { return nil }
        let last = cloudBackupOptions.archiveScope == .complete ? completeCloudBackupAt : cloudLastSuccessAt
        guard last > 0 else { return nil }
        return Date(timeIntervalSince1970: last).addingTimeInterval(interval)
    }

    var cloudAutoNetworkHint: String {
        cloudAutoBackupRequiresWiFi
            ? AppLocalization.string("已限制为仅 Wi‑Fi 自动备份。")
            : AppLocalization.string("当前允许在蜂窝网络下自动备份，可能消耗移动数据流量。")
    }

    var cloudBackupSection: some View {
        BackupCloudSectionView(
            cloudIncludeBusinessRecords: $cloudIncludeBusinessRecords,
            cloudIncludeProjectRecords: $cloudIncludeProjectRecords,
            cloudIncludeProjectFilesAndNotes: $cloudIncludeProjectFilesAndNotes,
            cloudIncludeKnowledgeBase: $cloudIncludeKnowledgeBase,
            cloudIncludeAttachments: $cloudIncludeAttachments,
            cloudAutoIntervalRawValue: $cloudAutoIntervalRawValue,
            cloudAutoBackupRequiresWiFi: $cloudAutoBackupRequiresWiFi,
            cloudBackupRetentionCount: $cloudBackupRetentionCount,
            isBusy: isBusy,
            isRefreshingCloudBackups: cloudState.isRefreshingCloudBackups,
            cloudBackups: cloudState.cloudBackups,
            cloudStatusMessage: cloudState.cloudStatusMessage,
            cloudBackupScopeHint: cloudBackupScopeHint,
            cloudCellularTrafficHint: cloudCellularTrafficHint,
            cloudAutoNetworkHint: cloudAutoNetworkHint,
            cloudAutoInterval: cloudAutoInterval,
            backupScope: cloudBackupOptions.hasSelectedContent ? cloudBackupOptions.archiveScope : nil,
            nextBackup: nextBackupDescription,
            autoStatus: normalizedCloudAutoStatus,
            onUploadBackup: uploadBackupToICloud,
            onRefreshBackups: { refreshCloudBackups(force: true) },
            onRestoreBackup: { file in
                cloudState.pendingCloudRestore = file
                cloudState.showCloudRestoreConfirm = true
            }
        )
        .onChange(of: cloudIncludeProjectRecords) { _, isEnabled in
            if !isEnabled {
                cloudIncludeProjectFilesAndNotes = false
                cloudIncludeAttachments = false
            }
        }
        .onChange(of: cloudIncludeProjectFilesAndNotes) { _, isEnabled in
            if !isEnabled {
                cloudIncludeAttachments = false
            }
        }
    }
}
