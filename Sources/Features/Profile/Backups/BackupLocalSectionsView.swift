import SwiftUI

struct BackupLocalSectionsView: View {
    let shouldShowFirstBackupGuide: Bool
    let includeLocalSection: Bool
    let showsUITestPreviewShortcut: Bool
    let showsUITestRoundTrip: Bool
    let isUITestRoundTripReady: Bool
    let isBusy: Bool
    let hasMissingFiles: Bool
    let onExport: () -> Void
    let onShowIncremental: () -> Void
    let onDismissGuide: () -> Void
    let onShowImporter: () -> Void
    let onInjectUITestPreview: () -> Void
    let onTriggerOverwriteConfirm: () -> Void
    let onRestoreUITestRoundTrip: () -> Void

    var body: some View {
        Group {
            if shouldShowFirstBackupGuide && !hasMissingFiles {
                Section(AppLocalization.string("备份建议")) {
                    BackupQuickStartCard(
                        onExport: onExport,
                        onShowImporter: onShowImporter,
                        onDismiss: onDismissGuide
                    )
                }
            }

            if includeLocalSection {
                Section(AppLocalization.string("本地备份")) {
                    Button(action: onExport) {
                        Label(hasMissingFiles ? AppLocalization.string("导出备份 ZIP（缺少原件）") : AppLocalization.string("导出完整备份 ZIP"),
                              systemImage: "archivebox")
                    }
                    .accessibilityIdentifier("backup-export-local")
                    .disabled(isBusy)

                    Button(action: onShowImporter) {
                        Label(AppLocalization.string("导入备份 ZIP"), systemImage: "square.and.arrow.down")
                    }
                    .disabled(isBusy)

                    Button(action: onShowIncremental) {
                        Label(AppLocalization.string("incremental_backup_entry_btn"), systemImage: "arrow.triangle.2.circlepath.circle")
                    }
                    .disabled(isBusy)

                    if showsUITestPreviewShortcut {
                        Button(AppLocalization.string("UI测试：模拟覆盖导入预览")) {
                            onInjectUITestPreview()
                        }
                        .accessibilityIdentifier("ui-test-backup-preview")

                        Button(AppLocalization.string("UI测试：触发覆盖二次确认")) {
                            onTriggerOverwriteConfirm()
                        }
                        .accessibilityIdentifier("ui-test-overwrite-confirm")
                    }

                    if showsUITestRoundTrip {
                        Button(AppLocalization.string("UI测试：读取已验证备份"), action: onRestoreUITestRoundTrip)
                            .disabled(!isUITestRoundTripReady)
                            .accessibilityIdentifier("ui-test-backup-roundtrip-restore")
                        if isUITestRoundTripReady {
                            Text(AppLocalization.string("UI测试备份已就绪"))
                                .accessibilityIdentifier("ui-test-backup-roundtrip-ready")
                        }
                    }
                }
            }
        }
    }
}
