import SwiftUI

struct ProjectAcceptanceEditorSheet: View {
    let projectID: UUID
    let expected: ProjectAcceptanceRecord?
    let candidatePhotos: [AcceptancePhotoAttachment]
    @Environment(DataStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var record: ProjectAcceptanceRecord
    @State private var newItemTitle = ""
    @State private var showAllLogPhotos = false
    @State private var isSaving = false
    @State private var errorMessage: String?

    init(
        projectID: UUID,
        record: ProjectAcceptanceRecord,
        expected: ProjectAcceptanceRecord?,
        candidatePhotos: [AcceptancePhotoAttachment]
    ) {
        self.projectID = projectID
        self.expected = expected
        self.candidatePhotos = Self.photoChoices(for: record, logPhotos: candidatePhotos)
        _record = State(initialValue: record)
    }

    // Keep the original selection available even if its source log was deleted,
    // or the user temporarily deselects a restored image while editing.
    private static func photoChoices(
        for record: ProjectAcceptanceRecord, logPhotos: [AcceptancePhotoAttachment]
    ) -> [AcceptancePhotoAttachment] {
        var seen = Set<String>()
        let linked = Dictionary(record.photoFileNames.map { (AttachmentStoragePath.comparisonKey($0), $0) },
                                uniquingKeysWith: { first, _ in first })
        var choices = logPhotos.compactMap { photo -> AcceptancePhotoAttachment? in
            let key = AttachmentStoragePath.comparisonKey(photo.fileName)
            guard seen.insert(key).inserted else { return nil }
            guard let name = linked[key] else { return photo }
            return AcceptancePhotoAttachment(fileName: name, dateText: photo.dateText, tagText: photo.tagText, note: photo.note)
        }
        for name in record.photoFileNames where seen.insert(AttachmentStoragePath.comparisonKey(name)).inserted {
            choices.append(AcceptancePhotoAttachment(
                fileName: name, dateText: Formatters.displayDateText(record.inspectedAt),
                tagText: AppLocalization.string("acceptance.photos.sectionTitle"), note: ""
            ))
        }
        return choices
    }

    private var filteredPhotos: [AcceptancePhotoAttachment] {
        // A source log may disappear while this sheet is open. Its pending selection
        // must remain removable if the save-time availability check rejects it.
        let choices = Self.photoChoices(for: record, logPhotos: candidatePhotos)
        if showAllLogPhotos { return choices }
        let preferredTags = Set([PhotoTag.hiddenWork.displayName, PhotoTag.completionAcceptance.displayName])
        let linked = Set(record.photoFileNames).union(expected?.photoFileNames ?? [])
        let preferred = choices.filter { preferredTags.contains($0.tagText) || linked.contains($0.fileName) }
        return preferred.isEmpty ? choices : preferred
    }

    var body: some View {
        NavigationStack {
            Form {
                basicInfoSection
                checklistSection
                photoSelectionSection
                if let errorMessage {
                    Section {
                        Text(errorMessage).foregroundStyle(Color.appRisk)
                    }
                }
            }
            .disabled(isSaving)
            .navigationTitle(AppLocalization.string("acceptance.editor.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AppLocalization.string("取消")) { dismiss() }.disabled(isSaving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(AppLocalization.string("保存")) { Task { await save() } }
                        .disabled(isSaving)
                        .accessibilityIdentifier("acceptance.editor.save")
                }
            }
            .interactiveDismissDisabled(isSaving)
        }
    }

    private var basicInfoSection: some View {
        Section(AppLocalization.string("acceptance.section.basic")) {
            TextField(AppLocalization.string("acceptance.field.title"), text: $record.title)
                .accessibilityIdentifier("acceptance.editor.titleField")
            TextField(AppLocalization.string("acceptance.field.location"), text: $record.location)
            TextField(AppLocalization.string("acceptance.field.inspector"), text: $record.inspector)
            DatePicker(AppLocalization.string("日期"), selection: $record.inspectedAt.daySelection, displayedComponents: .date)
            TextField(AppLocalization.string("acceptance.field.conclusion"), text: $record.conclusion, axis: .vertical)
                .lineLimit(2...5)
        }
    }

    private var allItemsPassed: Bool {
        !record.items.isEmpty && record.items.allSatisfy(\.isPassed)
    }

    private var checklistSection: some View {
        Section {
            if !record.items.isEmpty {
                HStack(spacing: AppSpacing.tight) {
                    Text("\(record.passedCount)/\(record.items.count)")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(allItemsPassed ? Color.appSuccess : Color.secondary)
                    Spacer(minLength: 0)
                    Button {
                        let target = !allItemsPassed
                        for index in record.items.indices {
                            record.items[index].isPassed = target
                        }
                        AppHaptics.impact(.light)
                    } label: {
                        Label(
                            AppLocalization.string(allItemsPassed ? "acceptance.action.uncheckAll" : "acceptance.action.passAll"),
                            systemImage: allItemsPassed ? "arrow.uturn.backward.circle" : "checkmark.circle.fill"
                        )
                        .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .tint(allItemsPassed ? Color.secondary : Color.appSuccess)
                    .accessibilityIdentifier("acceptance.editor.toggleAll")
                }
            }
            ForEach($record.items) { $item in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 4) {
                        Button {
                            item.isPassed.toggle()
                            AppHaptics.impact(.light)
                        } label: {
                            Image(systemName: item.isPassed ? "checkmark.circle.fill" : "circle")
                                .font(.title3)
                                .foregroundStyle(item.isPassed ? Color.appSuccess : Color.secondary)
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(item.title.isEmpty ? AppLocalization.string("acceptance.item.placeholder") : item.title)
                        .accessibilityValue(AppLocalization.string(item.isPassed ? "acceptance.item.passed" : "acceptance.item.pending"))
                        TextField(AppLocalization.string("acceptance.item.placeholder"), text: $item.title, axis: .vertical)
                            .lineLimit(1...3)
                    }
                    TextField(AppLocalization.string("备注"), text: $item.note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.leading, 48)
                }
                .padding(.vertical, 2)
            }
            .onDelete { offsets in
                record.items.remove(atOffsets: offsets)
            }

            HStack {
                TextField(AppLocalization.string("acceptance.item.addPlaceholder"), text: $newItemTitle)
                Button(AppLocalization.string("添加")) {
                    let trimmed = newItemTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return }
                    record.items.append(ProjectAcceptanceChecklistItem(title: trimmed))
                    newItemTitle = ""
                }
                .disabled(newItemTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        } header: {
            Text(AppLocalization.string("acceptance.template.checklist"))
        }
    }

    private var photoSelectionSection: some View {
        Section {
            if candidatePhotos.isEmpty && record.photoFileNames.isEmpty {
                Text(AppLocalization.string("acceptance.photos.empty"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                Toggle(AppLocalization.string("acceptance.photos.showAllLogs"), isOn: $showAllLogPhotos)
                ForEach(filteredPhotos, id: \.fileName) { photo in
                    let isSelected = record.photoFileNames.contains(photo.fileName)
                    Button {
                        togglePhoto(photo.fileName)
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(isSelected ? Color.appPrimaryAction : Color.secondary)
                            AsyncPhotoThumbnailImageView(fileName: photo.fileName, maxPointSize: 44) { image in
                                image.resizable().scaledToFill()
                            } placeholder: {
                                Color.appMutedSurface
                            }
                            .frame(width: 44, height: 44)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(photo.dateText) · \(photo.tagText)")
                                    .font(.subheadline)
                                    .foregroundStyle(.primary)
                                if !photo.note.isEmpty {
                                    Text(photo.note)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                }
                            }
                            Spacer(minLength: 0)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        } header: {
            Text(AppLocalization.string("acceptance.photos.sectionTitle"))
        } footer: {
            Text(AppLocalization.string("acceptance.photos.footer"))
        }
    }

    private func togglePhoto(_ fileName: String) {
        if let index = record.photoFileNames.firstIndex(of: fileName) {
            record.photoFileNames.remove(at: index)
        } else {
            record.photoFileNames.append(fileName)
        }
    }

    private func save() async {
        isSaving = true
        defer { isSaving = false }
        var value = record
        value.title = value.title.trimmingCharacters(in: .whitespacesAndNewlines)
        value.location = value.location.trimmingCharacters(in: .whitespacesAndNewlines)
        value.inspector = value.inspector.trimmingCharacters(in: .whitespacesAndNewlines)
        value.conclusion = value.conclusion.trimmingCharacters(in: .whitespacesAndNewlines)
        value.items = value.items.map { item in
            var copy = item
            copy.title = copy.title.trimmingCharacters(in: .whitespacesAndNewlines)
            copy.note = copy.note.trimmingCharacters(in: .whitespacesAndNewlines)
            return copy
        }
        value.updatedAt = .now()
        do {
            try await store.saveProjectAcceptanceRecord(value, projectID: projectID, expected: expected)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
