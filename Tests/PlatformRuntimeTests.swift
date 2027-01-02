import AppIntents
import Foundation
import SitekeeperModel
import Testing
import os
@testable import sitekeeper

@MainActor
struct PlatformRuntimeTests {
    @Test func widgetLockAndRedactionApplyToStoredAndCachedEntries() throws {
        let suite = "widget-reader-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let reader = WidgetSnapshotReader(defaults: defaults)
        let unavailable = WidgetSnapshotReader(defaults: nil)
        let decodeError: (Error, Int) -> Void = { _, _ in Issue.record("Unexpected decode failure") }
        #expect(unavailable.requiresUnlock)
        #expect(unavailable.read(onDecodeError: decodeError).lastUpdatedDate == nil)
        #expect(reader.read(onDecodeError: decodeError).pendingTodos == 0)
        let original = WidgetExportData(projects: [], pendingTodos: 12, materialStockCount: 5, lowStockCount: 1, lastUpdatedAt: 100)
        defaults.set(try JSONEncoder().encode(original), forKey: WidgetSharedDefaults.dataKey)
        let cached = reader.read(onDecodeError: decodeError)
        #expect(cached.pendingTodos == 12)
        defaults.set(true, forKey: WidgetSharedDefaults.privacyKey)
        #expect(reader.requiresUnlock)
        #expect(reader.read(onDecodeError: decodeError).pendingTodos == 0)
        defaults.set(cached.lastUpdatedAt, forKey: WidgetSharedDefaults.redactedAtKey)
        defaults.set(false, forKey: WidgetSharedDefaults.privacyKey)
        #expect(reader.wasRedacted(cached))
        #expect(reader.read(onDecodeError: decodeError).lastUpdatedDate == nil)
        let fresh = WidgetExportData(projects: [], pendingTodos: 1, materialStockCount: 2, lowStockCount: 0, lastUpdatedAt: 102)
        defaults.set(try JSONEncoder().encode(fresh), forKey: WidgetSharedDefaults.dataKey)
        #expect(!reader.wasRedacted(fresh))
        #expect(reader.read(onDecodeError: decodeError).pendingTodos == 1)
    }

    @Test func widgetDoesNotDecodeWhileLockedAndReportsCorruptDataOnceWhenUnlocked() throws {
        let suite = "widget-corrupt-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let reader = WidgetSnapshotReader(defaults: defaults)
        defaults.set(Data([1, 2, 3]), forKey: WidgetSharedDefaults.dataKey)
        defaults.set(true, forKey: WidgetSharedDefaults.privacyKey)
        var byteCounts = [Int]()
        let locked = reader.read { _, count in byteCounts.append(count) }
        #expect(locked.projects.isEmpty && byteCounts.isEmpty)
        defaults.set(false, forKey: WidgetSharedDefaults.privacyKey)
        let unlocked = reader.read { _, count in byteCounts.append(count) }
        #expect(unlocked.lastUpdatedDate == nil)
        #expect(byteCounts == [3])
    }

    @Test func widgetRefreshUsesEarlierOfFourHoursAndNextLocalDay() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(secondsFromGMT: 8 * 3600))
        let noon = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 12)))
        let midnight = try #require(calendar.date(from: DateComponents(year: 2027, month: 1, day: 1, second: 5)))
        let day = WidgetTimelineSchedule(now: noon, calendar: calendar)
        #expect(day.nextUpdate == noon.addingTimeInterval(4 * 3600))
        #expect(day.nextMidnight == midnight)
        let night = WidgetTimelineSchedule(now: midnight.addingTimeInterval(-30), calendar: calendar)
        #expect(night.nextUpdate == midnight)
        #expect(night.nextMidnight == midnight)
    }

    @Test func appIntentsNotifyAndQueueExactlyOneMatchingAction() async throws {
        let center = NotificationCenter()
        let receiver = SitekeeperQuickActionBridge(center: center)
        let events = OSAllocatedUnfairLock(initialState: [String]())
        let token = center.addObserver(forName: .sitekeeperQuickActionRequested, object: nil, queue: nil) { note in
            if let name = note.object as? String { events.withLock { $0.append(name) } }
        }
        defer { center.removeObserver(token) }
        try await SitekeeperIntentDispatcher.$receiver.withValue(receiver) {
            _ = try await NewDailyLogAppIntent().perform()
            #expect(receiver.consumePending() == .newLog)
            _ = try await NewSiteTodoAppIntent().perform()
            #expect(receiver.consumePending() == .newTodo)
            _ = try await OpenWatermarkCameraAppIntent().perform()
            #expect(receiver.consumePending() == .watermarkCamera)
            _ = try await OpenQuickNoteAppIntent().perform()
            #expect(receiver.consumePending() == .quickNote)
        }
        #expect(receiver.consumePending() == nil)
        let posted = events.withLock { $0 }
        #expect(posted == ["newLog", "newTodo", "watermarkCamera", "quickNote"])
    }

    @Test func dictationDenialSkipsLaterPromptsAndRecoveryClearsGuidance() async {
        let controller = QuickNoteSpeechDictationController()
        let denied = await controller.requestPermissions(speech: { false }, microphone: {
            Issue.record("Speech denial must not trigger microphone permission")
            return true
        })
        #expect(!denied && controller.needsSettingsGuidance)
        #expect(controller.errorMessage == AppLocalization.string("quick_note_dictation_permission_denied"))
        let micDenied = await controller.requestPermissions(speech: { true }, microphone: { false })
        #expect(!micDenied && controller.needsSettingsGuidance)
        #expect(controller.errorMessage == AppLocalization.string("请在系统设置中允许麦克风权限。"))
        let granted = await controller.requestPermissions(speech: { true }, microphone: { true })
        #expect(granted && !controller.needsSettingsGuidance)
        #expect(controller.errorMessage == nil && !controller.isBusy)
    }

    @Test func canceledDictationIgnoresLateSpeechPermissionResult() async {
        let controller = QuickNoteSpeechDictationController()
        let task = Task { @MainActor in
            await controller.requestPermissions(speech: {
                withUnsafeCurrentTask { $0?.cancel() }
                return true
            }, microphone: {
                Issue.record("A cancelled request must not prompt again")
                return false
            })
        }
        let granted = await task.value
        #expect(!granted && task.isCancelled)
        #expect(controller.errorMessage == nil && !controller.isBusy && !controller.needsSettingsGuidance)
    }

    @Test func captureBurstBoundsCountAndKeepsOnlyCompletedFramesOnFailure() throws {
        let frame = try TestFixtures.makeJPEGData()
        var short = WatermarkCaptureBurst(count: 0)
        let single = short.receive(frame, error: nil)
        #expect(single == .complete)
        var long = WatermarkCaptureBurst(count: .max)
        let steps = (0..<5).map { _ in long.receive(frame, error: nil) }
        #expect(steps == [.captureNext, .captureNext, .captureNext, .captureNext, .complete])
        #expect(WatermarkCaptureLimits.decodePhotos(long.photoData).count == 5)
        var interrupted = WatermarkCaptureBurst(count: 3)
        let first = interrupted.receive(frame, error: nil)
        let second = interrupted.receive(frame, error: "interruption")
        #expect(first == .captureNext && second == .failed("interruption"))
        #expect(interrupted.photoData == [frame])
        for missing in [nil, Data()] {
            var burst = WatermarkCaptureBurst(count: 1)
            let step = burst.receive(missing, error: nil)
            #expect(step == .failed(AppLocalization.string("wm_camera_corrupted_photo_data_error")))
            #expect(burst.photoData.isEmpty)
        }
    }
}

extension PlatformRuntimeTests {
    private func backup(_ timestamp: TimeInterval, origin: UUID, state: CloudBackupUploadState) -> CloudBackupFile {
        let date = Date(timeIntervalSince1970: timestamp)
        let name = CloudBackupService.makeBackupFileName(date: date, scope: .complete, origin: origin)
        return CloudBackupFile(
            id: name, fileURL: FileManager.default.temporaryDirectory.appendingPathComponent(name),
            fileName: name, byteSize: 10, modifiedAt: date, uploadState: state, scope: .complete
        )
    }

    @Test func cloudConfirmationAloneAdvancesSuccessAndAllowsPruningWithinOneLibrary() throws {
        let suite = "cloud-refresh-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = UserPreferencesStore(defaults: defaults)
        let origin = UUID()
        let old = backup(100, origin: origin, state: .uploaded)
        let foreign = backup(300, origin: UUID(), state: .uploaded)
        var new = backup(200, origin: origin, state: .pending)
        preferences.set(new.fileName, for: UserPreferenceKeys.cloudBackupPendingFileName)
        var files = [old, foreign]
        var pruned = [String]()
        func refresh() throws -> [CloudBackupFile] {
            try CloudBackupService.refreshUploadStatusAndPrune(
                keepMostRecent: 1, origin: origin, preferences: preferences, list: { files }, prune: { removed in
                    pruned.append(removed.fileName)
                    files.removeAll { $0.id == removed.id }
                }
            )
        }
        _ = try refresh()
        #expect(preferences.string(UserPreferenceKeys.cloudBackupAutoLastStatus) == CloudBackupRetentionPolicy.unconfirmedStatusMessage)
        for state in [CloudBackupUploadState.pending, .failed("offline")] {
            new.uploadState = state
            files = [old, foreign, new]
            _ = try refresh()
            #expect(preferences.unixDate(for: UserPreferenceKeys.cloudCompleteBackupAt) == old.modifiedAt)
            #expect(preferences.string(UserPreferenceKeys.cloudBackupPendingFileName) == new.fileName)
            #expect(pruned.isEmpty)
        }
        new.uploadState = .uploaded
        files = [old, foreign, new]
        let refreshed = try refresh()
        #expect(refreshed == [foreign, new])
        #expect(pruned == [old.fileName])
        #expect(preferences.string(UserPreferenceKeys.cloudBackupPendingFileName).isEmpty)
        #expect(preferences.unixDate(for: UserPreferenceKeys.cloudCompleteBackupAt) == new.modifiedAt)
        #expect(preferences.unixDate(for: UserPreferenceKeys.cloudBackupLastSuccessAt) == new.modifiedAt)
        #expect(preferences.string(UserPreferenceKeys.cloudBackupAutoLastStatus) == CloudBackupUploadState.uploaded.statusMessage)
    }
}
