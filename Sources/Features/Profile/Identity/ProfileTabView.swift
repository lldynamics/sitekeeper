import SwiftUI
import PhotosUI

struct ProfileTabView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.expandedPhoneWorkspaceWidth) var rootWorkspaceWidth
    @State var containerWidth: CGFloat = 0
    @ScaledMetric(relativeTo: .body) var expandedPhoneMinimumWidth: CGFloat = 820
    @AppStorage(UserPreferenceKeys.userName) var userName = ""
    @AppStorage(UserPreferenceKeys.userAvatarData) var userAvatarData = Data()
    @AppStorage(UserPreferenceKeys.useMetric) var useMetric = true
    @AppStorage(UserPreferenceKeys.appearanceMode) var appearanceMode = AppAppearanceMode.system.rawValue
    @AppStorage(UserPreferenceKeys.fieldLargeText) private var fieldLargeText = false
    @AppStorage(UserPreferenceKeys.appTheme) var appTheme = AppTheme.warmAmber.rawValue
    @AppStorage(UserPreferenceKeys.languageCode) var languageCode = AppLanguage.chinese.rawValue
    @AppStorage(UserPreferenceKeys.localBackupLastSuccessAt) private var localBackupLastSuccessAt = 0.0
    @AppStorage(UserPreferenceKeys.cloudCompleteBackupAt) private var cloudBackupLastSuccessAt = 0.0
    @AppStorage(UserPreferenceKeys.appLockBiometricEnabled) private var lockEnabled = false
    @AppStorage(UserPreferenceKeys.privacyMaskAmountsEnabled) private var maskEnabled = false
    @State var didSwitchLanguage = false
    @State var localStorageUsageText = AppLocalization.string("正在统计...")
    @State private var localStorageFileCount = 0
    @State var isRefreshingStorageUsage = false
    @State private var lastStorageSampleAt: Date?
    @State private var hasLoadedStorageUsage = false
    @State var showUserNameEditor = false
    @State var userNameDraft = ""
    @State private var selectedAvatarItem: PhotosPickerItem?
    @State var showAvatarPicker = false
    @State private var cachedAvatarImage: UIImage?
    let embedsNavigationStack: Bool

    init(embedsNavigationStack: Bool = true) {
        self.embedsNavigationStack = embedsNavigationStack
    }
}

extension ProfileTabView {
    var fieldLargeTextToggle: some View {
        Toggle(isOn: $fieldLargeText) {
            VStack(alignment: .leading, spacing: 4) {
                Text(AppLocalization.string("settings.fieldLargeText"))
                    .font(.body)
                Text(AppLocalization.string("settings.fieldLargeText.detail"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(minHeight: 48)
        .accessibilityIdentifier("profile-field-large-text")
    }

    var privacyStatus: some View {
        VStack(spacing: 10) {
            Toggle(isOn: $maskEnabled) {
                Label(AppLocalization.string("金额隐私保护"), systemImage: maskEnabled ? "eye.slash" : "eye")
            }
            .accessibilityIdentifier("profile-privacy-mask-toggle")
            LabeledContent {
                Text(AppLocalization.string(lockEnabled ? "已启用" : "未开启"))
                    .foregroundStyle(lockEnabled ? Color.appSuccess : .secondary)
            } label: {
                Label(AppLocalization.string("应用锁"), systemImage: lockEnabled ? "lock.fill" : "lock.open")
            }
        }
        .font(.subheadline)
        .accessibilityIdentifier("profile-privacy-status")
    }

    var displayUserName: String {
        let value = userName.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? AppLocalization.string("未设置用户名") : value
    }

    var avatarUIImage: UIImage? {
        cachedAvatarImage
    }

    private func decodeAvatarImage() -> UIImage? {
        guard !userAvatarData.isEmpty else { return nil }
        return UIImage(data: userAvatarData)
    }

    var hasCustomAvatar: Bool {
        !userAvatarData.isEmpty
    }

    var themeSwatchDots: some View {
        let palette = StringEnumFallback.value(appTheme, default: AppTheme.warmAmber).palette
        return HStack(spacing: 4) {
            Circle().fill(palette.primary).frame(width: 9, height: 9)
            Circle().fill(palette.success).frame(width: 9, height: 9)
            Circle().fill(palette.doc).frame(width: 9, height: 9)
            Circle().fill(palette.warning).frame(width: 9, height: 9)
        }
        .accessibilityHidden(true)
    }

    var backupStatusText: String {
        let backupDates = [localBackupLastSuccessAt, cloudBackupLastSuccessAt]
            .filter { $0 > 0 }
            .map(Date.init(timeIntervalSince1970:))
        guard let latestDate = backupDates.max() else {
            return AppLocalization.string("尚未记录成功备份")
        }
        return String(format: AppLocalization.string("最近备份：%@"), Formatters.dateTime.string(from: latestDate))
    }

    var storageCaptionText: String {
        var parts = [String(format: AppLocalization.string("%@ 个文件"), "\(localStorageFileCount)")]
        if let lastStorageSampleAt {
            parts.append(String(format: AppLocalization.string("更新于 %@"), Formatters.dateTime.string(from: lastStorageSampleAt)))
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        Group {
            if embedsNavigationStack {
                NavigationStack {
                    profileSurface
                        .phoneTabRoot(.profile)
                }
            } else {
                profileSurface
            }
        }
        .background {
            GeometryReader { geometry in
                Color.clear
                    .onAppear { containerWidth = geometry.size.width }
                    .onChange(of: geometry.size.width) { _, width in containerWidth = width }
            }
        }
    }

    private var compactProfileList: some View {
        List {
            Section {
                ProfileIdentityView(
                    displayUserName: displayUserName,
                    avatarImage: avatarUIImage,
                    hasCustomAvatar: hasCustomAvatar,
                    onChooseAvatar: { showAvatarPicker = true },
                    onEditUserName: {
                        userNameDraft = userName
                        showUserNameEditor = true
                    },
                    onResetAvatar: { userAvatarData = Data() }
                )
                .padding(.vertical, 8)
            }

            Section(AppLocalization.string("快捷设置")) {
                Toggle(AppLocalization.string("公制单位"), isOn: $useMetric)

                HStack(spacing: AppSpacing.tight) {
                    themeSwatchDots
                    Picker(AppLocalization.string("配色"), selection: $appTheme) {
                        ForEach(AppTheme.allCases, id: \.rawValue) { theme in
                            Text(theme.displayName).tag(theme.rawValue)
                        }
                    }
                    .pickerStyle(.menu)
                    .accessibilityIdentifier("profile-theme-picker")
                }

                Picker(AppLocalization.string("主题"), selection: $appearanceMode) {
                    ForEach(AppAppearanceMode.allCases, id: \.rawValue) { mode in
                        Text(LocalizedStringKey(mode.title)).tag(mode.rawValue)
                    }
                }
                .pickerStyle(.segmented)

                Picker(AppLocalization.string("语言"), selection: $languageCode) {
                    ForEach(AppLanguage.allCases, id: \.rawValue) { lang in
                        Text(AppLocalization.string(lang.displayName)).tag(lang.rawValue)
                    }
                }
                .pickerStyle(.menu)
                .accessibilityIdentifier("profile-language-picker")

                // Resolve feedback on each render so it follows later language changes.
                if didSwitchLanguage {
                    Text(AppLocalization.string("settings_language_switch_feedback"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                fieldLargeTextToggle
            }

            Section(AppLocalization.string("数据安全")) {
                ProfileStorageStatusCard(
                    backupStatusText: backupStatusText,
                    localStorageUsageText: localStorageUsageText,
                    storageCaptionText: storageCaptionText,
                    isRefreshing: isRefreshingStorageUsage,
                    onRefresh: { Task { await refreshLocalStorageUsage() } }
                )
                privacyStatus
                NavigationLink { DataManagementView(initialRoute: .backup) } label: {
                    HStack(spacing: AppSpacing.tight) {
                        Image(systemName: "externaldrive")
                            .foregroundStyle(Color.appPrimaryAction)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(AppLocalization.string("数据管理"))
                            Text(AppLocalization.string("先看风险，再备份、恢复、清理"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .accessibilityIdentifier("profile-data-management-link")
            }

            Section(AppLocalization.string("系统")) {
                NavigationLink { SettingsView() } label: {
                    Label(AppLocalization.string("更多设置"), systemImage: "gear")
                }
                .accessibilityIdentifier("profile-settings-link")
            }

            Section(AppLocalization.string("关于")) {
                ShareLink(item: AppStoreLinks.shareMessage()) {
                    Label(AppLocalization.string("profile.about.shareApp"), systemImage: "square.and.arrow.up")
                }
                .accessibilityIdentifier("profile-share-app-button")
                Link(destination: AppStoreLinks.writeReviewURL) {
                    Label(AppLocalization.string("profile.about.rateApp"), systemImage: "star.bubble")
                }
                .accessibilityIdentifier("profile-rate-app-link")
                NavigationLink { PrivacyPolicyView() } label: {
                    Label(AppLocalization.string("隐私政策"), systemImage: "hand.raised.fill")
                }
                NavigationLink { FeedbackView() } label: {
                    Label(AppLocalization.string("意见反馈"), systemImage: "envelope.fill")
                }
            }
        }
    }

    private var profileSurface: some View {
        Group {
            if usesExpandedProfile {
                expandedProfileLayout
            } else {
                compactProfileList
            }
        }
        .navigationTitle(AppLocalization.string("我的"))
        .onAppear {
            if cachedAvatarImage == nil, !userAvatarData.isEmpty {
                cachedAvatarImage = decodeAvatarImage()
            }
        }
        .onChange(of: userAvatarData) { _, _ in
            cachedAvatarImage = decodeAvatarImage()
        }
        .task {
            guard !hasLoadedStorageUsage else { return }
            hasLoadedStorageUsage = true
            await refreshLocalStorageUsage()
        }
        .onChange(of: languageCode) { _, newCode in
            if let lang = AppLanguage(rawValue: newCode) {
                AppLanguage.apply(lang)
                didSwitchLanguage = true
            }
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            Task {
                await refreshLocalStorageUsage()
            }
        }
        .onChange(of: selectedAvatarItem) { _, newItem in
            guard let newItem else { return }
            Task {
                await updateAvatar(from: newItem)
                selectedAvatarItem = nil
            }
        }
        .photosPicker(isPresented: $showAvatarPicker, selection: $selectedAvatarItem, matching: .images)
        .sheet(isPresented: $showUserNameEditor) {
            ProfileUserNameEditorSheet(
                userNameDraft: $userNameDraft,
                onCancel: { showUserNameEditor = false },
                onSave: {
                    userName = userNameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                    showUserNameEditor = false
                }
            )
        }
    }
}

extension ProfileTabView {
    @MainActor
    private func updateAvatar(from item: PhotosPickerItem) async {
        guard let image = await ImageDownsampleService.pickerImage(item) else { return }
        if let compressed = ImageDownsampleService.downsampledJPEGData(image, maxPixelSize: 320, compressionQuality: 0.82) {
            userAvatarData = compressed
        }
    }

    func refreshLocalStorageUsage() async {
        guard !isRefreshingStorageUsage else { return }
        isRefreshingStorageUsage = true
        defer { isRefreshingStorageUsage = false }

        let snapshot: (totalBytes: Int64, fileCount: Int)?
        do {
            snapshot = try await FileIOTaskRunner.run(
                priority: .utility,
                logContext: .init(
                    event: "profile.storage_usage_scan",
                    source: "ProfileTabView.refreshLocalStorageUsage",
                    category: .fileStorage
                )
            ) {
                ProfileStorageUsage.calculateLocalStorageUsage()
            }
        } catch {
            snapshot = nil
        }

        guard let snapshot else {
            localStorageUsageText = AppLocalization.string("读取失败")
            localStorageFileCount = 0
            lastStorageSampleAt = nil
            return
        }

        localStorageUsageText = ProfileStorageUsage.formattedFileSize(snapshot.totalBytes)
        localStorageFileCount = snapshot.fileCount
        lastStorageSampleAt = Date()
    }
}
