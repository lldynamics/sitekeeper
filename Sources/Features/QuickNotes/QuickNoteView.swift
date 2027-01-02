import SwiftUI

struct QuickNoteView: View {
    @Environment(DataStore.self) var store
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .body) var emptyStateHeight: CGFloat = 300
    @State var composerHeight: CGFloat = 0
    @Environment(\.expandedPhoneWorkspaceWidth) private var rootWorkspaceWidth
    let focusedNoteId: UUID?
    let embedsNavigationStack: Bool
    @State private var searchText = ""
    @State private var searchModel = QuickNoteSearchModel()
    @State var draftContent = ""
    @State var draftProjectId: UUID?
    @AppStorage(UserPreferenceKeys.dashboardCurrentProjectId) private var selectedProjectRaw = ""
    @State var hasExplicitDraftProject = false
    @State var draftAttachments: [QuickNoteAttachment] = []
    @State var editingNote: QuickNote?
    @State var previewAttachment: QuickNoteAttachment?
    @State private var showClearComposerConfirm = false
    @State var operationNotice: OperationToastNotice?
    @State var publishNotice: OperationToastNotice?
    @State var isPublishing = false
    @State var publishingNoteId: UUID?
    @State var lastSavedNoteId: UUID?
    @State var undoableDeletion = UndoableDeletionCoordinator()
    @State var didOpenFocusedNote = false
    @State var didRestoreDraft = false
    @State var workspaceSelection = QuickNoteWorkspaceSelection.all
    @State var quickFilter: QuickNoteQuickFilter = .all
    @State private var projectSearchText = ""
    @State private var containerWidth: CGFloat = 0
    @State var hasAttachmentActivity = false
    @State var draftSaveTask: Task<Void, Never>?
    @FocusState private var isProjectSearchFocused: Bool
    @ScaledMetric(relativeTo: .body) private var workspaceMinimumWidth: CGFloat = 820
    @AppStorage(UserPreferenceKeys.quickNoteDraftContent) var storedDraftContent = ""
    @AppStorage(UserPreferenceKeys.quickNoteDraftProjectId) var storedDraftProjectId = ""
    @AppStorage(UserPreferenceKeys.quickNoteDraftAttachments) var storedDraftAttachments = ""

    init(focusedNoteId: UUID? = nil, embedsNavigationStack: Bool = true) {
        self.focusedNoteId = focusedNoteId
        self.embedsNavigationStack = embedsNavigationStack
    }

    private var searchRequest: QuickNoteSearchRequest {
        QuickNoteSearchRequest(version: store.projectStore.fileSearchVersion,
                               keyword: searchText.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    var body: some View {
        Group {
            if embedsNavigationStack {
                NavigationStack {
                    quickNoteSurface
                        .phoneTabRoot(.quickNote)
                }
            } else {
                quickNoteSurface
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

    private var quickNoteSurface: some View {
        // Both panes and the composer keep one structural identity across width changes.
        HStack(spacing: 0) {
            workspaceProjectList
                // The outer workspace owns the screen safe area; this is an interior pane.
                .ignoresSafeArea(.container, edges: usesExpandedWorkspace ? .horizontal : [])
                .frame(width: workspaceSidebarWidth)
                .clipped()
                .opacity(usesExpandedWorkspace ? 1 : 0)
                .allowsHitTesting(usesExpandedWorkspace)
                .accessibilityHidden(!usesExpandedWorkspace)

            noteList
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .overlay(alignment: .leading) {
            if usesExpandedWorkspace {
                ExpandedPhoneColumnDivider()
                    .frame(width: 1)
                    .offset(x: workspaceSidebarWidth - 0.5)
            }
        }
        .background(alignment: .leading) {
            if usesExpandedWorkspace {
                HStack(spacing: 0) {
                    Color(.secondarySystemGroupedBackground)
                        .frame(width: workspaceSidebarWidth)
                    Color.appCanvasBackground
                }
                .ignoresSafeArea(.container, edges: [.bottom, .trailing])
            } else {
                Color.appCanvasBackground.ignoresSafeArea()
            }
        }
        .modifier(ExpandedPhoneScrollEdgeModifier(isExpanded: usesExpandedWorkspace))
        .navigationTitle(AppLocalization.string("随手记"))
        .navigationBarTitleDisplayMode(dynamicTypeSize.isAccessibilitySize ? .inline : .automatic)
        .searchable(text: $searchText, prompt: AppLocalization.string("搜索随手记"))
        .task(id: searchRequest) {
            await searchModel.refresh(notes: store.quickNotes, projects: store.projects, keyword: searchText)
        }
        .scrollDismissesKeyboard(.interactively)
        .onChange(of: draftContent) { _, _ in
            followWorkspaceSelectionIfDraftIsEmpty()
            scheduleDraftStateSave()
        }
        .onChange(of: draftAttachments.map(\.id)) { _, _ in
            followWorkspaceSelectionIfDraftIsEmpty()
            saveDraftState()
        }
        .onChange(of: selectedProjectRaw) { _, _ in
            if !hasDraft { hasExplicitDraftProject = false }
            followWorkspaceSelectionIfDraftIsEmpty()
        }
        .onChange(of: draftProjectId) { _, _ in saveDraftState() }
        .onChange(of: store.loadState) { _, state in
            guard state == .ready, let id = draftProjectId,
                  !store.projects.contains(where: { $0.id == id }) else { return }
            draftProjectId = nil
        }
        .onChange(of: usesExpandedWorkspace) { _, expanded in
            if !expanded { isProjectSearchFocused = false }
        }
        .sheet(item: $editingNote) { note in
            QuickNoteEditSheet(note: note, projects: store.projects) { updated in
                saveEditedNote(original: note, updated: updated)
            } onDelete: { target in
                deleteNotes([target])
            }
        }
        .sheet(item: $previewAttachment) { attachment in
            QuickNoteAttachmentPreview(attachment: attachment)
        }
        .confirmationDialog(AppLocalization.string("清空当前草稿？"), isPresented: $showClearComposerConfirm, titleVisibility: .visible) {
            Button(AppLocalization.string("清空草稿"), role: .destructive) {
                clearComposerDraft(deleteFiles: true)
            }
            Button(AppLocalization.string("取消"), role: .cancel) {}
        } message: {
            Text(AppLocalization.string("将清空文字、附件和关联工程。"))
        }
        .onAppear {
            restoreDraftIfNeeded()
            followWorkspaceSelectionIfDraftIsEmpty()
            openFocusedNoteIfNeeded()
        }
        .onDisappear {
            saveDraftState()
            undoableDeletion.flushPendingCommit()
        }
        .operationToast(notice: $operationNotice)
    }
}

extension QuickNoteView {
    var usesExpandedWorkspace: Bool {
        ExpandedPhoneWorkspaceLayout.isAvailable(width: availableWorkspaceWidth, minimumWidth: workspaceMinimumWidth)
    }

    private var availableWorkspaceWidth: CGFloat {
        rootWorkspaceWidth > 0 ? rootWorkspaceWidth : containerWidth
    }

    private var workspaceSidebarWidth: CGFloat {
        usesExpandedWorkspace ? ExpandedPhoneWorkspaceLayout.sidebarWidth(
            containerWidth: availableWorkspaceWidth, minimumWorkspaceWidth: workspaceMinimumWidth
        ) : 0
    }

    private var hasDraft: Bool {
        !draftContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !draftAttachments.isEmpty
    }

    var visibleNotes: [QuickNote] {
        if workspaceSelection == .all, publishingNoteId == nil, quickFilter == .all { return searchModel.notes }
        return searchModel.notes.filter { note in
            guard note.id != publishingNoteId else { return false }
            guard quickFilter.matches(note) else { return false }
            switch workspaceSelection {
            case .all: return true
            case .unlinked: return note.projectId == nil
            case let .project(id): return note.projectId == id
            }
        }
    }

    var workspaceTitle: String {
        switch workspaceSelection {
        case .all: AppLocalization.string("quick_note_workspace_all")
        case .unlinked: AppLocalization.string("quick_note_composer_no_project_option")
        case let .project(id): store.projectStore.projectsByID[id]?.name
                ?? AppLocalization.string("quick_note_workspace_missing_project")
        }
    }

    private var draftProjectBinding: Binding<UUID?> {
        Binding(get: { draftProjectId }, set: { id in
            guard !isPublishing, !hasAttachmentActivity else { return }
            hasExplicitDraftProject = true
            draftProjectId = id
        })
    }

    private var workspaceProjectList: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(AppLocalization.string("quick_note_workspace_projects"))
                .font(.headline)
                .padding(.horizontal, 16)
            TextField(AppLocalization.string("quick_note_workspace_search_projects"), text: $projectSearchText)
                .focused($isProjectSearchFocused)
                .textFieldStyle(.roundedBorder)
                .padding(.horizontal, 16)
                .accessibilityIdentifier("quick-note-project-search")
            List {
                workspaceProjectRow(title: AppLocalization.string("quick_note_workspace_all"), selection: .all)
                workspaceProjectRow(title: AppLocalization.string("quick_note_composer_no_project_option"), selection: .unlinked)
                ForEach(store.projects.filter { projectSearchText.isEmpty || $0.name.localizedStandardContains(projectSearchText) }) { project in
                    workspaceProjectRow(title: project.name, selection: .project(project.id))
                }
            }
            .listStyle(.plain)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .modifier(ExpandedPhoneSidebarScrollModifier(isExpanded: usesExpandedWorkspace))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.top, 16)
        .background(Color(.secondarySystemGroupedBackground), ignoresSafeAreaEdges: [])
        .accessibilityIdentifier("quick-note-projects-pane")
    }

    private func workspaceProjectRow(title: String, selection: QuickNoteWorkspaceSelection) -> some View {
        Button {
            hasExplicitDraftProject = false
            workspaceSelection = selection
            followWorkspaceSelectionIfDraftIsEmpty()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: selection == .all ? "tray.full" : "building.2")
                    .foregroundStyle(Color.appPrimaryAction)
                Text(title)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if workspaceSelection == selection {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.appPrimaryAction)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(maxWidth: usesExpandedWorkspace ? .infinity : nil, alignment: .leading)
        .contentShape(Rectangle())
        .listRowInsets(usesExpandedWorkspace ? EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12) : nil)
        .listRowBackground(
            (workspaceSelection == selection ? Color.appPrimarySurfaceSubtle : Color.clear)
                .overlay(alignment: .leading) {
                    if workspaceSelection == selection {
                        Rectangle()
                            .fill(Color.appPrimaryAction)
                            .frame(width: 3)
                    }
                }
        )
        .accessibilityAddTraits(workspaceSelection == selection ? .isSelected : [])
    }

    func followWorkspaceSelectionIfDraftIsEmpty() {
        guard !hasDraft, !hasAttachmentActivity, !isPublishing, !hasExplicitDraftProject else { return }
        switch workspaceSelection {
        case .all: draftProjectId = store.currentEntryProjectID
        case .unlinked: draftProjectId = nil
        case let .project(id): draftProjectId = id
        }
    }

    var messageComposer: some View {
        VStack(spacing: 0) {
            QuickNoteProjectSelectionCard(projects: store.projects, projectId: draftProjectBinding,
                                          title: AppLocalization.string("quick_note_workspace_draft_project"))
                .disabled(isPublishing || hasAttachmentActivity)
                .padding(.horizontal, 12)
                .background(.regularMaterial)
            if hasAttachmentActivity {
                Text(String(format: AppLocalization.string("quick_note_workspace_attachment_in_progress"), draftProjectTitle))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                    .padding(.top, 8)
            } else if hasDraft, workspaceSelection != .all, !draftMatchesWorkspaceSelection {
                Text(String(format: AppLocalization.string("quick_note_workspace_draft_keeps_project"), draftProjectTitle))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                    .padding(.top, 8)
            }
            QuickNoteComposerView(
                projects: store.projects,
                content: $draftContent,
                projectId: $draftProjectId,
                attachments: $draftAttachments,
                mode: .compact,
                isPublishing: isPublishing,
                usesWorkspaceBackground: usesExpandedWorkspace,
                onPublish: {
                    publishDraft()
                },
                onPreview: { previewAttachment = $0 },
                onAttachmentAdded: { _ in
                    saveDraftState()
                },
                onAttachmentRemoved: { removed in
                DataStoreDeferredFileCleanup.quickNoteAttachments(
                    store.unusedNoteAttachments([removed], drafts: draftAttachments), summary: "quickNoteComposer.removeAttachment"
                )?.perform()
                    saveDraftState()
                },
                onDiscardDraftRequest: {
                    showClearComposerConfirm = true
                },
                onAttachmentActivityChange: { isActive in
                    hasAttachmentActivity = isActive
                    if !isActive { followWorkspaceSelectionIfDraftIsEmpty() }
                }
            )
            .disabled(isPublishing)
            .operationToast(notice: $publishNotice)
        }
        .background(
            usesExpandedWorkspace ? AnyShapeStyle(Color(.secondarySystemGroupedBackground)) : AnyShapeStyle(.bar),
            ignoresSafeAreaEdges: usesExpandedWorkspace ? .bottom : .all
        )
    }

    private var draftMatchesWorkspaceSelection: Bool {
        switch workspaceSelection {
        case .all: true
        case .unlinked: draftProjectId == nil
        case let .project(id): draftProjectId == id
        }
    }

    private var draftProjectTitle: String {
        draftProjectId.flatMap { store.projectStore.projectsByID[$0]?.name }
            ?? AppLocalization.string("quick_note_composer_no_project_option")
    }
}

enum QuickNoteWorkspaceSelection: Equatable {
    case all
    case unlinked
    case project(UUID)
}

enum QuickNoteQuickFilter: String, CaseIterable, Identifiable {
    case all
    case unorganized
    case photo
    case audio
    case file

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: AppLocalization.string("全部")
        case .unorganized: AppLocalization.string("quick_note_filter_unorganized")
        case .photo: AppLocalization.string("quick_note_filter_photo")
        case .audio: AppLocalization.string("quick_note_filter_audio")
        case .file: AppLocalization.string("quick_note_filter_file")
        }
    }

    var systemImage: String {
        switch self {
        case .all: "tray.full"
        case .unorganized: "sparkles"
        case .photo: "photo"
        case .audio: "waveform"
        case .file: "doc"
        }
    }

    func matches(_ note: QuickNote) -> Bool {
        switch self {
        case .all:
            return true
        case .unorganized:
            return QuickNoteConversionMarkerStore.markers(for: note.id).isEmpty
        case .photo:
            return note.attachments.contains { [.photo, .drawing, .video].contains($0.attachmentKind) }
        case .audio:
            return note.attachments.contains { $0.attachmentKind == .audio }
        case .file:
            return note.attachments.contains { $0.attachmentKind == .file }
        }
    }
}
