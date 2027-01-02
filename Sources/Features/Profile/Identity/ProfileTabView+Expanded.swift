import SwiftUI
import PhotosUI

extension ProfileTabView {
    private var availableWorkspaceWidth: CGFloat {
        rootWorkspaceWidth > 0 ? rootWorkspaceWidth : containerWidth
    }

    var usesExpandedProfile: Bool {
        ExpandedPhoneWorkspaceLayout.isAvailable(width: availableWorkspaceWidth,
                                                 minimumWidth: expandedPhoneMinimumWidth)
    }

    private var profileSidebarWidth: CGFloat {
        ExpandedPhoneWorkspaceLayout.sidebarWidth(containerWidth: availableWorkspaceWidth,
                                                 minimumWorkspaceWidth: expandedPhoneMinimumWidth)
    }

    var expandedProfileLayout: some View {
        HStack(alignment: .top, spacing: 0) {
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: AppSpacing.relaxed) {
                    profileWorkspaceCard {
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
                    }
                    profileWorkspaceCard(title: AppLocalization.string("数据安全")) {
                        ProfileStorageStatusCard(
                            backupStatusText: backupStatusText,
                            localStorageUsageText: localStorageUsageText,
                            storageCaptionText: storageCaptionText,
                            isRefreshing: isRefreshingStorageUsage,
                            onRefresh: { Task { await refreshLocalStorageUsage() } }
                        )
                        privacyStatus
                        NavigationLink { DataManagementView(initialRoute: .backup) } label: {
                            Label(AppLocalization.string("数据管理"), systemImage: "externaldrive")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.appProminent())
                        .accessibilityIdentifier("profile-data-management-link")
                    }
                }
                .padding(AppSpacing.relaxed)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .modifier(ExpandedPhoneSidebarScrollModifier(
                isExpanded: true,
                paneBackground: Color(.systemGroupedBackground)
            ))
            .frame(width: profileSidebarWidth)
            .clipped()
            .accessibilityIdentifier("profile-expanded-identity-safety-pane")

            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: AppSpacing.relaxed) {
                    profileWorkspaceCard(title: AppLocalization.string("快捷设置")) {
                        Toggle(AppLocalization.string("公制单位"), isOn: $useMetric)
                            .frame(minHeight: 44)
                        Divider()
                        HStack(spacing: AppSpacing.normal) {
                            Text(AppLocalization.string("配色"))
                            themeSwatchDots
                            Spacer(minLength: AppSpacing.normal)
                            Picker(AppLocalization.string("配色"), selection: $appTheme) {
                                ForEach(AppTheme.allCases, id: \.rawValue) { theme in
                                    Text(theme.displayName).tag(theme.rawValue)
                                }
                            }
                            .pickerStyle(.menu)
                            .labelsHidden()
                            .accessibilityIdentifier("profile-theme-picker")
                        }
                        .frame(minHeight: 44)
                        Divider()
                        VStack(alignment: .leading, spacing: AppSpacing.tight) {
                            Text(AppLocalization.string("主题"))
                            Picker(AppLocalization.string("主题"), selection: $appearanceMode) {
                                ForEach(AppAppearanceMode.allCases, id: \.rawValue) { mode in
                                    Text(LocalizedStringKey(mode.title)).tag(mode.rawValue)
                                }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                        }
                        Divider()
                        HStack(spacing: AppSpacing.normal) {
                            Text(AppLocalization.string("语言"))
                            Spacer(minLength: AppSpacing.normal)
                            Picker(AppLocalization.string("语言"), selection: $languageCode) {
                                ForEach(AppLanguage.allCases, id: \.rawValue) { lang in
                                    Text(AppLocalization.string(lang.displayName)).tag(lang.rawValue)
                                }
                            }
                            .pickerStyle(.menu)
                            .labelsHidden()
                            .accessibilityIdentifier("profile-language-picker")
                        }
                        .frame(minHeight: 44)
                        if didSwitchLanguage {
                            Text(AppLocalization.string("settings_language_switch_feedback"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Divider()
                        fieldLargeTextToggle
                    }
                    profileWorkspaceCard {
                        NavigationLink { SettingsView() } label: {
                            Label(AppLocalization.string("更多设置"), systemImage: "gear")
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        }
                        .accessibilityIdentifier("profile-settings-link")
                    }
                    profileWorkspaceCard(title: AppLocalization.string("关于")) {
                        ShareLink(item: AppStoreLinks.shareMessage()) {
                            Label(AppLocalization.string("profile.about.shareApp"), systemImage: "square.and.arrow.up")
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        }
                        .accessibilityIdentifier("profile-share-app-button")
                        Divider()
                        Link(destination: AppStoreLinks.writeReviewURL) {
                            Label(AppLocalization.string("profile.about.rateApp"), systemImage: "star.bubble")
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        }
                        .accessibilityIdentifier("profile-rate-app-link")
                        Divider()
                        NavigationLink { PrivacyPolicyView() } label: {
                            Label(AppLocalization.string("隐私政策"), systemImage: "hand.raised.fill")
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        }
                        Divider()
                        NavigationLink { FeedbackView() } label: {
                            Label(AppLocalization.string("意见反馈"), systemImage: "envelope.fill")
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        }
                    }
                }
                .padding(AppSpacing.relaxed)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .scrollIndicators(.visible)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityIdentifier("profile-expanded-settings-pane")
        }
        .overlay(alignment: .leading) {
            ExpandedPhoneColumnDivider()
                .frame(width: 1)
                .offset(x: profileSidebarWidth - 0.5)
        }
        .background(Color(.systemGroupedBackground), ignoresSafeAreaEdges: .all)
        .modifier(ExpandedPhoneScrollEdgeModifier(isExpanded: true))
    }

    private func profileWorkspaceCard<Content: View>(
        title: String? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: AppSpacing.normal) {
            if let title {
                Text(title)
                    .font(.title3.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
            }
            content()
        }
        .padding(AppSpacing.relaxed)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
        .overlay {
            RoundedRectangle(cornerRadius: 16)
                .stroke(Color.appStrokeSecondary, lineWidth: 0.5)
        }
    }
}
