import SwiftUI

/// Keeps the navigation tree and unfinished forms alive while storage is unavailable.
struct StoreAvailabilityOverlay: View {
    @Environment(DataStore.self) private var store
    @Environment(AppLockCoordinator.self) private var appLock
    @State private var offer: StorePreviousVersion.Offer?
    @State private var offerError: String?
    @State private var showingConfirmation = false
    let failed: Bool
    let onRetry: () -> Void
    let onRestore: () -> Void

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                content
                    .padding(24)
                    .frame(maxWidth: .infinity, minHeight: geometry.size.height)
            }
            .background(Color.appCanvasBackground)
        }
        .disabled(store.isApplyingBackup || appLock.blocksContent)
        .task(id: failed && !store.isApplyingBackup && !appLock.blocksContent) {
            showingConfirmation = false
            offer = nil
            offerError = nil
            guard failed, !store.isApplyingBackup, !appLock.blocksContent else { return }
            do {
                let previous = try await store.persistenceActor.previousVersionOffer()
                if !Task.isCancelled { offer = previous }
            } catch {
                if !Task.isCancelled { offerError = error.localizedDescription }
            }
        }
    }

    private var content: some View {
        AppPanel(tone: .grouped, cornerRadius: AppCornerRadius.card, padding: 24, shadow: .card) {
            VStack(spacing: 16) {
                if failed {
                    Image(systemName: "externaldrive.badge.exclamationmark")
                        .font(.title.weight(.semibold))
                        .foregroundStyle(Color.appRisk)
                        .frame(width: 56, height: 56)
                        .background(Color.appRiskSurface, in: Circle())
                    Text(AppLocalization.string("本地数据暂不可用"))
                        .font(.title3.weight(.bold))
                        .multilineTextAlignment(.center)
                    Text(AppLocalization.string("已暂停编辑并保留原文件。请重试读取，或从备份恢复后继续。"))
                        .font(.callout)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                    VStack(spacing: AppSpacing.tight) {
                        Button(action: onRetry) {
                            Text(AppLocalization.string("重试读取本地数据"))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.appProminent())
                        .accessibilityIdentifier("storage-recovery-retry")
                        Button(action: onRestore) {
                            Text(AppLocalization.string("从备份恢复"))
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.bordered)
                        .tint(Color.appPrimaryAction)
                        .accessibilityIdentifier("storage-recovery-restore")
                        previousVersionButton
                    }
                    .padding(.top, 4)
                } else {
                    ProgressView()
                        .controlSize(.large)
                        .tint(Color.appPrimaryAction)
                    Text(AppLocalization.string("正在准备本地数据，请稍候…"))
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: 420)
    }

    @ViewBuilder private var previousVersionButton: some View {
        if let offer {
            Button(AppLocalization.string("storage.previous.action")) {
                showingConfirmation = true
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .accessibilityIdentifier("storage-recovery-previous")
            .alert(AppLocalization.string("storage.previous.action"), isPresented: $showingConfirmation) {
                Button(AppLocalization.string("取消"), role: .cancel) {}
                Button(AppLocalization.string("storage.previous.action"), role: .destructive) {
                    Task { @MainActor in
                        guard !appLock.blocksContent else { return }
                        do {
                            try await store.restorePreviousVersion(offer)
                        } catch {
                            store.persistenceErrorMessage = error.localizedDescription
                        }
                    }
                }
            } message: {
                Text(String(format: AppLocalization.string("storage.previous.confirm"),
                            Formatters.dateTime.string(from: offer.savedAt), Int64(offer.projectCount)))
            }
        } else if let offerError {
            Text(offerError)
                .font(.callout)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
        }
    }
}
