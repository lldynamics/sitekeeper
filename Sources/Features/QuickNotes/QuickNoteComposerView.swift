import SwiftUI

struct QuickNoteComposerView: View {
    let projects: [Project]
    @Binding var content: String
    @Binding var projectId: UUID?
    @Binding var attachments: [QuickNoteAttachment]
    var mode: QuickNoteComposerMode = .full
    var isPublishing = false
    var usesWorkspaceBackground = false
    let onPublish: () -> Void
    let onPreview: (QuickNoteAttachment) -> Void
    var onAttachmentAdded: (QuickNoteAttachment) -> Void = { _ in }
    var onAttachmentRemoved: (QuickNoteAttachment) -> Void = { _ in }
    var onDiscardDraftRequest: () -> Void = {}
    var onAttachmentActivityChange: (Bool) -> Void = { _ in }
    @FocusState private var isContentFocused: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .body) private var horizontalActionsMinimumWidth: CGFloat = 330
    @State private var composerWidth: CGFloat = 0
    @State private var hasAttachmentActivity = false
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(UserPreferenceKeys.quickNoteDictationLocale) private var dictationLocaleRaw = QuickNoteDictationLocaleOption.auto.rawValue
    @State private var dictation = QuickNoteSpeechDictationController()

    private var trimmedContent: String {
        content.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canPublish: Bool {
        !trimmedContent.isEmpty || !attachments.isEmpty
    }

    @ViewBuilder
    var body: some View {
        Group {
            composer
        }.onChange(of: scenePhase) { _, phase in
            if phase == .background { dictation.finishImmediately() }
        }
    }

    @ViewBuilder private var composer: some View {
        if mode == .compact {
            compactComposerContent
        } else {
            Section {
                fullComposerContent
                    .onDisappear {
                        dictation.finishImmediately()
                    }
            }
        }
    }

    private var compactComposerContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !dynamicTypeSize.isAccessibilitySize {
                Text(AppLocalization.string("quick_note_composer_capture_hint"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if !attachments.isEmpty {
                QuickNoteAttachmentStrip(
                    attachments: attachments,
                    onPreview: onPreview,
                    onRemove: removeAttachment(_:)
                )
            }

            TextField(mode.placeholder, text: $content, axis: .vertical)
                .focused($isContentFocused)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 1...3 : 2...4)
                .textFieldStyle(.plain)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .frame(minHeight: 60, alignment: .topLeading)
                .background(
                    RoundedRectangle(cornerRadius: AppCornerRadius.medium, style: .continuous)
                        .fill(usesWorkspaceBackground ? Color.appSubCardBackground : Color.appCardBackground)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: AppCornerRadius.medium, style: .continuous)
                        .stroke(
                            isContentFocused ? Color.appPrimaryAction : Color.appEngineeringStroke,
                            lineWidth: isContentFocused ? 1.5 : 1
                        )
                )
                .accessibilityLabel(AppLocalization.string("quick_note_composer_input_accessibility_label"))
                .accessibilityHint(AppLocalization.string("quick_note_composer_capture_hint"))
                .accessibilityIdentifier("quick-note-content-input")

            compactActionsLayout {
                compactActionTools
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 8) {
                    dictationLocaleMenu
                    dictationButton
                    publishButton
                }
                .frame(maxWidth: usesVerticalActions ? .infinity : nil, alignment: .trailing)
            }
            dictationErrorRow
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            usesWorkspaceBackground ? AnyShapeStyle(Color(.secondarySystemGroupedBackground)) : AnyShapeStyle(.bar),
            ignoresSafeAreaEdges: usesWorkspaceBackground ? [] : .all
        )
        .background {
            GeometryReader { geometry in
                Color.clear
                    .onAppear { composerWidth = geometry.size.width }
                    .onChange(of: geometry.size.width) { _, width in composerWidth = width }
            }
        }
        .overlay(alignment: .top) {
            Divider()
        }
        .onDisappear {
            dictation.finishImmediately()
        }
    }

    private var compactActionTools: some View {
        QuickNoteAttachmentPickerBar(
            projectName: projectName(projectId),
            mode: .compact,
            onDiscardDraftRequest: canPublish && !hasAttachmentActivity && !dictation.isBusy ? onDiscardDraftRequest : nil,
            onActivityChange: attachmentActivityChanged
        ) { attachment in
            attachments.append(attachment)
            onAttachmentAdded(attachment)
        }
        .disabled(dictation.isBusy || isPublishing)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var compactActionsLayout: AnyLayout {
        if usesVerticalActions {
            AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
        } else {
            AnyLayout(HStackLayout(alignment: .center, spacing: 12))
        }
    }

    private var usesVerticalActions: Bool {
        dynamicTypeSize.isAccessibilitySize || composerWidth - 24 < horizontalActionsMinimumWidth
    }

    private var dictationLocaleMenu: some View {
        Menu {
            Picker(AppLocalization.string("quick_note_dictation_locale_label"), selection: $dictationLocaleRaw) {
                ForEach(QuickNoteDictationLocaleOption.allCases) { option in
                    Text(option.displayName).tag(option.rawValue)
                }
            }
        } label: {
            Image(systemName: "globe")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.bordered)
        .disabled(isPublishing || hasAttachmentActivity || dictation.isBusy)
        .accessibilityLabel(AppLocalization.string("quick_note_dictation_locale_label"))
    }

    @ViewBuilder
    private var dictationErrorRow: some View {
        if let dictationError = dictation.errorMessage, !dictationError.isEmpty {
            HStack(spacing: 8) {
                Text(dictationError)
                    .font(.caption2)
                    .foregroundStyle(Color.appRisk)
                    .fixedSize(horizontal: false, vertical: true)
                if dictation.needsSettingsGuidance,
                   let settingsURL = URL(string: UIApplication.openSettingsURLString) {
                    Link(AppLocalization.string("quick_note_dictation_open_settings"), destination: settingsURL)
                        .font(.caption2.weight(.semibold))
                }
            }
        }
    }

    private var dictationButton: some View {
        Button {
            dictation.toggleDictation { text in
                let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
                content = trimmed.isEmpty ? text : "\(content)\n\(text)"
                AppHaptics.success()
            }
        } label: {
            Image(systemName: dictation.isDictating ? "stop.circle.fill" : "waveform.and.mic")
                .font(.title3)
                .foregroundStyle(dictation.isDictating ? Color.appRisk : Color.appPrimaryAction)
                .frame(minWidth: 44, minHeight: 44)
        }
        .buttonStyle(.bordered)
        .accessibilityLabel(AppLocalization.string(dictation.isDictating ? "quick_note_dictation_stop" : "quick_note_dictation_start"))
        .disabled(isPublishing || hasAttachmentActivity || dictation.isFinishing)
        .accessibilityIdentifier("quick-note-dictation-button")
    }

    private var publishButton: some View {
        Button(action: onPublish) {
            HStack(spacing: 6) {
                if isPublishing {
                    ProgressView().controlSize(.small)
                }
                Text(AppLocalization.string(isPublishing ? "quick_note_composer_saving" : "quick_note_composer_save_button"))
                    .font(.body.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(minWidth: 76)
        }
        .buttonStyle(.appProminent())
        .disabled(!canPublish || isPublishing || hasAttachmentActivity || dictation.isBusy)
        .accessibilityLabel(AppLocalization.string(isPublishing ? "quick_note_composer_saving" : "quick_note_composer_send_accessibility_label"))
        .accessibilityIdentifier("quick-note-publish")
    }
}

extension QuickNoteComposerView {
    private var fullComposerContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField(mode.placeholder, text: $content, axis: .vertical)
                .focused($isContentFocused)
                .accessibilityIdentifier("quick-note-content-input")
                .lineLimit(5...12)
                .textFieldStyle(.plain)
                .padding(10)
                .frame(minHeight: 128, alignment: .topLeading)
                .background(RoundedRectangle(cornerRadius: AppCornerRadius.medium, style: .continuous).fill(Color.appSubCardBackground))
                .overlay(
                    RoundedRectangle(cornerRadius: AppCornerRadius.medium, style: .continuous)
                        .stroke(
                            isContentFocused ? Color.appPrimaryAction : Color.appEngineeringStroke,
                            lineWidth: isContentFocused ? 1.5 : 1
                        )
                )

            if !attachments.isEmpty {
                QuickNoteAttachmentStrip(
                    attachments: attachments,
                    onPreview: onPreview,
                    onRemove: removeAttachment(_:)
                )
            }

            QuickNoteAttachmentPickerBar(
                projectName: projectName(projectId),
                mode: .full,
                onActivityChange: attachmentActivityChanged
            ) { attachment in
                attachments.append(attachment)
                onAttachmentAdded(attachment)
            }
            .disabled(dictation.isBusy || isPublishing)

            HStack(spacing: 8) {
                dictationLocaleMenu
                dictationButton
                Spacer(minLength: 0)
            }
            dictationErrorRow

            HStack(spacing: 10) {
                Picker(AppLocalization.string("quick_note_composer_project_picker_title"), selection: $projectId) {
                    Text(AppLocalization.string("quick_note_composer_no_project_option")).tag(nil as UUID?)
                    ForEach(projects) { project in
                        Text(project.name).tag(project.id as UUID?)
                    }
                }
                .labelsHidden()
                .disabled(hasAttachmentActivity)
                .frame(maxWidth: .infinity, alignment: .leading)

                if canPublish && !hasAttachmentActivity && !dictation.isBusy {
                    Button(AppLocalization.string("quick_note_composer_discard_draft_button"), role: .destructive) {
                        onDiscardDraftRequest()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
            .padding(.vertical, 4)
            .appKeyboardToolbar {
                HStack {
                    Spacer()
                    Button(AppLocalization.string("quick_note_composer_done_button")) { isContentFocused = false }
                    .accessibilityIdentifier("keyboard-done")
                }
            }
    }

    private func removeAttachment(_ attachment: QuickNoteAttachment) {
        attachments.removeAll { $0.id == attachment.id }
        onAttachmentRemoved(attachment)
    }

    private func attachmentActivityChanged(_ isActive: Bool) {
        hasAttachmentActivity = isActive
        onAttachmentActivityChange(isActive)
    }

    private func projectName(_ id: UUID?) -> String {
        guard let id else { return "" }
        return projects.first(where: { $0.id == id })?.name ?? ""
    }
}

struct QuickNoteProjectSelectionCard: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let projects: [Project]
    @Binding var projectId: UUID?
    var title = AppLocalization.string("quick_note_current_project_title")

    private var selectedProjectName: String {
        guard let projectId else { return AppLocalization.string("quick_note_composer_no_project_option") }
        return projects.first(where: { $0.id == projectId })?.name
            ?? AppLocalization.string("quick_note_composer_no_project_option")
    }

    var body: some View {
        Menu {
            Picker(AppLocalization.string("quick_note_composer_link_project_picker_title"), selection: $projectId) {
                Text(AppLocalization.string("quick_note_composer_no_project_option")).tag(nil as UUID?)
                ForEach(projects) { project in
                    Text(project.name).tag(project.id as UUID?)
                }
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: projectId == nil ? "building.2" : "building.2.fill")
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        Text(title).font(.caption).foregroundStyle(.secondary)
                        Text(selectedProjectName).font(.subheadline.weight(.semibold))
                    }
                    .fixedSize()
                    Text(selectedProjectName)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.down").font(.caption.bold())
            }
            .foregroundStyle(Color.appPrimaryAction)
            .padding(.horizontal, 12)
            .padding(.vertical, dynamicTypeSize.isAccessibilitySize ? 6 : 0)
            .frame(minHeight: 44)
            .background(Color.appPrimarySurfaceSubtle, in: RoundedRectangle(cornerRadius: AppCornerRadius.medium, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: AppCornerRadius.medium, style: .continuous)
                    .stroke(Color.appPrimaryAction.opacity(0.32), lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(AppLocalization.string("quick_note_composer_link_project_picker_title"))
        .accessibilityValue(selectedProjectName)
        .accessibilityIdentifier("quick-note-project-selector")
    }
}

enum QuickNoteComposerMode {
    case full
    case compact

    var placeholder: String {
        switch self {
        case .full:
            return AppLocalization.string("quick_note_composer_full_placeholder")
        case .compact:
            return AppLocalization.string("quick_note_composer_compact_placeholder")
        }
    }
}
