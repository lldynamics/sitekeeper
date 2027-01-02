import AVFoundation
import Foundation
import Observation

@MainActor
@Observable
final class QuickNoteAudioRecorder {
    private(set) var isRecording = false
    private let recorderID = UUID()
    private var requestID = UUID()
    var onInterrupted: ((QuickNoteAttachment) -> Void)?

    func finishInterruptedRecording() {
        requestID = UUID()
        guard isRecording else { return }
        guard let onInterrupted else { return cancelRecording() }
        if let attachment = stopRecording() { onInterrupted(attachment) }
    }
    @ObservationIgnored
    private let session: any QuickNoteAudioSessionControlling
    @ObservationIgnored
    private let recorderFactory: any QuickNoteAudioRecorderCreating
    @ObservationIgnored
    private let fileStore: any QuickNoteAudioRecordingFileStoring
    @ObservationIgnored
    private var recorder: (any QuickNoteAudioRecording)?
    @ObservationIgnored
    private var recordingFileName: String?
    @ObservationIgnored
    private var interruptionObserver: NSObjectProtocol?
    @ObservationIgnored private var limitTask: Task<Void, Never>?
    static let maximumDuration: TimeInterval = 30 * 60
    static let maximumRecordingBytes = 32 * 1024 * 1024

    static func exceedsLimit(duration: TimeInterval, bytes: Int) -> Bool {
        !duration.isFinite || duration >= maximumDuration || bytes >= maximumRecordingBytes
    }

    private static let recordingSettings: [String: Any] = [
        AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
        AVSampleRateKey: 44_100,
        AVNumberOfChannelsKey: 1,
        AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue
    ]

    init(
        session: any QuickNoteAudioSessionControlling = SystemQuickNoteAudioSessionController(),
        recorderFactory: any QuickNoteAudioRecorderCreating = SystemQuickNoteAudioRecorderFactory(),
        fileStore: any QuickNoteAudioRecordingFileStoring = QuickNoteAudioAttachmentFileStore()
    ) {
        self.session = session
        self.recorderFactory = recorderFactory
        self.fileStore = fileStore
    }

    func toggleRecording() async throws -> QuickNoteAttachment? {
        if isRecording {
            return stopRecording()
        }
        try await startRecording()
        return nil
    }

    private func startRecording() async throws {
        let request = UUID()
        requestID = request
        guard await session.requestRecordPermission() else {
            throw QuickNoteAudioRecorderError.permissionDenied
        }

        guard request == requestID, !Task.isCancelled else { return }
        guard !QuickNoteAudioPlaybackCoordinator.shared.hasActiveRecorder else {
            throw QuickNoteAudioRecorderError.startFailed(AppLocalization.string("audio_capture_busy"))
        }
        QuickNoteAudioPlaybackCoordinator.shared.stopAllPlayback()

        do {
            try session.configureForRecording()
        } catch {
            throw QuickNoteAudioRecorderError.sessionConfigurationFailed(error.localizedDescription)
        }

        guard session.isInputAvailable else {
            session.deactivateAfterRecording()
            throw QuickNoteAudioRecorderError.inputUnavailable
        }

        let fileName = fileStore.makeFileName(extension: "m4a")
        let url = fileStore.fileURL(for: fileName)
        do {
            try fileStore.prepareDirectory(for: url)
            let directory = url.deletingLastPathComponent()
            if let free = try? directory.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity,
               free < 8 * 1024 * 1024 { throw QuickNoteAudioRecorderError.storageUnavailable }
        } catch {
            session.deactivateAfterRecording()
            throw QuickNoteAudioRecorderError.storageUnavailable
        }

        let audioRecorder = try makeStartedRecorder(url: url, fileName: fileName)

        recorder = audioRecorder
        recordingFileName = fileName
        isRecording = true
        QuickNoteAudioPlaybackCoordinator.shared.registerActiveRecorder(owner: self, id: recorderID) { [weak self] in
            self?.finishInterruptedRecording()
        }
        installInterruptionObserver()
        monitorRecordingLimits(at: url)
    }

    static func recordingResources(at url: URL) throws -> URLResourceValues {
        var currentURL = url
        currentURL.removeAllCachedResourceValues()
        return try currentURL.resourceValues(forKeys: [.fileSizeKey, .volumeAvailableCapacityKey])
    }

    private func monitorRecordingLimits(at url: URL) {
        limitTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                guard let self, self.isRecording, let recorder = self.recorder else { return }
                let values = try? Self.recordingResources(at: url)
                if Self.exceedsLimit(duration: recorder.currentTime, bytes: values?.fileSize ?? Self.maximumRecordingBytes) ||
                    (values?.volumeAvailableCapacity ?? Int.max) < 4 * 1024 * 1024 {
                    self.finishInterruptedRecording()
                    return
                }
            }
        }
    }

    private func makeStartedRecorder(url: URL, fileName: String) throws -> any QuickNoteAudioRecording {
        let audioRecorder: any QuickNoteAudioRecording
        do {
            audioRecorder = try recorderFactory.makeRecorder(url: url, settings: Self.recordingSettings)
        } catch {
            cleanupFailedRecording(fileName: fileName)
            session.deactivateAfterRecording()
            throw QuickNoteAudioRecorderError.startFailed(
                String(format: AppLocalization.string("录音文件创建失败：%@"), error.localizedDescription)
            )
        }

        audioRecorder.isMeteringEnabled = true
        guard audioRecorder.prepareToRecord() else {
            cleanupFailedRecording(fileName: fileName)
            session.deactivateAfterRecording()
            throw QuickNoteAudioRecorderError.startFailed(AppLocalization.string("无法准备录音文件。"))
        }

        guard audioRecorder.record() else {
            cleanupFailedRecording(fileName: fileName)
            session.deactivateAfterRecording()
            throw QuickNoteAudioRecorderError.startFailed(AppLocalization.string("系统没有开始录音，请检查麦克风是否被占用。"))
        }
        return audioRecorder
    }

    func cancelRecording() {
        limitTask?.cancel()
        limitTask = nil
        requestID = UUID()
        guard isRecording else { return }
        removeInterruptionObserver()
        QuickNoteAudioPlaybackCoordinator.shared.clearActiveRecorder(id: recorderID)
        guard let recorder else {
            isRecording = false
            recordingFileName = nil
            return
        }

        let fileName = recordingFileName
        recorder.stop()
        self.recorder = nil
        recordingFileName = nil
        isRecording = false
        session.deactivateAfterRecording()

        if let fileName {
            cleanupCancelledRecording(fileName: fileName)
        }
    }

    private func stopRecording() -> QuickNoteAttachment? {
        limitTask?.cancel()
        limitTask = nil
        removeInterruptionObserver()
        QuickNoteAudioPlaybackCoordinator.shared.clearActiveRecorder(id: recorderID)
        guard let recorder, let recordingFileName else { return nil }
        let duration = recorder.currentTime
        recorder.stop()
        self.recorder = nil
        self.recordingFileName = nil
        isRecording = false
        session.deactivateAfterRecording()
        return QuickNoteAttachment(kind: .audio, fileName: recordingFileName, durationSeconds: duration)
    }

    private func installInterruptionObserver() {
        removeInterruptionObserver()
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] notification in
            let typeValue = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            guard let typeValue,
                  AVAudioSession.InterruptionType(rawValue: typeValue) == .began else {
                return
            }
            Task { @MainActor [weak self] in
                self?.finishInterruptedRecording()
            }
        }
    }

    private func removeInterruptionObserver() {
        if let interruptionObserver {
            NotificationCenter.default.removeObserver(interruptionObserver)
            self.interruptionObserver = nil
        }
    }

    private func cleanupFailedRecording(fileName: String) {
        fileStore.deleteRecording(fileName: fileName, summary: "quickNoteAudioRecorder.failedRecording")
    }

    private func cleanupCancelledRecording(fileName: String) {
        fileStore.deleteRecording(fileName: fileName, summary: "quickNoteAudioRecorder.cancelRecording")
    }
}

@MainActor
protocol QuickNoteAudioSessionControlling {
    var isInputAvailable: Bool { get }
    func requestRecordPermission() async -> Bool
    func configureForRecording() throws
    func deactivateAfterRecording()
}

protocol QuickNoteAudioRecording: AnyObject {
    var isMeteringEnabled: Bool { get set }
    var currentTime: TimeInterval { get }
    func prepareToRecord() -> Bool
    func record() -> Bool
    func stop()
}

protocol QuickNoteAudioRecorderCreating {
    func makeRecorder(url: URL, settings: [String: Any]) throws -> any QuickNoteAudioRecording
}

protocol QuickNoteAudioRecordingFileStoring {
    func makeFileName(extension ext: String) -> String
    func fileURL(for fileName: String) -> URL
    func prepareDirectory(for recordingURL: URL) throws
    func deleteRecording(fileName: String, summary: String)
}

struct SystemQuickNoteAudioSessionController: QuickNoteAudioSessionControlling {
    var isInputAvailable: Bool {
        AVAudioSession.sharedInstance().isInputAvailable
    }

    func requestRecordPermission() async -> Bool {
        await PermissionRequestTimeoutSupport.resolve(fallback: false) { resume in
            AVAudioApplication.requestRecordPermission { allowed in
                resume(allowed)
            }
        }
    }

    func configureForRecording() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothHFP])
        try session.setActive(true)
    }

    func deactivateAfterRecording() {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

private struct SystemQuickNoteAudioRecorderFactory: QuickNoteAudioRecorderCreating {
    func makeRecorder(url: URL, settings: [String: Any]) throws -> any QuickNoteAudioRecording {
        try AVAudioRecorder(url: url, settings: settings)
    }
}

extension AVAudioRecorder: QuickNoteAudioRecording {}

private struct QuickNoteAudioAttachmentFileStore: QuickNoteAudioRecordingFileStoring {
    func makeFileName(extension ext: String) -> String {
        QuickNoteAttachmentStorage.makeFileName(extension: ext)
    }

    func fileURL(for fileName: String) -> URL {
        QuickNoteAttachmentStorage.fileURL(for: fileName)
    }

    func prepareDirectory(for recordingURL: URL) throws {
        try FileManager.default.createDirectory(
            at: recordingURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
    }

    func deleteRecording(fileName: String, summary: String) {
        DataStoreDeferredFileCleanup.quickNoteAttachmentFiles(
            [fileName],
            summary: summary
        )?.perform()
    }
}

enum QuickNoteAudioRecorderError: LocalizedError {
    case permissionDenied
    case inputUnavailable
    case sessionConfigurationFailed(String)
    case storageUnavailable
    case startFailed(String)

    var userMessage: String {
        switch self {
        case .permissionDenied:
            return AppLocalization.string("请在系统设置中允许麦克风权限。")
        case .inputUnavailable:
            return AppLocalization.string("当前设备没有可用麦克风。请检查模拟器或设备的音频输入。")
        case .sessionConfigurationFailed(let detail):
            return String(format: AppLocalization.string("录音会话启动失败：%@"), detail)
        case .storageUnavailable:
            return AppLocalization.string("录音文件夹创建失败，请检查本机存储空间。")
        case .startFailed(let detail):
            return detail
        }
    }

    var errorDescription: String? { userMessage }
}
