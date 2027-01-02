import Foundation
import Testing
@testable import sitekeeper

struct QuickNoteSearchTests {
    @MainActor @Test func importedAudioDurationCanBeDisplayedSafely() throws {
        let attachment = QuickNoteAttachment(kind: .audio, fileName: "recording.m4a", durationSeconds: 1e300)
        let encoded = try JSONEncoder().encode(attachment)
        let restored = try JSONDecoder().decode(QuickNoteAttachment.self, from: encoded)
        #expect(restored.durationSeconds == 1e300)
        #expect(restored.displayDurationSeconds == nil)

        for value in [Double.infinity, -Double.infinity, Double.nan, -1, 0, Double(Int.max)] {
            var invalid = attachment
            invalid.durationSeconds = value
            #expect(invalid.displayDurationSeconds == nil)
        }
        var ordinary = attachment
        ordinary.durationSeconds = 12.75
        #expect(ordinary.displayDurationSeconds == 12)
        #expect(QuickNoteAudioPlayer.safeTime(1e300) == 0)
        #expect(QuickNoteAudioPlayer.safeTime(.nan) == 0)
        #expect(QuickNoteAudioPlayer.safeTime(12.75) == 12.75)
    }

    @Test @MainActor func earlierResultCannotOverwriteNewerQuery() async {
        let gate = SearchTestGate()
        let oldNote = QuickNote(content: "old")
        let newNote = QuickNote(content: "new")
        let model = QuickNoteSearchModel { notes, _, keyword in
            if keyword == "old" { await gate.suspend() }
            return notes
        }
        let earlier = Task { await model.refresh(notes: [oldNote], projects: [], keyword: "old", debounce: .zero) }
        await gate.waitUntilStarted()
        await model.refresh(notes: [newNote], projects: [], keyword: "new", debounce: .zero)
        await gate.release()
        await earlier.value
        #expect(model.notes.map(\.id) == [newNote.id])
    }

    @Test @MainActor func cancelledSearchDoesNotPublishAndNewDataRefreshes() async {
        let gate = SearchTestGate()
        let note = QuickNote(content: "record")
        let model = QuickNoteSearchModel { notes, _, _ in
            await gate.suspend()
            return notes
        }
        let request = Task { await model.refresh(notes: [note], projects: [], keyword: "", debounce: .zero) }
        await gate.waitUntilStarted()
        request.cancel()
        await gate.release()
        await request.value
        #expect(model.notes.isEmpty)

        let liveModel = QuickNoteSearchModel()
        var project = Project(name: "old", location: "", status: .active)
        let linkedNote = QuickNote(content: "record", projectId: project.id)
        await liveModel.refresh(notes: [linkedNote], projects: [project], keyword: "new", debounce: .zero)
        #expect(liveModel.notes.isEmpty)
        project.name = "new"
        await liveModel.refresh(notes: [linkedNote], projects: [project], keyword: "new", debounce: .zero)
        #expect(liveModel.notes.map(\.id) == [linkedNote.id])
        await liveModel.refresh(notes: [], projects: [project], keyword: "new", debounce: .zero)
        #expect(liveModel.notes.isEmpty)
    }

    @Test func matchesContentAndAssociatedProjectWithWhitespaceAndStableOrdering() {
        let project = Project(name: "北区工程", location: "", status: .active)
        let older = QuickNote(content: "防水验收", projectId: project.id, createdAt: BusinessDateValue(legacyText: "2026-09-01"))
        let newer = QuickNote(content: "现场记录", projectId: project.id, createdAt: BusinessDateValue(legacyText: "2026-09-09"))
        let unassigned = QuickNote(content: "防水验收", createdAt: BusinessDateValue(legacyText: "2026-09-08"))
        let notes = [older, newer, unassigned]
        #expect(QuickNoteSearch.filter(notes, projects: [project], keyword: " 北区 ").map(\.id) == [newer.id, older.id])
        #expect(QuickNoteSearch.filter(notes, projects: [project], keyword: "防水").map(\.id) == [unassigned.id, older.id])
        #expect(QuickNoteSearch.filter(notes, projects: [project], keyword: "  ").map(\.id) == [newer.id, unassigned.id, older.id])
        #expect(QuickNoteSearch.filter(notes, projects: [], keyword: "北区").isEmpty)
    }
    @Test func mediaSummaryKeepsKindsOrderAndIsSearchable() {
        let attachments: [QuickNoteAttachment] = [
            .init(kind: .file, fileName: "a.pdf"), .init(kind: .photo, fileName: "b.jpg"),
            .init(kind: .drawing, fileName: "c.png"), .init(kind: .video, fileName: "d.mov"),
            .init(kind: .audio, fileName: "e.m4a"), .init(kind: .file, fileName: "f.pdf")
        ]
        let media = String(format: AppLocalization.string("quick_note_media_count"), Int64(2))
        let expected = [media, "\(QuickNoteAttachmentKind.audio.title) 1",
                        "\(QuickNoteAttachmentKind.drawing.title) 1", "\(QuickNoteAttachmentKind.file.title) 2"].joined(separator: " · ")
        #expect(QuickNoteText.attachmentSummary(attachments) == expected)
        let note = QuickNote(attachments: attachments)
        #expect(QuickNoteSearch.filter([note], projects: [], keyword: expected).first?.id == note.id)
    }

    @Test func optimizedFilterPreservesLocalizedFieldsAndFirstProjectName() {
        let project = Project(name: "Café 工地", location: "南区", status: .active)
        var duplicate = project
        duplicate.name = "重复名称"
        let notes = [
            QuickNote(title: "基层", content: "复查", projectId: project.id,
                      createdAt: BusinessDateValue(legacyText: "2026-10-05"), updatedAt: .empty),
            QuickNote(title: "第二条", content: "隐蔽验收", projectId: nil,
                      createdAt: BusinessDateValue(legacyText: "2026-10-05"), updatedAt: .unresolved("旧日期")),
            QuickNote(title: "第三条", createdAt: .empty, updatedAt: .empty)
        ]
        for text in [" cafe ", "重复名称", "2026-10", "旧日期", "基层", "验收", " "] {
            let reference = SearchMatcher.filter(notes, keyword: text,
                sort: { $0.createdAt > $1.createdAt },
                extraFields: { [$0.projectId == project.id ? project.name : ""] })
            let result = QuickNoteSearch.filter(notes, projects: [project, duplicate], keyword: text)
            #expect(result.map(\.id) == reference.map(\.id))
        }
    }
}
